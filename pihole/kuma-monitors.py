#!/usr/bin/env python3
"""Create or update Uptime Kuma monitors (idempotent, matched by name).

Run on the pihole (prompts for the Kuma login; nothing is stored):
    ~/.local/lib/kuma-setup/venv/bin/python ~/.local/lib/kuma-setup/kuma-monitors.py

Push tokens live in ~/.config/kuma-setup/push-tokens.json on the pihole (not in git);
the same tokens are wired into the backup jobs (see ../len-host/README.md, "Alerts").
Existing HTTP monitors get certificate-expiry alerts switched on.
"""
import getpass
import json
import os

from uptime_kuma_api import MonitorType, UptimeKumaApi

KUMA = "http://127.0.0.1:3001"
TOKENS = json.load(open(os.path.expanduser("~/.config/kuma-setup/push-tokens.json")))
H = 3600

MONITORS = [
    dict(name="len (ping)", type=MonitorType.PING, hostname="10.0.0.33", interval=60, maxretries=2),
    dict(name="NAS NFS", type=MonitorType.PORT, hostname="10.0.0.195", port=2049, interval=60, maxretries=2),
    dict(name="MinIO (NAS)", type=MonitorType.HTTP, url="http://10.0.0.195:9000/minio/health/live",
         interval=120, maxretries=2),
    # Push monitors: DOWN if no successful check-in within the interval (daily jobs + slack).
    dict(name="Backup: k3s datastore", type=MonitorType.PUSH, pushToken=TOKENS["k3s-backup"],
         interval=26 * H, maxretries=0),
    dict(name="Backup: Postgres (CNPG)", type=MonitorType.PUSH, pushToken=TOKENS["cnpg"],
         interval=26 * H, maxretries=0),
    # Encrypted restic backup of NAS PersistentVolumes to Backblaze B2 (docker/nas-backup/); pushes only if backup + checks pass.
    dict(name="Backup: NAS restic (B2)", type=MonitorType.PUSH, pushToken=TOKENS["nas-restic"],
         interval=26 * H, maxretries=0),
]

# Monitors for retired jobs: deleted if they still exist (exact name match).
RETIRED = [
    "Backup: NAS to S3",  # plaintext aws s3 sync, retired 2026-12-15 (replaced by restic -> B2)
]


def main():
    user = input("Kuma username: ")
    pw = getpass.getpass("Kuma password: ")
    otp = input("2FA code (blank if none): ").strip()
    with UptimeKumaApi(KUMA) as api:
        api.login(user, pw, otp)
        notif = [n["id"] for n in api.get_notifications() if n["name"] == "Homelab"]
        existing = {m["name"]: m for m in api.get_monitors()}
        for spec in MONITORS:
            fields = dict(spec, notificationIDList=notif)
            if spec["name"] in existing:
                fields.pop("type")
                api.edit_monitor(existing[spec["name"]]["id"], **fields)
                print("updated", spec["name"])
            else:
                # uptime-kuma-api 1.2.1 rejects pushToken on add (it generates one), so set ours with an edit.
                token = fields.pop("pushToken", None)
                r = api.add_monitor(**fields)
                if token:
                    api.edit_monitor(r["monitorID"], pushToken=token)
                print("added  ", spec["name"])
        for name in RETIRED:
            if name in existing:
                api.delete_monitor(existing.pop(name)["id"])
                print("deleted", name)
        for m in existing.values():
            if m["type"] in (MonitorType.HTTP, "http") and str(m.get("url", "")).startswith("https://") and not m.get("expiryNotification"):
                api.edit_monitor(m["id"], expiryNotification=True)
                print("cert-expiry alerts on:", m["name"])
    print("done")


if __name__ == "__main__":
    main()
