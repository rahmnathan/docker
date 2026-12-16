# NAS backup: restic → Backblaze B2 (encrypted)

Nightly, client-side encrypted backup of the NAS `PersistentVolumes` (all Kubernetes NFS volumes: Nextcloud,
Audiobookshelf, Home Assistant, Keycloak, the CNPG/barman Postgres backups in MinIO, …) to a private Backblaze B2
bucket. Replaces the plaintext `aws s3 sync` to `s3://homelab-volume-backup-2` (see Migration below). Set up 2026-12-13.

**Backblaze only ever sees encrypted chunks**: no file names, folder structure or contents.

## How it works

| What | Where |
|---|---|
| Script | `/usr/local/sbin/restic-backup.sh` (from `restic-backup.sh`) |
| Schedule | `restic-backup.timer`: daily 03:00, `Persistent=true` |
| Settings + B2 key | `/etc/restic-b2/env` (root 600) |
| Repository password | `/etc/restic-b2/password` (root 600), **plus KeePassXC + the fire-safe sheet** |
| What's skipped | `excludes.txt` → `/etc/restic-b2/excludes.txt`: Elasticsearch, Logstash, Prometheus, SwarmUI, Open WebUI/Ollama models, **Artifactory** (rebuildable), the **live Postgres data dir** (the barman backups are included instead) |
| Repository | `s3:https://s3.<region>.backblazeb2.com/<bucket>/restic` |
| KeePassXC copy | `<bucket>/vault/*.kdbx`, plain copy **outside** restic (see "Why the vault copy") |
| Alerting | Uptime Kuma push monitor "Backup: NAS restic (B2)" (26 h); pushes `up` only if every step passed |
| Logs | `journalctl -u restic-backup` |

Each run:
- **Daily:** `restic backup`. Only changed chunks upload; moved or renamed files cost nothing. Upload is capped at 50,000 KiB/s (~410 Mbit/s) to leave room for movie streaming. Then the `.kdbx` copy.
- **Sundays:** `forget --prune`, keeping 14 daily, 8 weekly and 24 monthly snapshots, then `restic check` (structure).
- **1st of the month:** `restic check --read-data-subset=5%` downloads and verifies 5% of the data. B2 egress is free.

### Protection against a compromised NAS

- The NAS key (`nas-restic`) has `listBuckets,listFiles,readFiles,writeFiles` and **no `deleteFiles`**. On B2 that lets it *hide* files, which is all restic's deletes do, but never *permanently delete* a version. `install.sh` tests this with the real key and refuses to continue if it can.
- The key also has no `writeBuckets`, so it can't change the lifecycle rule.
- The bucket's lifecycle rule permanently removes **hidden** versions **30 days** after hiding.
- So if the NAS were taken over and the attacker "deleted" the backup, every version stays recoverable for 30 days (restore them with the master key). Kuma notices a failed or missing backup within a day.

### Why the vault copy

The restic password lives in the KeePassXC database, and that database's only off-site copy would otherwise be
*inside* the encrypted backup. The `.kdbx` is encrypted by your master password plus YubiKey, so a plain copy in B2 is fine
and breaks that loop. The fire-safe sheet breaks it a second way.

## One-time B2 setup (you, on the laptop)

1. Create a Backblaze account at backblaze.com. Pick the region when you sign up (a US region is fine) and **turn on two-factor**.
2. Web-console keys can't be scoped to single capabilities ("Read and Write" includes `deleteFiles`), so make the two real keys with the CLI. Log the CLI in with the master key or a temporary "Read and Write" key, then:
   ```bash
   pipx install b2                       # already installed on the laptop (b2 5.0.4)
   b2 account authorize                  # paste keyID + applicationKey
   b2 account get | grep -i s3          # field "s3endpoint" (older b2: s3ApiUrl), e.g. https://s3.us-west-004.backblazeb2.com
   B=rahmnathan-homelab                  # created in the web console 2026-12-13; set its Lifecycle Settings to
                                         # custom: prefix blank, days from hiding to deleting = 30
   # (a new bucket could instead be made with: b2 bucket create --default-server-side-encryption SSE-B2 \
   #   --lifecycle-rule '{"daysFromHidingToDeleting": 30, "daysFromUploadingToHiding": null, "fileNamePrefix": ""}' NAME allPrivate)
   b2 key create --bucket "$B" nas-restic     listBuckets,listFiles,readFiles,writeFiles   # for the NAS
   b2 key create --bucket "$B" restic-restore listBuckets,listFiles,readFiles              # read-only, for restores
   b2 account clear                       # don't leave a powerful key on the laptop
   ```
   Then delete the temporary key in the console, if you made one.
3. Save the **`restic-restore`** keyID and key in KeePassXC and on the fire-safe sheet. The **`nas-restic`** key only goes
   into the NAS installer.

## Install on the NAS

```bash
scp -r docker/nas-backup nas:nas-backup-stage    # Claude does this step
ssh -t nas 'cd ~/nas-backup-stage && bash install.sh'
```

The installer:
1. installs `restic` (Debian package)
2. prompts for the endpoint, bucket and the `nas-restic` key
3. creates the repository with a generated password, plus a **second password** for the fire-safe sheet, and shows both **once**
4. runs the protection test
5. installs the script and timer

Start the first backup (about 630 GB, a few hours on fiber at the cap):
`systemctl start --no-block restic-backup && journalctl -u restic-backup -f`

## Restore (from any computer, NAS not needed)

Family-friendly version: [RESTORE.md](RESTORE.md).

You need: restic (a free single binary from restic.net, or `apt install restic`), the repository password, and the
read-only key. All three are in KeePassXC and on the fire-safe sheet.

```bash
export AWS_ACCESS_KEY_ID=<restic-restore keyID>  AWS_SECRET_ACCESS_KEY=<restic-restore key>
export RESTIC_REPOSITORY=s3:https://s3.<region>.backblazeb2.com/<bucket>/restic
# The read-only key can't write lock files → add --no-lock to every command
restic snapshots --no-lock                                   # asks for the password
restic ls --no-lock latest | grep -i 'photos'                 # find things
restic restore --no-lock latest --target ./restore \
  --include '/srv/*/PersistentVolumes/nextcloud-*/data/nrahm/files/Photos'   # a folder
restic restore --no-lock latest --target ./restore           # everything (~630 GB; B2 egress is free)
mkdir m && restic mount --no-lock m                          # browse all snapshots as folders (Linux, needs FUSE)
```

The KeePassXC file on its own: download `vault/<name>.kdbx` from the bucket, in the B2 web console or with
`aws s3 cp --endpoint-url https://s3.<region>.backblazeb2.com s3://<bucket>/vault/… .`.

Recovering after an attack (files "deleted", i.e. hidden): within 30 days, use a key that has `deleteFiles`/master
to remove the hide markers (in the B2 web console's "show all versions" view, or `b2 ls --versions`), then restore as above.

## Fire-safe sheet (paper)

Step-by-step restore instructions (no secrets) are public in [RESTORE.md](RESTORE.md), so the paper only needs the
secrets and the link:

```
HOME SERVER BACKUP (Nextcloud files, photos): encrypted at Backblaze
Instructions: https://github.com/rahmnathan/docker/blob/master/nas-backup/RESTORE.md
Backup password:    <SECOND password from install.sh>
Read-only key ID:   <restic-restore keyID>
Read-only key:      <restic-restore key>
```

## Migration from the plaintext S3 sync

| # | Step | Status |
|---|---|---|
| 1 | B2 account, bucket, keys; install; first backup | done 2026-12-13 (protection test passed; first upload started 21:20); finished 2026-12-14 04:26, 632 GiB in 7h) |
| 2 | Restore tests: (a) on the NAS, restore a Nextcloud folder + `postgres-backups/` and `diff -r` against the originals; (b) from the **laptop** with only the read-only key + password: `snapshots`, restore a few files | (a) passed 2026-12-14: 18 GB restored in 12.5 min, all identical (only files newer than the snapshot differ); (b) passed 2026-12-14: laptop, values typed from the fire-safe paper (2nd password + read-only key) → snapshots listed, file restored with matching sha256, vault .kdbx downloaded and opened |
| 3 | About 2 weeks of nightly runs with Kuma green (old sync keeps running at 02:00) | skipped: the old sync turned out never to run from cron (`aws` is in `/usr/local/bin`, not in cron's PATH), so there was nothing to overlap with. Newest object in the old bucket: 2026-11-15 |
| 4 | Retire the old sync: remove the `aws-backup.sh` line from the NAS root crontab (backup `/root/crontab.bak-*`), delete the Kuma monitor "Backup: NAS to S3" and its entry in `pihole/kuma-monitors.py` | cron line removed 2026-12-15 (`/root/crontab.bak-2026-12-15`); Kuma monitor deleted the same day |
| 5 | When the frozen 2026-11-15 copy is no longer wanted (suggested: about March 2027), in the AWS console: **empty** `homelab-volume-backup-2` (removes all versions), delete it, delete IAM user `nas-backup-user`, remove `/root/.aws` and `/root/aws-backup.sh` on the NAS. Only then are the plaintext copies gone from AWS | |

Cost: about 630 GB × $6.95/TB-month ≈ **$4.40/month**, no egress or request fees for this use. That's B2's list
price as of 2026-12. Until step 5 you also pay the old S3 bucket's ~$6/month.
