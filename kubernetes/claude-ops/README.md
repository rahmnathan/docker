# claude-ops — Claude Code Remote Control on len

An always-on Claude Code session on len that can be driven from the Claude phone app ("I can't reach Nextcloud — is it running?").

## Design
- **systemd, not a pod**: it should still work when k3s or the NFS-backed PVs are broken (a pod would fail along with what it diagnoses). It does go down with len itself — Uptime Kuma covers that.
- **Unprivileged**: host user `claude-ops` (home `/var/lib/claude-ops`), not in `docker`/`sudo`; in `systemd-journal` for log reads.
- **Kubernetes read-only**: ServiceAccount `claude-ops/claude-ops` (`rbac.yaml`) bound to `view` + `claude-ops-read` (nodes, PVs, metrics, CRDs). No Secrets, exec or writes. Kubeconfig at `~claude-ops/.kube/config` (long-lived SA token; `kubectl` = k3s's bundled one).
- **Host Docker via allowlisted wrapper**: `/usr/local/sbin/ops-docker` (`ps`, `logs`, `inspect-state` for a fixed set of containers), the only sudoers entry.
- **Claude permissions** (`host/settings.json`): read-only commands auto-allowed; anything else prompts (prompt shows on the phone). Context for the agent in `host/CLAUDE.md` (installed to `~claude-ops/ops/`).
- **systemd hardening**: `ProtectSystem=strict` (only its home writable), `MemoryMax=2G`, `StartLimitBurst=5` so a dead login ends in `failed` instead of looping.

## Metrics and alerts: `ops-prom` (added 2026-12-10)
- `/usr/local/bin/ops-prom alerts | query PROMQL | range PROMQL [6h] [points]` → Prometheus/Alertmanager through the
  API server's service proxy (`kubectl get --raw`). RBAC Role `monitoring/claude-ops-prometheus`: `get` on
  `services/proxy` for the two services only — queries work; Grafana, silences and other POSTs are denied.
- Chosen over the public Grafana: fewer moving parts (no HAProxy/Envoy/Grafana in the path) and doesn't rely on anonymous access.

## Update checks: `update-check` skill (added 2026-12-10)
- **Daily 08:00 (since 2026-12-13; weekly was the first plan)** via `claude-ops-update-check.timer` → `/usr/local/bin/ops-update-check`
  runs `claude -p` headless as claude-ops in `~/ops` (same `settings.json` allowlist; in print mode anything not
  allowlisted is refused, since nobody can approve it) and sends the phone summary to the Homelab ntfy topic
  only when something is new (high if 🔴, default if 🟡), plus a low-priority summary every Monday as proof it runs;
  "FAILED" at high if Claude errors (e.g. expired login).
  URL in `/etc/claude-ops/ntfy.env` (root:claude-ops 640, copied from `/etc/homelab-alerts.env` by `install.sh`).
  `Persistent=true` catches up after downtime. Run now: `sudo systemctl start claude-ops-update-check`;
  logs `journalctl -u claude-ops-update-check` / `-t ops-update-check`. Follow-ups: ask len-ops on the phone, it reads
  the newest report. Still works on demand too ("run the update check").
- `ops-versions` (running: k8s images, chart labels, k3s, host Docker images + build dates) and `ops-upstream`
  (fixed public APIs only: GitHub releases, Artifact Hub, Docker Hub, k3s channels; argument-validated) +
  WebFetch limited to jenkins.io, postgresql.org, artifacthub.io, github.com. Report-only: never upgrades.
- Skill files: `host/skills/update-check/` — `SKILL.md` (procedure, classes 🔴 security / 🟡 major / ⚪ routine /
  ⚫ unmaintained), `sources.md` (component → upstream), **`holds.md` (your hold decisions — edit here)**.
- Output: `~claude-ops/ops/reports/YYYY-MM-DD.md` + `state.json` (so each item is reported once).
- Why a timer and not Duet: Duet can't wake a Remote Control session. Renovate / version-checker would only flag
  versions; this judges significance (security vs routine) and applies `holds.md`.

## Other hosts: `ops-remote` (added 2026-12-10)
- claude-ops has its own SSH key on len (`~claude-ops/.ssh/id_ed25519`, made by `install.sh`). On each target the
  key's `authorized_keys` line is `restrict,from="10.0.0.33",command="…/ops-remote-server ROLE"`: no shell, no
  forwarding, only from len, and **only** `remote/ops-remote-server` runs, whatever the client sends.
- Client: `ops-remote HOST VERB [ARGS]` (`/usr/local/bin/ops-remote`) base64-encodes each argument; the server
  refuses non-base64, control chars, wrong arg counts, unknown verbs, and source paths that are absolute, contain
  `..` or resolve outside `/export/deluge/downloads`. No `--replace` exists, so nothing is ever overwritten/deleted.

| Host | Runs as | Installed at | Verbs |
|---|---|---|---|
| nas 10.0.0.195 | root | `/usr/local/lib/ops-remote/` | status, library-index, plan-/import-movie, plan-/import-audiobook |
| nuc 10.0.0.8 | nathan | `~/.local/lib/ops-remote/` | status, deluge-list |
| pihole 10.0.0.125 | nathan | `~/.local/lib/ops-remote/` | status (incl. Uptime Kuma monitor states, read-only from kuma.db) |

- Every call is logged on the target: `journalctl -t ops-remote`.
- Claude permissions: status/list/index/plan-* auto-allowed; `import-*` asks (approve on the phone).
- `host/skills/import-media/` is the phone version of the laptop `/import-media` skill (no ebooks, no replace).
  `remote/nas/*.sh|py` and `remote/nuc/deluge_list.py` are the **only copy**: the laptop skill's `scripts/` are symlinks to them. After editing, run `remote/deploy.sh`.
- Deploy/refresh from the laptop: `remote/deploy.sh [claude-ops-ssh.pub]` (pubkey file is written to
  `~/claude-ops-stage/` on len by `install.sh`). Backups of authorized_keys: `~/.ssh/authorized_keys.bak-ops-remote`.
- Revoke: remove the `claude-ops@len` line from `authorized_keys` on each host.

## Install / update
```bash
kubectl apply -f rbac.yaml                  # from the laptop
rsync -a --delete host/ len:claude-ops-stage/  # then on len:
sudo bash ~/claude-ops-stage/install.sh     # idempotent, self-test; restarts the service if it's enabled
```
First time only (interactive, as the service user):
```bash
sudo -iu claude-ops
cd ops && claude                                          # /login, then /exit
claude remote-control --name len-ops --spawn=same-dir     # answer y, then Ctrl-C
exit
sudo systemctl enable --now claude-ops
```

## Operate
- Logs: `journalctl -u claude-ops -f`; status: `systemctl status claude-ops`
- Login expired / service `failed`: `sudo -iu claude-ops claude` → `/login`, then `sudo systemctl reset-failed claude-ops && sudo systemctl restart claude-ops`
- Grant restarts later: add a Role with `delete` on pods and `patch` on deployments/statefulsets (patch can't be limited to restarts by RBAC).
- Remove: `sudo systemctl disable --now claude-ops`, `sudo rm /etc/systemd/system/claude-ops.service /etc/sudoers.d/claude-ops /usr/local/sbin/ops-docker`, `sudo userdel -r claude-ops`, `kubectl delete -f rbac.yaml`.
