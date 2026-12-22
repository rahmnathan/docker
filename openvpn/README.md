# OpenVPN + HAProxy on len (public 443/80)

Remote-access VPNs, used while traveling, plus the front door for all public web traffic.
Runs as host Docker on `len` (10.0.0.33) from `~/docker/openvpn/`, outside Kubernetes.
WireGuard (UDP 51820) is separate, in `../wireguard`.

## Why it's built this way

- **OpenVPN on TCP 443 (and 80) must keep working.** Restrictive hotel/airplane Wi-Fi often only lets
  through 443/80, so the TCP VPN has to live on the same ports as the websites.
- **The apps must see real client IPs** (logs, Grafana/Kibana geolocation, brute-force protection).

These used to be solved with OpenVPN `port-share`: OpenVPN owned 443/80 and relayed non-VPN traffic to
Envoy. That relay is a plain TCP proxy, so Envoy only ever saw the relay's address, and every visitor
showed up as `10.42.0.1`. Since 2026-12-09, HAProxy owns the ports instead and passes the client
address on with PROXY protocol.

## Traffic flow

```
Internet ──► router (forwards TCP 443 and 80 to len) ──► haproxy (host network, :443 / :80)
                                                            │
                     first byte 0x00 (OpenVPN TCP packet) ──┼──► openvpn-tcp  127.0.0.1:1443  (from :443)
                                                            │    openvpn-http 127.0.0.1:1080  (from :80)
                                                            │
            anything else (TLS = 0x16, HTTP = a letter) ────┴──► Envoy NodePort with PROXY protocol v2
                                                                 :443 → 10.0.0.33:30876 (HTTPS)
                                                                 :80  → 10.0.0.33:31929 (HTTP)

UDP 1194 ──► openvpn (UDP), published directly, not involved
```

Cloudflare-proxied hostnames take the same path; their TCP peer is a Cloudflare edge, and Envoy takes
the visitor's IP from `X-Forwarded-For` only when the peer is in Cloudflare's ranges.

## The pieces

| Piece | Where | What it does |
|---|---|---|
| `haproxy` container | `docker-compose.yml`, `haproxy.cfg` | Splits by first byte, adds PROXY protocol for Envoy. Separate IPv4/IPv6 binds on purpose (a dual-stack socket reports IPv4 clients as `::ffff:a.b.c.d`, which doesn't match Cloudflare's IPv4 ranges). |
| `openvpn-tcp`, `openvpn-http` | `docker-compose.yml`, `openvpn-data-{tcp,http}/conf/openvpn.conf` | OpenVPN servers, published on localhost only. `port-share` is commented out (would relay stray non-VPN traffic without the client IP). `tls-auth` is on, matching the client profiles. |
| `openvpn` (UDP) | `docker-compose.yml`, `openvpn-data/conf` | Normal UDP VPN on 1194. |
| Envoy client-IP policy | `kubernetes/envoy-gateway/client-traffic-policy.yml` | `proxyProtocol.optional: true` (also accepts direct LAN connections to the NodePorts without the header) and `clientIPDetection.xForwardedFor.trustedCIDRs` = Cloudflare ranges. It is the gateway's only ClientTrafficPolicy: one targeting a single listener would replace it there rather than merge, so add new settings to this file. |
| Envoy NodePorts | `kubernetes/envoy-gateway/gateway.yml` (EnvoyProxy patch) | Fixed 30876 (HTTPS) / 31929 (HTTP); `haproxy.cfg` depends on them. |
| Log enrichment | `kubernetes/elk/values.yaml` (Logstash), `kubernetes/elk/logs-custom-template.json` | Turns Envoy's `downstream_remote_address` into `client_ip` + `client.geo.*`; parses LocalMovies stream lines. |
| LocalMovies | `LoggingFilter` in localmovie-media-manager | Logs the **last** `X-Forwarded-For` entry (appended by Envoy, can't be spoofed). |

## Operating it

- **Apply changes:** edit here, copy to `len:~/docker/openvpn/`, then
  `docker compose up -d haproxy openvpn-tcp openvpn-http`
  (after editing `haproxy.cfg` alone: `docker restart haproxy`). Check the config first:
  `docker run --rm -v $PWD/haproxy.cfg:/usr/local/etc/haproxy/haproxy.cfg:ro haproxy:3.2.29-alpine haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg`
- **Check web traffic:** Envoy access logs should show public client IPs in `downstream_remote_address`
  (`10.42.0.1` everywhere means the PROXY header is missing).
- **Check the VPN path without a client:** send a fake handshake and look for
  `TLS Error: cannot locate HMAC` in `docker logs openvpn-tcp`. That means it reached OpenVPN and tls-auth rejected it, which is correct:
  ```
  python3 -c 'import socket,struct,os;b=bytes([0x38])+os.urandom(8)+b"\0"*5;s=socket.create_connection(("127.0.0.1",443));s.sendall(struct.pack(">H",len(b))+b)'
  ```
  The real test is a client: `phone-tcp.ovpn` (`remote vpn.nathanrahm.com 443 tcp`) over mobile data.
- **Cloudflare IP ranges** are pinned in the two Envoy policies. If Cloudflare adds ranges
  (https://www.cloudflare.com/ips-v4, /ips-v6), visitors via the new edges show up as Cloudflare IPs
  until both files are updated.

## The OpenVPN image

`image/` builds `openvpn-server` (Alpine + OpenVPN + easy-rsa). It replaced kylemanna/openvpn (2020) on
2026-12-21; keys, certificates and client profiles stayed the same. `comp-lzo no` was removed from the
configs because newer Linux clients refuse a server that sends it; no profile uses compression.

- **Update:** bump the Alpine and OpenVPN versions in `image/Dockerfile` and the tag in `docker-compose.yml`, copy to
  len, then `docker compose build openvpn && docker compose up -d --no-deps openvpn`. Test, then do
  `openvpn-http` and `openvpn-tcp`. `--no-deps` keeps haproxy (all websites) out of it.
- **Certificates:** the CAs and revocation lists last until September 2035. **All server and client certificates
  expire on 2027-12-25**; renew them before that.
- `openvpn-data` (UDP), `-tcp` and `-http` each have their own CA, so a profile only works on its own server.
  No client was ever created for `-http` (port 80).

### Add or revoke a client

Run on len in `~/docker/openvpn` (use `openvpn-data-tcp` for the port 443 server). Asks for the CA passphrase.

```
docker run --rm -it -v $PWD/openvpn-data/conf:/etc/openvpn openvpn-server:2.7.10 client add NAME
docker run --rm -it -v $PWD/openvpn-data/conf:/etc/openvpn openvpn-server:2.7.10 client revoke NAME
docker restart openvpn   # after a revoke
```

`add` writes `NAME.ovpn` (contains the private key) to the data folder, owned by root. For the port 443 server
the profile gets port 443.

## Trade-offs to know

- If the `haproxy` container is down, **all public websites are down**, not just the VPN.
- OpenVPN's own logs show HAProxy's address (172.22.0.1) for TCP VPN clients, not their real IP.
- Optional PROXY protocol means a LAN device could forge a client IP by connecting straight to a
  NodePort; the internet can't, because the router only forwards 443/80 to HAProxy.
- Rollback: restore the pre-HAProxy compose file (publishing 443/80 directly on the OpenVPN containers),
  uncomment `port-share`, remove `haproxy`, `docker compose up -d`.
