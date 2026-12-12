#!/bin/sh
# Run on len:  sudo sh ~/len-power-stage/install.sh
# Idempotent. Creates the reporting key, pins the pihole host key, installs and starts the unit.
# Then run len-power/pihole/deploy.sh from the laptop with the printed public key.
set -eu
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)

install -d -m 700 /etc/len-power
[ -f /etc/len-power/id_ed25519 ] || ssh-keygen -q -t ed25519 -N "" -C "len-power@len" -f /etc/len-power/id_ed25519
if [ ! -s /etc/len-power/known_hosts ]; then
  ssh-keyscan -t ed25519 10.0.0.125 2>/dev/null > /etc/len-power/known_hosts.new
  [ -s /etc/len-power/known_hosts.new ] || { echo "ssh-keyscan of pihole failed" >&2; exit 1; }
  mv /etc/len-power/known_hosts.new /etc/len-power/known_hosts
fi

install -m 755 "$here/len-power-state" /usr/local/sbin/len-power-state
install -m 644 "$here/len-power-state.service" /etc/systemd/system/len-power-state.service
systemctl daemon-reload
# Start now so ExecStop runs at the next shutdown. The first "up" report fails harmlessly
# until the pihole side is deployed (deploy.sh records "up" itself).
systemctl enable --now len-power-state.service

# Hand the public key and pinned host key back to the invoking user for deploy.sh / verification.
if [ -n "${SUDO_USER:-}" ]; then
  install -m 644 -o "$SUDO_USER" /etc/len-power/id_ed25519.pub "$here/len-power.pub"
  install -m 644 -o "$SUDO_USER" /etc/len-power/known_hosts "$here/pihole-hostkey"
fi
echo
echo "Public key (for pihole/deploy.sh):"
cat /etc/len-power/id_ed25519.pub
systemctl is-active len-power-state.service
