# Restoring Nathan's home server backup

This is how to get files back (Nextcloud documents, photos, home server data) from the encrypted backup at
Backblaze. You don't need the home server; any computer with internet works.

**What you need** (all on the paper in the fire safe, and in Nathan's password manager):
- the **backup password**
- the **read-only key ID** and **read-only key**

This page contains no secrets. Without the password and key, the backup can't be read.

## 1. Install restic

restic is free, open-source backup software. Download it from https://restic.net, or:
- Linux: `sudo apt install restic`
- Mac: `brew install restic`
- Windows: download `restic_*_windows_amd64.zip` from https://github.com/restic/restic/releases, unzip it, and
  run the commands below in PowerShell (use `$env:NAME="value"` instead of `export NAME=value`).

## 2. Point it at the backup

Open a terminal and run, filling in the key ID and key from the paper:

```bash
export RESTIC_REPOSITORY=s3:https://s3.us-east-005.backblazeb2.com/rahmnathan-homelab/restic
export AWS_ACCESS_KEY_ID=<read-only key ID>
export AWS_SECRET_ACCESS_KEY=<read-only key>
```

The `AWS_…` names are only the standard variable names for S3-style storage. The backup is at **Backblaze**, not
Amazon: these hold the Backblaze key from the paper, and the address above sends everything to Backblaze.

## 3. Look and restore

Every command asks for the **backup password**. `--no-lock` is required, because the read-only key can't write
lock files.

```bash
# List backups (one per night). If this works, everything else will too.
restic snapshots --no-lock

# Find files, e.g. photos
restic ls --no-lock latest | grep -i photos

# Restore one folder into ./restore (copy the folder path from the ls output)
restic restore --no-lock latest --target ./restore --include '<folder path from ls>'

# Restore everything (~630 GB; downloading is free)
restic restore --no-lock latest --target ./restore
```

Where things are inside the backup:
- **Nextcloud files and photos:** `…/PersistentVolumes/nextcloud-nextcloud-nextcloud-pvc-*/data/<user>/files/`
  - the family group folder ("Anna Nathan Bridget") is in `…/data/__groupfolders/2/`
- **Audiobooks:** `…/PersistentVolumes/audiobookshelf-audiobookshelf-audiobooks-pvc-*/`

On Linux you can also browse every backup like a normal folder: `mkdir m && restic mount --no-lock m`.

## The password manager

Nathan's KeePassXC password database is also copied, outside the backup, to the Backblaze bucket
`rahmnathan-homelab`, folder `vault/`. Opening it needs Nathan's master password and his YubiKey. To download it
with the read-only key:

```bash
aws s3 cp --endpoint-url https://s3.us-east-005.backblazeb2.com \
  "s3://rahmnathan-homelab/vault/Nathan Rahm.kdbx" .
```

(This needs the AWS CLI, with the same two `export AWS_…` lines as above plus `export AWS_DEFAULT_REGION=us-east-005`.)

---
Technical details, how the backup runs, and recovering from an attack: [README.md](README.md).
