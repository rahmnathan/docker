#!/bin/bash
# Install/refresh the claude-ops Remote Control service on len. Run as root from this directory:
#   sudo bash install.sh
# Idempotent: re-run after changing any file here (or to refresh the kubeconfig after rotating the token).
# Prereq: kubectl apply -f ../rbac.yaml (ServiceAccount + token Secret must exist).
set -euo pipefail
cd "$(dirname "$0")"
[[ $EUID -eq 0 ]] || { echo "run with sudo" >&2; exit 1; }

U=claude-ops
H=/var/lib/claude-ops

echo "== user"
if ! id "$U" &>/dev/null; then
  useradd --system --user-group --create-home --home-dir "$H" --shell /bin/bash "$U"
  cp -n /etc/skel/.profile /etc/skel/.bashrc "$H"/ 2>/dev/null || true
fi
usermod -aG systemd-journal "$U"
# Must NOT be in docker or sudo groups
for g in docker sudo adm; do id -nG "$U" | tr ' ' '\n' | grep -qx "$g" && { echo "ERROR: $U is in group $g" >&2; exit 1; }; done

echo "== docker wrapper + sudoers"
install -o root -g root -m 0755 ops-docker /usr/local/sbin/ops-docker
install -o root -g root -m 0440 sudoers-claude-ops /tmp/claude-ops.sudoers
visudo -cf /tmp/claude-ops.sudoers
mv /tmp/claude-ops.sudoers /etc/sudoers.d/claude-ops

echo "== home layout"
install -d -o "$U" -g "$U" -m 0750 "$H" "$H/ops" "$H/.claude" "$H/.kube" "$H/.local" "$H/.local/bin" "$H/ops/reports"
install -o "$U" -g "$U" -m 0644 CLAUDE.md "$H/ops/CLAUDE.md"
install -o "$U" -g "$U" -m 0644 settings.json "$H/.claude/settings.json"
# k3s's bundled kubectl (multicall binary dispatches on argv[0]); /usr/bin/kubectl on len is an old v1.32
ln -sfn /usr/local/bin/k3s "$H/.local/bin/kubectl"
chown -h "$U:$U" "$H/.local/bin/kubectl"
grep -q KUBECONFIG "$H/.profile" 2>/dev/null || echo "export KUBECONFIG=$H/.kube/config" >> "$H/.profile"
chown "$U:$U" "$H/.profile" "$H/.bashrc" 2>/dev/null || true

echo "== kubeconfig (ServiceAccount token, read-only)"
K="/usr/local/bin/k3s kubectl"
TOKEN=$($K -n claude-ops get secret claude-ops-token -o jsonpath='{.data.token}' | base64 -d)
[[ -n "$TOKEN" ]] || { echo "ERROR: token secret empty — apply rbac.yaml first" >&2; exit 1; }
CA=$(mktemp); trap 'rm -f "$CA"' EXIT
$K -n claude-ops get secret claude-ops-token -o jsonpath='{.data.ca\.crt}' | base64 -d > "$CA"
KC="$H/.kube/config"
rm -f "$KC"
$K config --kubeconfig="$KC" set-cluster len --server=https://127.0.0.1:6443 --certificate-authority="$CA" --embed-certs=true >/dev/null
$K config --kubeconfig="$KC" set-credentials claude-ops --token="$TOKEN" >/dev/null
$K config --kubeconfig="$KC" set-context len --cluster=len --user=claude-ops >/dev/null
$K config --kubeconfig="$KC" use-context len >/dev/null
chown "$U:$U" "$KC"; chmod 0600 "$KC"
unset TOKEN

echo "== SSH to nas/nuc/pihole (forced-command key, see ../remote/)"
install -d -o "$U" -g "$U" -m 0700 "$H/.ssh"
if [[ ! -f "$H/.ssh/id_ed25519" ]]; then
  sudo -u "$U" -H ssh-keygen -q -t ed25519 -N '' -C "claude-ops@len" -f "$H/.ssh/id_ed25519"
fi
install -o "$U" -g "$U" -m 0600 ssh_config "$H/.ssh/config"
# Pin host keys now (LAN, first use); StrictHostKeyChecking=yes afterwards. Verify against the laptop's known_hosts.
ssh-keyscan -T 5 -t ed25519 10.0.0.195 10.0.0.8 10.0.0.125 2>/dev/null > "$H/.ssh/known_hosts"
chown "$U:$U" "$H/.ssh/known_hosts"; chmod 0644 "$H/.ssh/known_hosts"
install -o root -g root -m 0755 ops-remote /usr/local/bin/ops-remote
install -o root -g root -m 0755 ops-prom /usr/local/bin/ops-prom
install -o root -g root -m 0755 ops-versions /usr/local/bin/ops-versions
install -o root -g root -m 0755 ops-upstream /usr/local/bin/ops-upstream
install -o root -g root -m 0755 ops-update-check /usr/local/bin/ops-update-check
# Hand the PUBLIC key back to the installing user so it can be added to the targets' authorized_keys
if [[ -n "${SUDO_USER:-}" ]]; then
  install -o "$SUDO_USER" -m 0644 "$H/.ssh/id_ed25519.pub" ./claude-ops-ssh.pub
  cp "$H/.ssh/known_hosts" ./claude-ops-known_hosts; chown "$SUDO_USER" ./claude-ops-known_hosts
fi

echo "== skills"
rm -rf "$H/.claude/skills"
cp -r skills "$H/.claude/skills"
chown -R "$U:$U" "$H/.claude/skills"

echo "== Claude Code (native install as $U)"
if [[ ! -x "$H/.local/bin/claude" ]]; then
  sudo -u "$U" -H bash -c 'cd ~ && curl -fsSL https://claude.ai/install.sh | bash'
fi
sudo -u "$U" -H "$H/.local/bin/claude" --version

echo "== ntfy URL for the scheduled update check (same Homelab topic as Kuma/UPS alerts)"
install -d -o root -g "$U" -m 0750 /etc/claude-ops
if [[ -f /etc/homelab-alerts.env ]]; then
  grep '^NTFY_URL=' /etc/homelab-alerts.env > /etc/claude-ops/ntfy.env
  chown root:"$U" /etc/claude-ops/ntfy.env; chmod 0640 /etc/claude-ops/ntfy.env
else
  echo "WARNING: /etc/homelab-alerts.env missing (docker/len-host/alerts/install.sh) — update check can't notify" >&2
fi

echo "== systemd units"
install -o root -g root -m 0644 claude-ops.service /etc/systemd/system/claude-ops.service
install -o root -g root -m 0644 claude-ops-update-check.service /etc/systemd/system/claude-ops-update-check.service
install -o root -g root -m 0644 claude-ops-update-check.timer /etc/systemd/system/claude-ops-update-check.timer
systemctl daemon-reload
systemctl enable --now claude-ops-update-check.timer

echo "== self-test"
run() { sudo -u "$U" -H env KUBECONFIG="$KC" PATH="$H/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/bin:/bin" "$@"; }
# Self-test failures must not abort the install (the service restart below must still happen)
set +e +o pipefail
printf 'pods visible:      '; run kubectl get pods -A --no-headers | wc -l
printf 'secrets (expect no): '; run kubectl auth can-i list secrets -A || true
printf 'delete pods (expect no): '; run kubectl auth can-i delete pods -A || true
printf 'docker via wrapper: '; run sudo -n /usr/local/sbin/ops-docker ps | tail -n +2 | wc -l
printf 'docker direct (expect denied): '; run docker ps >/dev/null 2>&1 && echo "ALLOWED?!" || echo denied
printf 'versions collected: '; run ops-versions | grep -c '  ' || true
printf 'upstream reachable: '; run ops-upstream k3s | head -1
printf 'prometheus alerts: '; run ops-prom alerts | head -1
for h in nas nuc pihole; do
  printf 'ops-remote %-7s ' "$h:"; run ops-remote "$h" status >/dev/null 2>&1 && echo ok || echo "not working yet (authorized_keys not installed on $h?)"
done
printf 'journal readable:  '; run journalctl -u k3s -n 1 --no-pager -q >/dev/null && echo yes

if systemctl is-enabled -q claude-ops 2>/dev/null; then
  systemctl restart claude-ops   # pick up new settings/skills/CLAUDE.md (ends any open phone session)
  echo; echo "Done. claude-ops restarted: $(systemctl is-active claude-ops)"
  exit 0
fi
cat <<EOF

Done. First-time setup (interactive):
  sudo -iu $U
  cd ops && claude            # run /login, then /exit
  claude remote-control --name len-ops --spawn=same-dir   # answer "y", then Ctrl-C (it runs in the foreground)
  exit                        # back to your own user BEFORE the next line
  sudo systemctl enable --now claude-ops
EOF
