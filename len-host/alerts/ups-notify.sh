#!/bin/sh
# NOTIFYCMD for upsmon (runs as user nut): $1 = message, $NOTIFYTYPE = event.
# Sends to the Homelab ntfy topic (same as Uptime Kuma), URL in /etc/homelab-alerts.env (root:nut 640).
. /etc/homelab-alerts.env
case "${NOTIFYTYPE:-}" in
  ONBATT|LOWBATT|FSD|SHUTDOWN|NOCOMM) prio=urgent; tags=warning ;;
  REPLBATT)                           prio=high;   tags=battery ;;
  ONLINE)                             prio=default; tags=white_check_mark ;;
  *)                                  prio=default; tags=electric_plug ;;
esac
logger -t ups-notify "${NOTIFYTYPE:-?}: $1"
curl -fsS -m 10 --retry 2 -H "Title: UPS ${NOTIFYTYPE:-event} (len)" -H "Priority: $prio" -H "Tags: $tags" \
  -d "$1" "$NTFY_URL" >/dev/null 2>&1 || logger -t ups-notify "ntfy send failed"
exit 0
