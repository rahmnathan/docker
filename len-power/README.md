# len-power: power-cycle len when it hard-freezes

len occasionally freezes so hard that even the SP5100 hardware watchdog can't reset it
(2026-12-11: watchdog armed, no reset). This cuts power from outside instead: the pihole
watches len and power-cycles its Kasa plug. The BIOS setting **Restore AC Power Loss = Power On**
then boots it.

```
len ── len-power-state.service ──ssh (forced command)──▶ pihole: ~/.local/state/len-power/len-state.json
                                                          pihole cron (1/min): len-watch.py ──▶ Kasa EP10 "Main Server" (found by MAC)
```

## Pieces
| Where | File | What |
|---|---|---|
| len | `/usr/local/sbin/len-power-state`, `len-power-state.service` | Reports `up` at boot, `down` on any clean shutdown/reboot, `down-ups` when NUT started it (`/etc/killpower` exists). A freeze reports nothing. |
| len | `/etc/len-power/id_ed25519`, `known_hosts` | Root-only key; pihole host key pinned. |
| pihole | `~/.ssh/authorized_keys` line `restrict,from="10.0.0.33",command=".../mark" … len-power@len` | Key can only record up/down/down-ups. |
| pihole | `~/.local/lib/len-power/{len-watch.py,mark,venv}` | Watcher (python-kasa 0.13 in venv). |
| pihole | `~/.config/len-power/config.json` | `dry_run`, `plug_mac`, `ntfy_url` (= Uptime Kuma's "Homelab" ntfy topic; not in git). |
| pihole | crontab line tagged `# len-power` | Every minute, `flock`ed. |

## Rules (len-watch.py)
Power-cycle (15 s off) only if **all**: last report `up`; len silent on ping + TCP 22/6443 for **15 min**
(longer than a kdump capture); router 10.0.0.1 and NAS answer (otherwise it's the network). Then wait
20 min for len; if still down → ntfy alert, give up until len is seen up. Max 2 cycles / 24 h.
Every action → ntfy (Homelab topic).

**Finding the plug:** by MAC (`1C:61:B4:64:D2:E8`), never by IP alone: its DHCP address changes (10.0.0.25 → .2
in Dec 2026) and the aquarium plugs are on the same network. While len is up the plug is looked up hourly; missing
3x in a row → ntfy alert. If it can't be found during a freeze: alert, then retry every minute. After a cycle the
watcher checks every minute that the plug isn't still off.

**UPS:** a NUT low-battery shutdown reports `down-ups`, so the watcher never power-cycles. NUT itself
handles power-back (killpower → UPS cuts and restores outlets; `POWEROFF_WAIT=15m` backstop, see
CLAUDE_CONTEXT). Extra: if the plug is reachable again (outlets live = mains back) but **off**, the
watcher switches it on once; if power is back 20 min and len still hasn't booted → alert.

**Known gap:** if len can't reach the pihole during a clean shutdown (pihole down), its last report
stays `up` and the watcher would power-cycle it 15 min later. Pausing (below) avoids that for planned work.

## Operate
- Logs: pihole `journalctl -t len-watch -t len-power`; len `journalctl -t len-power`.
- State: pihole `cat ~/.local/state/len-power/{len-state,watch}.json`.
- **Live since 2026-12-22** (dry run since 12-12, no false alarms). Back to dry run: on pihole set `"dry_run": true` in
  `~/.config/len-power/config.json`. Never exercised on the real plug yet: only with simulated plugs + a real lookup.
- **Pause** (e.g. hardware work with len powered but off-network): comment out the cron line
  (`crontab -e`), or set len-state to down: `echo '{"state": "down", "ts": 0}' > ~/.local/state/len-power/len-state.json`.
  len's next boot reports `up` again automatically.

## Install / update
1. `scp -r len-power/len len:len-power-stage && ssh -t len 'sudo sh ~/len-power-stage/install.sh'`
2. From the laptop: `len-power/pihole/deploy.sh "$(ssh len cat len-power-stage/len-power.pub)"`
   (redeploys are idempotent; config.json is never overwritten).

## Remove
len: `sudo systemctl disable --now len-power-state && sudo rm -r /etc/len-power /usr/local/sbin/len-power-state /etc/systemd/system/len-power-state.service`.
pihole: delete the `# len-power` crontab line and the `len-power@len` authorized_keys line, `rm -r ~/.local/lib/len-power ~/.local/state/len-power ~/.config/len-power`.
