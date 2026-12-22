#!/bin/bash
# Nightly backup of the k3s datastore (kine/sqlite) + everything needed to restore this server identically:
# the server token, cluster CA/TLS material, credentials, and /etc/rancher/k3s.
# Also keeps the host files that exist nowhere else (HOST_FILES: VPN keys, tokens, passwords).
# Output is age-encrypted (it contains every cluster secret and the CA private keys) and written to the NAS,
# inside PersistentVolumes/ so the nightly restic backup to Backblaze B2 carries it offsite.
# Restore: ../REBUILD.md
set -euo pipefail

NFS_SOURCE="10.0.0.195:/export/PersistentVolumes1"
NFS_OPTS="vers=3,hard,nolock,proto=tcp"
MNT="/run/k3s-backup-nfs"
DEST_SUBDIR="k3s-backups"
KEEP_DAYS=14
AGE_RECIPIENT="age14t08u52r0pe7vs0rhrzpvv3ngqw0997z6nsf45xym7cx5y4ewavscht3pl"   # laptop ~/.config/sops/age/keys.txt
SERVER="/var/lib/rancher/k3s/server"
# Secrets and keys of everything that runs outside Kubernetes. Configuration without secrets is in git.
# Left out: the mail bridge's volume (2 GB of cached mail; signing in to Proton again replaces it).
HOST_FILES=(
  /home/nathan/docker/openvpn
  /home/nathan/docker/wireguard
  /home/nathan/docker/ddns
  /etc/nut
  /etc/homelab-alerts.env
  /etc/claude-ops
  /etc/ssh
  /etc/fstab
)
STAMP="$(date +%F-%H%M)"
NAME="k3s-${STAMP}.tar.gz.age"

WORK="$(mktemp -d /var/tmp/k3s-backup.XXXXXX)"
cleanup() { mountpoint -q "$MNT" && umount "$MNT" || true; rm -rf "$WORK"; }
trap cleanup EXIT

mkdir -p "$WORK/k3s/server/db"

# Consistent online copy of the live sqlite DB (handles WAL), then verify it.
python3 - "$SERVER/db/state.db" "$WORK/k3s/server/db/state.db" <<'PY'
import sqlite3, sys
src = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
dst = sqlite3.connect(sys.argv[2])
src.backup(dst)
ok = dst.execute("PRAGMA integrity_check").fetchone()[0]
dst.close(); src.close()
if ok != "ok":
    sys.exit(f"integrity_check failed: {ok}")
PY

for item in token tls cred manifests; do
  [ -e "$SERVER/$item" ] && cp -a "$SERVER/$item" "$WORK/k3s/server/"
done
[ -d /etc/rancher/k3s ] && cp -a /etc/rancher/k3s "$WORK/etc-rancher-k3s"

# A missing or changing file must not cost us the cluster backup, so this only warns.
# --ignore-failed-read: a path that is gone; exit 1: a file changed while it was read.
tar --ignore-failed-read -C / -cf "$WORK/host-files.tar" "${HOST_FILES[@]#/}" \
  || echo "warning: host files are incomplete (tar exit $?)" >&2

tar -C "$WORK" -czf - k3s host-files.tar $( [ -d "$WORK/etc-rancher-k3s" ] && echo etc-rancher-k3s ) \
  | age -r "$AGE_RECIPIENT" > "$WORK/$NAME"

mkdir -p "$MNT"
mount -t nfs -o "$NFS_OPTS" "$NFS_SOURCE" "$MNT"
mkdir -p "$MNT/$DEST_SUBDIR"
cp "$WORK/$NAME" "$MNT/$DEST_SUBDIR/.${NAME}.partial"
mv "$MNT/$DEST_SUBDIR/.${NAME}.partial" "$MNT/$DEST_SUBDIR/$NAME"
find "$MNT/$DEST_SUBDIR" -maxdepth 1 -name "k3s-*.tar.gz.age" -mtime +"$KEEP_DAYS" -print -delete

echo "backup ok: $DEST_SUBDIR/$NAME ($(du -h "$MNT/$DEST_SUBDIR/$NAME" | cut -f1)); $(ls "$MNT/$DEST_SUBDIR" | grep -c "^k3s-") backups on NAS"
