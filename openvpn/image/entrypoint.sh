#!/bin/sh
# Starts the OpenVPN server on /etc/openvpn/openvpn.conf (mounted read-only).
# "docker run ... IMAGE <command>" runs that command instead (e.g. easyrsa).
set -eu

if [ $# -gt 0 ]; then
    exec "$@"
fi

conf=/etc/openvpn

mkdir -p /dev/net
[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200

# VPN clients reach the internet and the LAN through this container's address
iptables -t nat -C POSTROUTING -s 192.168.255.0/24 -o eth0 -j MASQUERADE 2>/dev/null ||
    iptables -t nat -A POSTROUTING -s 192.168.255.0/24 -o eth0 -j MASQUERADE

# OpenVPN rereads the revocation list as "nobody", which can't open pki/, so give it a readable copy.
# No list = refuse to start: without it, revoked clients could connect again.
install -m 644 "$conf/pki/crl.pem" /run/openvpn-crl.pem

exec openvpn --config "$conf/openvpn.conf" --client-config-dir "$conf/ccd" --crl-verify /run/openvpn-crl.pem
