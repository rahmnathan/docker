#!/usr/bin/env python3
"""Power-cycle len through its Kasa plug when it hard-freezes.

Runs on the pihole from cron every minute (see deploy.sh). The watchdog on len
can't recover from its freezes (hang below the kernel), so this cuts power from
outside, like a manual power cycle. The BIOS "Restore AC Power Loss = Power On"
setting then boots len.

Decision rules (all must hold before a power cycle):
  * len's last report is "up" (len-power-state.service on len reports "down" /
    "down-ups" on every clean shutdown or reboot, including NUT's UPS shutdown;
    a freeze reports nothing)
  * len has answered neither ping nor TCP 22/6443 for DOWN_MIN
  * the router and the NAS answer (otherwise it's the network, not len)
  * no power cycle already pending, and fewer than MAX_CYCLES_24H in 24 h
After a cycle it waits RECOVER_WAIT for len to return, then alerts and gives up
until len is seen up again.

Special case "down-ups": after a NUT low-battery shutdown, if the plug is
reachable (so the UPS outlets are live again = mains back) but switched OFF,
turn it on once so len gets its AC-restore power-on.

The plug is identified by its MAC address, never by IP alone: its DHCP address
changes (10.0.0.25 -> .2 in Dec 2026), and other Kasa plugs (aquarium filter)
are on the same network. While len is up, the plug is looked up once an hour and
an alert is sent if it is missing.

dry_run (config) logs and notifies what it would do without touching the plug.
"""
import asyncio
import json
import os
import socket
import subprocess
import syslog
import time
import urllib.request

HOME = os.path.expanduser("~")
STATE_DIR = f"{HOME}/.local/state/len-power"
CONF_PATH = f"{HOME}/.config/len-power/config.json"
WATCH_PATH = f"{STATE_DIR}/watch.json"
LEN_STATE_PATH = f"{STATE_DIR}/len-state.json"

LEN = "10.0.0.33"
LEN_PORTS = (22, 6443)
WITNESSES = ("10.0.0.1", "10.0.0.195")  # router, NAS
DOWN_MIN = 15 * 60       # longer than a kdump capture + reboot
RECOVER_WAIT = 20 * 60
MAX_CYCLES_24H = 2
OFF_SECONDS = 15
PLUG_CHECK_EVERY = 3600
PLUG_MISSES_ALERT = 3    # hourly lookups in a row without finding the plug

syslog.openlog("len-watch")


def log(msg):
    syslog.syslog(msg)


def ping(host):
    return subprocess.run(["ping", "-c", "1", "-W", "2", host],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def tcp(host, port):
    try:
        socket.create_connection((host, port), timeout=3).close()
        return True
    except OSError:
        return False


def len_alive():
    return ping(LEN) or any(tcp(LEN, p) for p in LEN_PORTS)


def load(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def save(path, obj):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(obj, f)
    os.replace(tmp, path)


def notify(conf, title, msg, prio="high"):
    if conf.get("dry_run", True):
        title = "[dry run] " + title
    log(f"{title}: {msg}")
    url = conf.get("ntfy_url")
    if not url:
        return
    req = urllib.request.Request(url, data=msg.encode(),
                                 headers={"Title": title, "Priority": prio, "Tags": "electric_plug"})
    try:
        urllib.request.urlopen(req, timeout=10).close()
    except OSError as e:
        log(f"ntfy failed: {e}")


class PlugNotFound(Exception):
    """len's plug wasn't found; nothing was switched."""


def norm_mac(mac):
    return (mac or "").replace("-", ":").upper()


async def find_plug(conf, st):
    """Return the connected plug whose MAC matches the config. Read-only."""
    from kasa import Discover  # imported lazily: slow to load on the Pi
    want = norm_mac(conf.get("plug_mac"))
    if not want:
        raise PlugNotFound("plug_mac missing in config.json")
    found = None
    if st.get("plug_ip"):
        try:
            found = await Discover.discover_single(st["plug_ip"], discovery_timeout=5)
        except Exception:  # moved or offline: search the network below
            pass
    if found is not None and norm_mac(found.mac) != want:
        await found.disconnect()
        found = None
    if found is None:
        for dev in (await Discover.discover(discovery_timeout=6)).values():
            if found is None and norm_mac(dev.mac) == want:
                found = dev
            else:
                await dev.disconnect()
    if found is None:
        raise PlugNotFound(f"no Kasa plug with MAC {want} on the network")
    try:
        await found.update()
    except Exception as e:
        await found.disconnect()
        raise PlugNotFound(f"plug at {found.host} doesn't respond: {e.__class__.__name__}")
    st["plug_ip"] = found.host
    return found


async def plug(conf, st, action):
    """status | on | cycle. PlugNotFound means nothing was switched."""
    dev = await find_plug(conf, st)
    try:
        if action == "status":
            return dev.is_on
        if action == "on":
            await dev.turn_on()
        elif action == "cycle":
            try:
                await dev.turn_off()
                await asyncio.sleep(OFF_SECONDS)
            finally:  # also when the reply to turn_off got lost
                await dev.turn_on()
        return True
    finally:
        await dev.disconnect()


def check_plug(conf, st, now):
    """Hourly while len is up: make sure the plug could be used if needed."""
    if now - st.get("plug_checked_at", 0) < PLUG_CHECK_EVERY:
        return
    st["plug_checked_at"] = now
    try:
        asyncio.run(plug(conf, st, "status"))
    except Exception as e:
        st["plug_misses"] = st.get("plug_misses", 0) + 1
        log(f"plug check failed ({st['plug_misses']}x): {e.__class__.__name__}: {e}")
        if st["plug_misses"] == PLUG_MISSES_ALERT:
            notify(conf, "len's plug not found", f"len is fine, but it couldn't be power-cycled after a freeze: {e}")
        return
    if st.pop("plug_misses", 0) >= PLUG_MISSES_ALERT:
        notify(conf, "len's plug is back", f"Found at {st['plug_ip']}.", "default")


def log_once(st, key, msg):
    """Log a 'still in this situation' message once instead of every minute."""
    if st.get("noted") != key:
        log(msg)
        st["noted"] = key


def main():
    conf = load(CONF_PATH, {})
    dry = conf.get("dry_run", True)
    os.makedirs(STATE_DIR, exist_ok=True)
    st = load(WATCH_PATH, {})
    reported = load(LEN_STATE_PATH, {}).get("state", "unknown")
    now = time.time()
    st["cycles"] = [t for t in st.get("cycles", []) if now - t < 86400]

    if len_alive():
        if st.get("down_since"):
            mins = (now - st["down_since"]) / 60
            if st.get("cycled_at"):
                notify(conf, "len is back", f"len answered again {mins:.0f} min after it went down.", "default")
            else:
                log(f"len reachable again after {mins:.0f} min")
        for k in ("down_since", "cycled_at", "gave_up", "ups_on_done", "ups_alerted", "plug_back_at", "noted", "plug_failed"):
            st.pop(k, None)
        check_plug(conf, st, now)
        save(WATCH_PATH, st)
        return

    if not all(ping(w) for w in WITNESSES):
        log_once(st, "net", "len unreachable but router/NAS are too - network problem, not acting")
        st.pop("down_since", None)  # restart the clock once the network is back
        save(WATCH_PATH, st)
        return

    if not st.get("down_since"):
        st["down_since"] = now
        log(f"len unreachable (last report: {reported})")
    down = now - st["down_since"]

    if reported == "down-ups":
        if not st.get("ups_alerted"):
            try:
                on = asyncio.run(plug(conf, st, "status"))
            except Exception as e:  # plug unpowered (UPS outlets off) or offline
                on = None
                log_once(st, "ups-plug-unreachable", f"after UPS shutdown: plug not reachable ({e.__class__.__name__})")
            if on is not None:
                st.setdefault("plug_back_at", now)
                if now - st["plug_back_at"] > RECOVER_WAIT:
                    notify(conf, "len didn't come back after UPS shutdown",
                           f"Power has been back {RECOVER_WAIT // 60}+ min (plug reachable, {'on' if on else 'off'}) but len hasn't booted. Needs hands-on.", "urgent")
                    st["ups_alerted"] = True
            if on is False and not st.get("ups_on_done"):
                if dry:
                    notify(conf, "len: plug off after UPS shutdown", "Mains looks back (plug reachable) but the plug is OFF - would switch it ON so len powers up.")
                else:
                    try:
                        asyncio.run(plug(conf, st, "on"))
                        notify(conf, "len: plug switched on", "Mains is back after the UPS shutdown but the plug was OFF - switched it ON so len powers up.")
                    except Exception as e:
                        notify(conf, "len: plug switch-on FAILED", f"{e.__class__.__name__}: {e}", "urgent")
                st["ups_on_done"] = True
        save(WATCH_PATH, st)
        return

    if reported != "up":
        log_once(st, f"reported-{reported}", f"len down, last report '{reported}' - intentional, leaving it alone")
        save(WATCH_PATH, st)
        return

    if st.get("gave_up"):
        save(WATCH_PATH, st)
        return

    if st.get("cycled_at"):
        if now - st["cycled_at"] > RECOVER_WAIT:
            notify(conf, "len still down after power cycle",
                   f"len hasn't come back {RECOVER_WAIT // 60} min after the power cycle. Giving up - needs hands-on.", "urgent")
            st["gave_up"] = True
        elif not dry:  # make sure the plug didn't stay off (switch-on failed or was interrupted)
            try:
                if not asyncio.run(plug(conf, st, "status")):
                    asyncio.run(plug(conf, st, "on"))
                    log("plug was still off after the power cycle - switched it on")
            except Exception as e:
                log(f"plug check after the power cycle failed: {e.__class__.__name__}: {e}")
        save(WATCH_PATH, st)
        return

    if down < DOWN_MIN:
        save(WATCH_PATH, st)
        return

    if len(st["cycles"]) >= MAX_CYCLES_24H:
        notify(conf, "len down - power-cycle limit reached",
               f"len unreachable {down / 60:.0f} min; already power-cycled {len(st['cycles'])}x in 24 h. Not trying again.", "urgent")
        st["gave_up"] = True
        save(WATCH_PATH, st)
        return

    msg = f"len unreachable for {down / 60:.0f} min (last report: up; router+NAS fine)."
    st["cycled_at"] = now
    st["cycles"].append(now)
    if dry:
        notify(conf, "len frozen - would power-cycle", msg + " Would power-cycle the Main Server plug now.", "urgent")
        save(WATCH_PATH, st)
        return
    save(WATCH_PATH, st)  # before switching: an interrupted cycle must not repeat, but be checked next minute
    try:
        asyncio.run(plug(conf, st, "cycle"))
        notify(conf, "len frozen - power-cycled", msg + f" Power-cycled the plug ({OFF_SECONDS}s off).", "urgent")
    except PlugNotFound as e:  # nothing switched: try again next minute, alert once
        st.pop("cycled_at")
        st["cycles"].pop()
        log(f"plug not found: {e}")
        if not st.get("plug_failed"):
            st["plug_failed"] = True
            notify(conf, "len frozen - plug not found", msg + f" {e}. Trying again every minute.", "urgent")
    except Exception as e:
        notify(conf, "len frozen - power cycle had an error", msg + f" {e.__class__.__name__}: {e}. Checking every minute that the plug is on.", "urgent")
    save(WATCH_PATH, st)


if __name__ == "__main__":
    main()
