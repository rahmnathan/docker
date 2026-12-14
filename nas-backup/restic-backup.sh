#!/bin/bash
# /usr/local/sbin/restic-backup.sh — nightly encrypted backup of the NAS PersistentVolumes to Backblaze B2.
# Runs from restic-backup.timer (03:00). Settings + secrets: /etc/restic-b2/env (root 600), password file next to it.
#   daily:            restic backup (upload capped by RESTIC_LIMIT_UPLOAD) + off-site copy of the KeePassXC files
#   Sundays:          forget/prune (14 daily, 8 weekly, 24 monthly) + `restic check` (structure)
#   1st of month:     `restic check --read-data-subset=5%` (downloads and verifies 5% of the data; B2 egress is free)
# Pushes "up" to Uptime Kuma only if every step succeeded, "down" with the failing step otherwise.
# Logs: journalctl -u restic-backup
set -uo pipefail
set -a; . /etc/restic-b2/env; set +a
SRC=/srv/dev-disk-by-uuid-7575780d-60b1-4880-8bfb-542729db3165/PersistentVolumes
KDBX_DIR="$SRC/nextcloud-nextcloud-nextcloud-pvc-b066e9e8-ed1a-49b2-870a-bcd7f34f9c74/data/nrahm/files/Developement"

exec 9>/run/restic-backup.lock
flock -n 9 || { echo "another run is active, skipping"; exit 0; }

failed=()
step() {  # step NAME CMD... — run, record failure
  local name=$1; shift
  echo "== $name"
  "$@"; local rc=$?
  # restic backup exit 3 = snapshot created but some files couldn't be read (live files); report, don't fail
  if [[ $rc -eq 3 && $name == backup ]]; then echo "warning: some files unreadable (exit 3)"; return 0; fi
  [[ $rc -eq 0 ]] || failed+=("$name(exit $rc)")
}

step backup restic backup "$SRC" --exclude-file /etc/restic-b2/excludes.txt \
  --host nas --tag pv --limit-upload "${RESTIC_LIMIT_UPLOAD:-50000}" --verbose=0

# Off-site copy of the KeePassXC database(s), deliberately OUTSIDE restic: the restic password lives in that vault,
# so the vault must be recoverable without restic. The .kdbx is encrypted (master password + YubiKey).
kdbx_copy() {
  local f ok=0
  for f in "$KDBX_DIR"/*.kdbx; do
    [[ -f $f ]] || continue
    aws s3 cp "$f" "s3://$B2_BUCKET/vault/$(basename "$f")" --endpoint-url "$B2_S3_ENDPOINT" --only-show-errors || ok=1
  done
  return $ok
}
step kdbx-copy kdbx_copy

if [[ $(date +%u) == 7 ]]; then
  step forget restic forget --host nas --keep-daily 14 --keep-weekly 8 --keep-monthly 24 --prune --max-unused 10%
  step check restic check
fi
if [[ $(date +%d) == 01 ]]; then
  step check-data restic check --read-data-subset=5%
fi

if [[ ${#failed[@]} -eq 0 ]]; then status=up; msg=OK; else status=down; msg="failed: ${failed[*]}"; fi
echo "== result: $status $msg"
[[ -n ${KUMA_PUSH_URL:-} ]] && curl -fsS -m 15 --retry 3 -G "$KUMA_PUSH_URL" \
  --data-urlencode "status=$status" --data-urlencode "msg=$msg" >/dev/null || echo "kuma push failed"
[[ $status == up ]]
