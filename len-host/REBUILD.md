# Rebuilding len from nothing

For a dead SSD or a new machine. Practised on 2026-12-21 in a VM: the nightly k3s backup restored (same 26 namespaces,
53 workloads, 243 secrets as live; API up in 11 s) and a freshly installed node rejoined as `Ready`.
**Not practised:** apps running on the restored cluster with their NAS data, the GPU, and the containers outside Kubernetes.

What lives where:

| | Where | Comes back by |
|---|---|---|
| App data, databases | NAS (`/export/PersistentVolumes1`) | Nothing to do. NAS lost as well: `../nas-backup/README.md` first |
| Everything defined in Kubernetes, incl. all secrets | k3s backup on the NAS, 14 nights | Step 4 |
| VPN keys, tokens and passwords outside Kubernetes | `host-files.tar` inside the same backup | Step 6 (only in backups made after the 2026-12-21 script is installed) |
| Configuration without secrets | this repo | Steps 5-6 |

You need: a computer with the age key (laptop `~/.config/sops/age/keys.txt`, or the password manager) and the NAS running.

> **Never start the restored data on a machine that can reach the network while the real len is still running.** It has all
> the real secrets and acts as the real cluster: same databases, same certificates. For a practice run block IPv4 **and IPv6**.

## 1. Ubuntu
- Ubuntu 24.04, user `nathan`.
- **Hostname `nathan-system-product-name` and address `10.0.0.33`** (router reservation; new hardware has a new MAC).
  k3s refuses to start with another address, and another name shows up as a second node while the old one keeps its pods.
- BIOS settings: see `README.md`.

## 2. Packages
```bash
sudo apt install nfs-common age nut linux-crashdump ethtool
```
- `nfs-common` is essential: without it every pod with data hangs on `FailedMount: bad option`.
- Docker CE from docker.com, `sudo usermod -aG docker nathan`.
- NVIDIA driver 580 from the CUDA apt repo and `nvidia-container-toolkit` from nvidia.github.io. The GPU operator does
  not install the driver. Can wait: only Frigate, Ollama and SwarmUI need the GPU.

## 3. Install k3s without starting it
The version must match the backup (see Key Versions in CLAUDE_CONTEXT; v1.37.4+k3s1 on 2026-12-21).
```bash
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=v1.37.4+k3s1 INSTALL_K3S_SKIP_START=true sh -
```

## 4. Restore the cluster
On the laptop, with the newest backup from before the failure:
```bash
ssh nas ls /export/PersistentVolumes1/k3s-backups
scp nas:/export/PersistentVolumes1/k3s-backups/k3s-DATE-0130.tar.gz.age .
age -d -i ~/.config/sops/age/keys.txt k3s-DATE-0130.tar.gz.age | ssh len 'umask 077; mkdir -p ~/restore && tar -xz -C ~/restore'
rm k3s-DATE-0130.tar.gz.age
```
On len:
```bash
cd ~/restore
sudo mkdir -p /var/lib/rancher/k3s/server /etc/rancher/k3s
sudo cp -a k3s/server/. /var/lib/rancher/k3s/server/
sudo cp -a etc-rancher-k3s/. /etc/rancher/k3s/
sudo chown -R root:root /var/lib/rancher/k3s/server /etc/rancher/k3s
sudo systemctl start k3s
sudo k3s kubectl get nodes          # Ready within a minute
sudo k3s kubectl get pods -A        # images are downloaded again (~50 GB), so this takes a while
```
- Warnings about the missing node password are fine, k3s makes a new one.
- Changes made after the backup (up to a day) are missing: re-apply them from this repo.
- Postgres starts from its data on the NAS. Only if that is damaged: `../kubernetes/postgres-cloudnative/restore-test.yaml`
  shows how to restore from its own backups.
- GPU pods stay `Pending` until the driver is there.

## 5. Host services
Install the files listed in `README.md`, then `sudo systemctl daemon-reload`, `sudo sysctl --system`, and enable the units.
Then `../len-power/len/install.sh` and `../kubernetes/claude-ops/host/install.sh` (Claude needs a new `/login`).

## 6. VPN, HAProxy, DDNS, mail bridge
All public web traffic enters through the HAProxy container, so **no site works from outside until this is done**.
```bash
cd ~/restore && mkdir host && sudo tar -xpf host-files.tar -C host     # keys, tokens, passwords
```
Clone this repo to `~/docker`, copy `host/home/nathan/docker/{openvpn,wireguard,ddns}` over it, then in each folder
`docker compose up -d` (`openvpn` builds its own image first: `../openvpn/README.md`). Copy `host/etc/nut`,
`host/etc/homelab-alerts.env` and, to keep the old SSH identity, `host/etc/ssh` to `/etc`.
The mail bridge is not in the backup (2 GB of cached mail): sign in to Proton again.

Without `host-files.tar`: new OpenVPN and WireGuard keys and client profiles, a new Cloudflare token, new NUT passwords.

## 7. Check
- `kubectl get pods -A | grep -vE 'Running|Completed'`, all Uptime Kuma monitors green, one VPN connection from mobile data.
- `sudo systemctl start k3s-datastore-backup` works.
- `sudo rm -r ~/restore`: it holds every secret of the cluster.

## If the k3s backup is lost too
Everything can be installed again from `../kubernetes/`: each values file starts with its install command. Order: NFS
provisioner, cert-manager, Envoy Gateway, CloudNativePG + `postgres-18`, Keycloak, then the apps. Not practised, and known
to be harder:
- The NFS provisioner makes new, empty folders. Existing data has to be moved over or bound by hand.
- These secrets are not in git: most app passwords, `localmovie-firebase-key`, the push URLs for Kuma.
- `postgres-cloudnative/{postgres-cluster,barman-objectstore,postgres-backups}.yaml` need `-n postgres-18`, and the backup
  password in `postgres-backups.yaml` is not the real one.
