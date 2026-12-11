#!/bin/bash
# Deploy ops-remote-server (+ helper scripts) to nas/nuc/pihole from the laptop, using your own ssh access.
#   ./deploy.sh                      # copy/refresh the scripts only
#   ./deploy.sh claude-ops-ssh.pub   # ...and install/refresh the forced-command authorized_keys line
# Idempotent. The key line is tagged "claude-ops@len" and replaced in place on re-run.
set -euo pipefail
cd "$(dirname "$0")"
PUB="${1:-}"
[[ -z "$PUB" ]] || grep -q '^ssh-ed25519 [A-Za-z0-9+/=]* claude-ops@len$' "$PUB" || { echo "bad pubkey file" >&2; exit 1; }

deploy() {  # host role dir files...
  local host=$1 role=$2 dir=$3; shift 3
  echo "== $host ($role) -> $dir"
  ssh "$host" "mkdir -p '$dir' && chmod 0755 '$dir'"
  scp -q ops-remote-server "$@" "$host:$dir/"
  ssh "$host" "chmod 0755 '$dir/ops-remote-server'"
  if [[ -n "$PUB" ]]; then
    local line="restrict,from=\"10.0.0.33\",command=\"$dir/ops-remote-server $role\" $(cat "$PUB")"
    ssh "$host" "f=~/.ssh/authorized_keys; touch \$f; cp \$f \$f.bak-ops-remote; grep -v 'claude-ops@len\$' \$f.bak-ops-remote > \$f || true; printf '%s\n' '$line' >> \$f; chmod 600 \$f; grep -c claude-ops@len \$f | sed 's/^/claude-ops key lines: /'"
  fi
}

deploy nas    nas    /usr/local/lib/ops-remote      nas/import_movie.sh nas/import_audiobook.sh nas/library_index.py
deploy nuc    nuc    /home/nathan/.local/lib/ops-remote nuc/deluge_list.py
deploy pihole pihole /home/nathan/.local/lib/ops-remote
