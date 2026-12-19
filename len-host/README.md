# len host setup (outside Kubernetes)

Copies of everything customized on **len** (10.0.0.33) at the OS level, plus how it fits together.
Files here are reference copies: len is the live system. When you change one on len, copy it back here.
Related host-level pieces with their own folders: `../len-power/` (power-cycle watcher),
`../kubernetes/claude-ops/` (phone agent), `../openvpn/` (HAProxy + VPN containers).

## Recovery chain: what happens when something goes wrong

| Problem | What handles it | How | Status |
|---|---|---|---|
| Kernel panic | kdump + `kernel.panic=10` | Saves a crash dump to `/var/crash`, reboots | Armed, never triggered |
| Kernel lockup (hard/soft) | `90-lockup-panic.conf` | Turns lockups into panics, then the row above | Armed, never triggered |
| Userspace/kernel hang where the hardware still works | SP5100 hardware watchdog (`watchdog/`) | systemd pets it every 30 s; no pet for 60 s resets the board | **Tested 2026-12-06** (works) |
| **Hard freeze below the kernel** (the real problem: 08-01, 11-01, 11-08, 12-06, 12-11) | `../len-power/` watcher on the pihole | len silent 15 min and last report "up" → Kasa plug "Main Server" off 15 s → BIOS powers on | **Dry run since 2026-12-12**; go live ~2026-12-19 by setting `dry_run: false` |
| Power outage, battery low | NUT (`nut/`) | At 10 min runtime left: stop k3s, shut down, tell UPS to cut outlets → restore when mains returns → BIOS powers on | Configured 2026-12-12, **never tested with a real outage** |
| Power returns before the UPS battery dies (power race) | NUT killpower + `POWEROFF_WAIT=15m` | UPS cuts outlets even if mains is back; otherwise len reboots itself after 15 min | **Untested.** UPS lacks `shutdown.return`; behaviour if mains is already back is unknown |
| UPS cut outlets and the Kasa plug came back OFF | `../len-power/` watcher | Plug reachable but off after a "down-ups" report → switch on | Simulated only |
| GPU pods stuck after any unclean boot | `gpu-pod-cleanup/` | Timer deletes `UnexpectedAdmissionError` pods (3 min after boot, then every 15 min) | Working (ran after 12-11 freeze) |
| k3s datastore lost/corrupt | `k3s-backup/` | Nightly 01:30 age-encrypted backup to NAS → S3 | Restore-tested 2026-12-06 |
| Something's down and you're away | Uptime Kuma on the pihole (8 HTTP monitors) + ntfy "Homelab" topic | Alerts; the len-power watcher alerts on the same topic | Working |

Trial fixes in place (from 2026-12-12): BIOS RAM/PBO at stock (below) and **deepest CPU idle state disabled** (`cpu-idle/disable-deep-cstate.service`; measured cost ≈ 0 W on the UPS: 18.5% vs 18.6% load). Freezes happened at light load (CPU 6-13%), which fits the known Ryzen deep-idle freeze. Judge around mid-January 2027; next suspect is the old PSU.

Root cause of the freezes is still open (suspected Zen 3 on B350 firmware/hardware). See BIOS below.

## BIOS (ASUS ROG STRIX B350-F, BIOS 6203)
Changed **2026-12-12** to test whether the freezes stop (photo taken at save time):
- Ai Overclock Tuner D.O.C.P. → **Auto** (memory was DDR4-3200 CL16-20-20-38 at 1.35 V; now stock speed/timings/voltage)
- Precision Boost Overdrive Auto → **Disabled**
- Restore AC Power Loss = **Power On** (already set; required by len-power and NUT)
- Not found in menus: Power Supply Idle Control, Curve Optimizer.

If it freezes again with these: next try Power Supply Idle Control = Typical Current Idle (Advanced → AMD CBS, if it exists)
or Global C-state Control / Linux C6 disable, then a BIOS update past 6203. Change one thing at a time.

## Alerts (2026-12-12, `alerts/`)
- **UPS → ntfy:** `upsmon.conf` `NOTIFYCMD /usr/local/sbin/ups-notify.sh` + `NOTIFYFLAG` ONLINE, ONBATT, LOWBATT, FSD, SHUTDOWN,
  REPLBATT, NOCOMM. Script reads `NTFY_URL` from `/etc/homelab-alerts.env` (root:nut 640, not in git; same topic as Kuma).
  Logs: `journalctl -t ups-notify`.
- **k3s backup → Kuma:** drop-in `k3s-datastore-backup.service.d/kuma-push.conf` pushes to Kuma after each successful run.
- Install/update: copy `alerts/` to len as `~/alerts-stage` plus a `homelab-alerts.env` (`NTFY_URL="…"`,
  `KUMA_K3S_BACKUP_URL="http://10.0.0.125:3001/api/push/<token>?status=up&msg=OK"`), then `sudo sh ~/alerts-stage/install.sh`.
- Other backup monitors and Kuma setup: `../pihole/README.md`.

## Runbooks
**After a freeze:** note the date and what the screen and the board's Q-LEDs showed. Then check
`journalctl --list-boots`, `journalctl -b -1 -n 50` (where the log stops), `ls /var/crash`,
`cat /sys/class/watchdog/watchdog0/bootstatus`, Kuma's outage window, and on the pihole `journalctl -t len-watch`.

**Planned maintenance:** `sudo shutdown -h now` / `sudo reboot` are fine; len tells the watcher first.
Pause the watcher first (see `../len-power/README.md`) only if len will be powered on but off the network
for more than 15 min, or you'll cut its power by hand.

**Rebuilding len:** install files to the paths in the table below, `systemctl daemon-reload`,
enable the `.timer`/`.service` units, `sysctl --system`. Re-run `../len-power/len/install.sh` and
`../kubernetes/claude-ops/host/install.sh`. kdump: `apt install linux-crashdump` (sets the `crashkernel=` boot argument).

## Files
| Here | On len | Notes |
|---|---|---|
| `watchdog/sp5100-watchdog.service` | `/etc/systemd/system/` | Loads `sp5100_tco` explicitly: Ubuntu blacklists it, and `modules-load.d` does NOT work |
| `watchdog/watchdog.conf` | `/etc/systemd/system.conf.d/` | `RuntimeWatchdogSec=60s`, `RebootWatchdogSec=10min` |
| `watchdog/90-lockup-panic.conf` | `/etc/sysctl.d/` | `kernel.panic=10` comes from the kdump setup, not this file |
| `gpu-pod-cleanup/*` | `.sh` → `/usr/local/sbin/`, units → `/etc/systemd/system/` | |
| `k3s-backup/*` | same | Encrypted to laptop age key `age14t08…` (also in password manager) |
| `nut/*` | `/etc/nut/` (root:nut 640), `ups-shutdown.sh` → `/usr/local/sbin/` | `upsmon.conf` password redacted; `upsd.users` not copied (passwords). Comment lines stripped. No `NOTIFYCMD`: UPS events (on battery, replace battery) only go to the console, so there are no alerts |
| `cpu-idle/disable-deep-cstate.service` | `/etc/systemd/system/` | Writes 1 to `cpuidle/state2/disable` on all CPUs at boot. Revert command in the unit |
| `misc/wol-enable.service` | `/etc/systemd/system/` | Wake-on-LAN on `enp3s0` (magic packet can power len on from off) |
| `nvidia-driver/upgrade.sh` | `~/nvidia-upgrade.sh` | Host GPU driver swap (570 → 580, with rollback). Comes from the CUDA apt repo, which unattended-upgrades does not cover: driver security updates are manual |
| `misc/crontab-nathan` | `crontab -l` as nathan | Weekly Docker image/volume prune |

Not copied (stock or generated): k3s itself (`get.k3s.io`, version in CLAUDE_CONTEXT), `/etc/fstab`.

## Never tested for real (do these if you want certainty)
- **UPS outage path:** unplug the UPS from the wall and wait for len to shut down at 10 min left, then plug back in
  before the battery dies (power race). Takes the cluster down for ~45 min.
- **Watcher live power cycle:** with `dry_run: false`, simulate a freeze, e.g. pull len's network cable for 16 min.
  The router/NAS checks still pass, so it will power-cycle.
- **Plug power-on state:** whether the EP10 comes back ON after losing power. Test with a spare EP10 and a lamp.
