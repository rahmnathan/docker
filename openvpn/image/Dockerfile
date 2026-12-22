# OpenVPN server for the three VPN containers; replaces kylemanna/openvpn (last built 2020).
# Same data folders and behaviour. Update: bump both versions here and the image tag in docker-compose.yml
# (available versions: https://pkgs.alpinelinux.org/packages?name=openvpn).
FROM alpine:3.25.1

ARG OPENVPN_VERSION=2.7.10
RUN apk add --no-cache "openvpn=~${OPENVPN_VERSION}" iptables easy-rsa

# easy-rsa is only used by client.sh (add/revoke a client), see README.md
ENV EASYRSA=/usr/share/easy-rsa \
    EASYRSA_PKI=/etc/openvpn/pki \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/share/easy-rsa

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY client.sh /usr/local/bin/client
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
