"""List Deluge torrents as JSON (read-only). Run on the nuc: python3 - < deluge_list.py"""
import json, sys
from twisted.internet import reactor, defer
from deluge.ui.client import client
from deluge.log import setup_logger
setup_logger(level="error")
FIELDS = ["name", "state", "progress", "total_size", "time_added", "completed_time",
          "tracker_host", "download_location", "files", "num_files", "hash"]

@defer.inlineCallbacks
def main():
    try:
        yield client.connect()  # localhost:58846, localclient auth picked up automatically
        torrents = yield client.core.get_torrents_status({}, FIELDS)
        out = []
        for h, t in torrents.items():
            out.append({
                "hash": h, "name": t["name"], "state": t["state"], "progress": round(t["progress"], 1),
                "size_bytes": t["total_size"], "time_added": int(t["time_added"]),
                "completed_time": int(t.get("completed_time") or 0), "tracker": t["tracker_host"],
                "save_path": t["download_location"], "num_files": t["num_files"],
                "files": [f["path"] for f in t["files"]][:50],
            })
        out.sort(key=lambda x: x["time_added"], reverse=True)
        json.dump(out, sys.stdout, indent=1)
    except Exception as e:
        print(json.dumps({"error": repr(e)}))
    finally:
        if client.connected(): yield client.disconnect()
        reactor.stop()

reactor.callWhenRunning(main)
reactor.run()
