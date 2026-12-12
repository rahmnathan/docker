#!/bin/sh
logger "UPS critical: stopping k3s before shutdown"

# Give k3s up to 3 minutes to stop cleanly, but don't hang forever.
timeout 180 systemctl stop k3s || logger "k3s stop timed out or failed during UPS shutdown"

sync

/sbin/shutdown -h now
