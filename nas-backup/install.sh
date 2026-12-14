#!/bin/bash
# Install/refresh the restic → Backblaze B2 backup on the NAS. Run as root, interactively, from this directory:
#   ssh -t nas 'cd ~/nas-backup-stage && bash install.sh'
# Idempotent: re-running keeps existing credentials/password and only refreshes the script, excludes and units.
# Prompts for the B2 key (so it never passes through Claude) and shows generated passwords ONCE: save them.
set -euo pipefail
cd "$(dirname "$0")"
[[ $EUID -eq 0 ]] || { echo "run as root" >&2; exit 1; }
E=/etc/restic-b2

echo "== packages"
command -v restic >/dev/null || { apt-get update -qq; apt-get install -y -qq restic; }
restic version
command -v aws >/dev/null || { echo "aws CLI missing (used for the .kdbx copy and the protection test)" >&2; exit 1; }

echo "== settings ($E/env)"
install -d -m 0700 "$E"
if [[ ! -f $E/env ]]; then
  read -rp "B2 S3 endpoint (e.g. https://s3.us-west-004.backblazeb2.com): " ep
  ep=${ep%/}; [[ $ep == http* ]] || ep="https://$ep"   # `b2 account get` s3endpoint may omit the scheme
  [[ $ep =~ ^https://s3\.[a-z0-9-]+\.backblazeb2\.com$ ]] || { echo "unexpected endpoint: $ep" >&2; exit 1; }
  region=$(sed -E 's#https://s3\.([^.]+)\.backblazeb2\.com/?#\1#' <<<"$ep")
  read -rp "Bucket name: " bucket
  read -rp "NAS key ID (keyID of 'nas-restic'): " kid
  read -rsp "NAS application key (hidden): " kval; echo
  kuma=""; [[ -f kuma-push-url ]] && kuma=$(cat kuma-push-url)
  umask 077
  cat > "$E/env" <<ENV
# restic → B2 settings for /usr/local/sbin/restic-backup.sh (root 600). Key = B2 'nas-restic' (no deleteFiles).
RESTIC_REPOSITORY=s3:${ep%/}/$bucket/restic
RESTIC_PASSWORD_FILE=$E/password
AWS_ACCESS_KEY_ID=$kid
AWS_SECRET_ACCESS_KEY=$kval
AWS_DEFAULT_REGION=$region
B2_S3_ENDPOINT=${ep%/}
B2_BUCKET=$bucket
# KiB/s (~410 Mbit/s): leaves half the fiber uplink for movie streaming
RESTIC_LIMIT_UPLOAD=50000
KUMA_PUSH_URL=$kuma
ENV
  unset kval
else
  echo "keeping existing $E/env"
fi
set -a; . "$E/env"; set +a

echo "== repository password + init"
new_pw=""
if [[ ! -f $E/password ]]; then
  ( umask 077; head -c 32 /dev/urandom | base64 > "$E/password" )
  new_pw=1
fi
if restic cat config >/dev/null 2>&1; then
  echo "repository already initialized"
else
  restic init
  # Second password for the fire-safe sheet / family: unlocks the same repository
  pw2=$(head -c 32 /dev/urandom | base64)
  restic key add --new-password-file <(printf '%s\n' "$pw2") >/dev/null
  cat <<MSG

  ############################################################################
  #  SAVE THESE NOW (shown once). Both unlock the same backup.
  #  1) KeePassXC entry "restic B2 backup":   $(cat "$E/password")
  #  2) Paper sheet for the fire safe:        $pw2
  #  Also record: repository  $RESTIC_REPOSITORY
  #  and the read-only 'restic-restore' key (from the B2 setup), in both places.
  ############################################################################

MSG
  read -rp "Saved both? Type yes to continue: " ok; [[ $ok == yes ]] || { echo "aborting (repo exists; rerun shows no passwords — use 'restic key add' to make new ones)"; exit 1; }
  unset pw2
fi

echo "== protection test (NAS key must be able to hide, but NOT permanently delete, versions)"
tk="_protection-test/$(date +%s).txt"
aw() { aws --endpoint-url "$B2_S3_ENDPOINT" "$@"; }
tf=$(mktemp); echo test > "$tf"; trap 'rm -f "$tf"' EXIT   # aws CLI --body needs a real file, not a pipe
vid=$(aw s3api put-object --bucket "$B2_BUCKET" --key "$tk" --body "$tf" --query VersionId --output text)
[[ -n $vid && $vid != None ]] || { echo "FAIL: upload returned no version id" >&2; exit 1; }
aw s3api delete-object --bucket "$B2_BUCKET" --key "$tk" >/dev/null && echo "hide (name-only delete): allowed  [expected]"
if aw s3api delete-object --bucket "$B2_BUCKET" --key "$tk" --version-id "$vid" >/dev/null 2>&1; then
  echo "PERMANENT delete of a version: ALLOWED  <<< FAIL: the key has deleteFiles; recreate it without it" >&2; exit 1
else
  echo "permanent delete of a version: denied  [expected]"
fi
aw s3api list-object-versions --bucket "$B2_BUCKET" --prefix "$tk" --query "Versions[].VersionId" --output text | grep -q "$vid" \
  && echo "old version still exists after hide  [expected] -> PASS" || { echo "FAIL: version gone" >&2; exit 1; }

echo "== install script, excludes, units"
install -m 0755 restic-backup.sh /usr/local/sbin/restic-backup.sh
install -m 0644 excludes.txt "$E/excludes.txt"
install -m 0644 restic-backup.service restic-backup.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now restic-backup.timer
systemctl list-timers restic-backup.timer --no-pager | head -2

cat <<MSG

Done. Start the first (long) backup now instead of waiting for 03:00:
  systemctl start --no-block restic-backup && journalctl -u restic-backup -f
MSG
