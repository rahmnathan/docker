#!/bin/sh
# Run from the laptop:  len-power/pihole/deploy.sh ["ssh-ed25519 AAAA... len-power@len"]
# Idempotent. Copies the watcher to the pihole (~/.local/lib/len-power/), creates the
# config if missing (dry_run ON, ntfy topic copied from Uptime Kuma's "Homelab"
# notification on the pihole itself), installs the cron entry, and - if a public key is
# given - the forced-command authorized_keys line for len's reports.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
pubkey="${1:-}"
H=pihole
L='$HOME/.local/lib/len-power'

ssh "$H" "mkdir -p ~/.local/lib/len-power ~/.local/state/len-power ~/.config/len-power"
scp -q "$here/len-watch.py" "$here/mark" "$H:.local/lib/len-power/"
ssh "$H" 'chmod 755 ~/.local/lib/len-power/mark ~/.local/lib/len-power/len-watch.py
  [ -x ~/.local/lib/len-power/venv/bin/python ] || {
    python3 -m venv ~/.local/lib/len-power/venv && ~/.local/lib/len-power/venv/bin/pip install -q python-kasa; }'

# Config: created once, never overwritten (so dry_run flips survive redeploys).
ssh "$H" 'c=~/.config/len-power/config.json; [ -f "$c" ] && exit 0
  row=$(docker exec -i uptime-kuma sqlite3 -readonly /app/data/kuma.db \
    "select json_extract(config,\"\$.ntfyserverurl\") || \"/\" || json_extract(config,\"\$.ntfytopic\") from notification where name=\"Homelab\"")
  printf "{\"dry_run\": true, \"plug_mac\": \"1C:61:B4:64:D2:E8\", \"ntfy_url\": \"%s\"}\n" "$row" > "$c"
  chmod 600 "$c"; echo "created config (dry_run on)"'

# len's last state: it is up right now, so seed "up" if nothing recorded yet.
ssh "$H" 'f=~/.local/state/len-power/len-state.json; [ -f "$f" ] || printf "{\"state\": \"up\", \"ts\": %s}\n" "$(date +%s)" > "$f"'

# Cron, every minute, single instance.
ssh "$H" "line='* * * * * flock -n \$HOME/.local/state/len-power/lock $L/venv/bin/python $L/len-watch.py >/dev/null 2>&1 # len-power'
  ( crontab -l 2>/dev/null | grep -v '# len-power\$'; echo \"\$line\" ) | crontab -"

if [ -n "$pubkey" ]; then
  case "$pubkey" in ssh-ed25519\ *len-power@len) ;; *) echo "unexpected key: $pubkey" >&2; exit 1 ;; esac
  ssh "$H" "cp -a ~/.ssh/authorized_keys ~/.ssh/authorized_keys.bak-len-power 2>/dev/null || true
    grep -v 'len-power@len\$' ~/.ssh/authorized_keys > ~/.ssh/authorized_keys.new || true
    echo 'restrict,from=\"10.0.0.33\",command=\"\$HOME/.local/lib/len-power/mark\" $pubkey' >> ~/.ssh/authorized_keys.new
    chmod 600 ~/.ssh/authorized_keys.new && mv ~/.ssh/authorized_keys.new ~/.ssh/authorized_keys"
  echo "installed len-power key"
fi
ssh "$H" 'crontab -l | grep "# len-power"; cat ~/.local/state/len-power/len-state.json; python3 -c "import json,os;c=json.load(open(os.path.expanduser(\"~/.config/len-power/config.json\")));print(\"dry_run:\",c[\"dry_run\"],\"plug_mac:\",c.get(\"plug_mac\",\"MISSING\"),\"ntfy:\",\"set\" if c.get(\"ntfy_url\",\"\").startswith(\"https://\") else \"MISSING\")"'
