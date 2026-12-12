# pihole (10.0.0.125) – external monitoring

Raspberry Pi 3B, powered from the UPS's USB port. Runs **Uptime Kuma** (docker, port 3001, db `/app/data/kuma.db`,
notification "Homelab" = ntfy) and the len power-cycle watcher (`../len-power/`). Pi-hole FTL is installed but not used for DNS.

## Kuma monitors as code: `kuma-monitors.py`
Idempotent (matched by name). Run on the pihole, it asks for the Kuma login:
```
scp pihole/kuma-monitors.py pihole:.local/lib/kuma-setup/
ssh -t pihole '~/.local/lib/kuma-setup/venv/bin/python ~/.local/lib/kuma-setup/kuma-monitors.py'
```
venv: `python3 -m venv ~/.local/lib/kuma-setup/venv && ~/.local/lib/kuma-setup/venv/bin/pip install uptime-kuma-api` (1.2.1; supports Kuma 1.23).

Adds: `len (ping)`, `NAS NFS` (tcp 2049), `MinIO (NAS)`, and push monitors for the three backups; turns on certificate-expiry
alerts on the existing HTTPS monitors. The 8 public-URL HTTP monitors were created by hand earlier.

### Backup push monitors (alert if a backup stops succeeding)
Tokens: pihole `~/.config/kuma-setup/push-tokens.json` (600, **not in git**). URL form: `http://10.0.0.125:3001/api/push/<token>`.

| Monitor | Interval | Who pushes |
|---|---|---|
| Backup: k3s datastore | 26 h | len, `ExecStartPost` drop-in on `k3s-datastore-backup.service` (`../len-host/alerts/`), URL in `/etc/homelab-alerts.env` |
| Backup: NAS to S3 | 28 h | NAS root crontab: `/root/aws-backup.sh && curl …` (only on exit 0) |
| Backup: Postgres (CNPG) | 26 h | CronJob `postgres-18/backup-check` 03:30 (`../kubernetes/postgres-cloudnative/backup-check.yaml`), pushes `down` if last backup > 26 h or WAL archiving broken; URL in secret `kuma-push-cnpg` |

Rotating a token: edit the json, rerun the script, update the three places above.
