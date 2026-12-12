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


async def plug(host, action):
    from kasa import Discover  # imported lazily: only needed when len is down
    dev = await Discover.discover_single(host)
    try:
        await dev.update()
        if action == "status":
            return dev.is_on
        if action == "on":
            await dev.turn_on()
        elif action == "cycle":
            await dev.turn_off()
            await asyncio.sleep(OFF_SECONDS)
            await dev.turn_on()
        return True
    finally:
        await dev.disconnect()


def log_once(st, key, msg):
    """Log a 'still in this situation' message once instead of every minute."""
    if st.get("noted") != key:
        log(msg)
        st["noted"] = key


def main():
    conf = load(CONF_PATH, {})
    dry = conf.get("dry_run", True)
    host = conf.get("plug", "10.0.0.25")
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
        for k in ("down_since", "cycled_at", "gave_up", "ups_on_done", "ups_alerted", "plug_back_at", "noted"):
            st.pop(k, None)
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
                on = asyncio.run(plug(host, "status"))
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
                        asyncio.run(plug(host, "on"))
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
    if dry:
        notify(conf, "len frozen - would power-cycle", msg + " Would power-cycle the Main Server plug now.", "urgent")
    else:
        try:
            asyncio.run(plug(host, "cycle"))
            notify(conf, "len frozen - power-cycled", msg + f" Power-cycled the plug ({OFF_SECONDS}s off).", "urgent")
        except Exception as e:
            notify(conf, "len frozen - power cycle FAILED", msg + f" Plug error: {e.__class__.__name__}: {e}", "urgent")
    st["cycled_at"] = now
    st["cycles"].append(now)
    save(WATCH_PATH, st)


if __name__ == "__main__":
    main()
