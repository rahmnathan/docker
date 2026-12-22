#!/bin/sh
# Adds or revokes a VPN client. Needs the data folder mounted writable; see README.md.
#   client add NAME      -> new certificate + /etc/openvpn/NAME.ovpn
#   client revoke NAME   -> updates the revocation list (restart the server container afterwards)
set -eu
umask 077

server=vpn.nathanrahm.com
conf=/etc/openvpn
pki=$conf/pki
action=${1:-}
name=${2:-}

case "$name" in
    ""|*[!A-Za-z0-9_-]*) echo "usage: client add|revoke NAME (letters, digits, - and _)" >&2; exit 2 ;;
esac

case "$action" in
add)
    easyrsa build-client-full "$name" nopass
    port=$(awk '$1 == "port" {print $2}' "$conf/openvpn.conf")
    proto=$(awk '$1 == "proto" {print $2}' "$conf/openvpn.conf")
    {
        printf 'client\nnobind\ndev tun\nremote-cert-tls server\nremote %s %s %s\n' "$server" "$port" "$proto"
        printf 'key-direction 1\nredirect-gateway def1\n'
        echo "<key>";      cat "$pki/private/$name.key";                echo "</key>"
        echo "<cert>";     openssl x509 -in "$pki/issued/$name.crt";    echo "</cert>"
        echo "<ca>";       cat "$pki/ca.crt";                           echo "</ca>"
        echo "<tls-auth>"; cat "$pki/ta.key";                           echo "</tls-auth>"
    } > "$conf/$name.ovpn"
    echo "Profile written to $conf/$name.ovpn (contains the private key)"
    ;;
revoke)
    easyrsa revoke "$name"
    # same 10-year lifetime as the certificate authority: an expired list locks every client out
    EASYRSA_CRL_DAYS=3650 easyrsa gen-crl
    echo "Restart the server container to apply the new revocation list"
    ;;
*)
    echo "usage: client add|revoke NAME" >&2; exit 2 ;;
esac
