#!/bin/bash
# Nightly backup of the k3s datastore (kine/sqlite) + everything needed to restore this server identically:
# the server token, cluster CA/TLS material, credentials, and /etc/rancher/k3s.
# Output is age-encrypted (it contains every cluster secret and the CA private keys) and written to the NAS,
# inside PersistentVolumes/ so the existing nightly S3 sync (versioned bucket) carries it offsite.
# Restore: age -d -i ~/.config/sops/age/keys.txt FILE | tar -xz   (on the laptop that holds the age key)
set -euo pipefail

NFS_SOURCE="10.0.0.195:/export/PersistentVolumes1"
NFS_OPTS="vers=3,hard,nolock,proto=tcp"
MNT="/run/k3s-backup-nfs"
DEST_SUBDIR="k3s-backups"
KEEP_DAYS=14
AGE_RECIPIENT="age14t08u52r0pe7vs0rhrzpvv3ngqw0997z6nsf45xym7cx5y4ewavscht3pl"   # laptop ~/.config/sops/age/keys.txt
SERVER="/var/lib/rancher/k3s/server"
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

tar -C "$WORK" -czf - k3s $( [ -d "$WORK/etc-rancher-k3s" ] && echo etc-rancher-k3s ) \
  | age -r "$AGE_RECIPIENT" > "$WORK/$NAME"

mkdir -p "$MNT"
mount -t nfs -o "$NFS_OPTS" "$NFS_SOURCE" "$MNT"
mkdir -p "$MNT/$DEST_SUBDIR"
cp "$WORK/$NAME" "$MNT/$DEST_SUBDIR/.${NAME}.partial"
mv "$MNT/$DEST_SUBDIR/.${NAME}.partial" "$MNT/$DEST_SUBDIR/$NAME"
find "$MNT/$DEST_SUBDIR" -maxdepth 1 -name "k3s-*.tar.gz.age" -mtime +"$KEEP_DAYS" -print -delete

echo "backup ok: $DEST_SUBDIR/$NAME ($(du -h "$MNT/$DEST_SUBDIR/$NAME" | cut -f1)); $(ls "$MNT/$DEST_SUBDIR" | grep -c "^k3s-") backups on NAS"
