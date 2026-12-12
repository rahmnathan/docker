#!/bin/sh
# Run on len:  sudo sh ~/alerts-stage/install.sh
# Needs ~/alerts-stage/homelab-alerts.env (NTFY_URL, KUMA_K3S_BACKUP_URL; generated from the pihole, not in git).
# Idempotent. Installs UPS → ntfy alerts and the k3s-backup → Kuma check-in, then sends a test UPS notification.
set -eu
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)

install -m 640 -o root -g nut "$here/homelab-alerts.env" /etc/homelab-alerts.env
install -m 755 "$here/ups-notify.sh" /usr/local/sbin/ups-notify.sh

c=/etc/nut/upsmon.conf
if ! grep -q '^NOTIFYCMD' "$c"; then
  cp -a "$c" "$c.bak-alerts"
  {
    echo ""
    echo "# ntfy alerts via /usr/local/sbin/ups-notify.sh (added $(date +%F), repo docker/len-host/alerts/)"
    echo "NOTIFYCMD /usr/local/sbin/ups-notify.sh"
    for e in ONLINE ONBATT LOWBATT FSD SHUTDOWN REPLBATT NOCOMM; do echo "NOTIFYFLAG $e SYSLOG+WALL+EXEC"; done
  } >> "$c"
  systemctl restart nut-monitor
fi

install -d /etc/systemd/system/k3s-datastore-backup.service.d
install -m 644 "$here/k3s-backup-kuma-push.conf" /etc/systemd/system/k3s-datastore-backup.service.d/kuma-push.conf
systemctl daemon-reload

echo "--- test notification (should arrive on your phone):"
sudo -u nut env NOTIFYTYPE=TEST /usr/local/sbin/ups-notify.sh "Test from len: UPS alerts are wired up"
journalctl -t ups-notify -n 2 --no-pager
systemctl is-active nut-monitor
systemctl cat k3s-datastore-backup.service | grep -c ExecStartPost
