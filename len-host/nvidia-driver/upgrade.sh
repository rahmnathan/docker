#!/bin/bash
# Swap the host NVIDIA driver branch on len, then reboot only if the new kernel module really built.
#   sudo ./upgrade.sh prepare    download packages for the new driver AND the rollback (no downtime, no changes)
#   sudo ./upgrade.sh install    install, verify, ask, reboot (everything on len is down during the reboot)
#   sudo ./upgrade.sh rollback   back to the old driver, verify, ask, reboot
# Packages come from the CUDA apt repo (pinned above Ubuntu's). Unattended-upgrades doesn't cover that repo,
# so driver security updates are manual.
set -euo pipefail
NEW_PKG=nvidia-driver-580 NEW_VER=580.196.11-1ubuntu1
OLD_PKG=nvidia-driver-570 OLD_VER=570.211.01-0ubuntu1
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l   # l = only list; never restart k3s/docker mid-install
APT=(apt-get -y -o Dpkg::Options::=--force-confold)

# Refuse if apt wants to remove anything except old driver-branch packages (libnvidia-*-5xx, nvidia-*-5xx, xserver-…)
guard() {
  local sim extra   # $1 = pkg=version, or -f to check the repair of an interrupted install
  sim=$(apt-get -s install "$1") || { echo "STOP: apt can't work out the install of $1"; exit 1; }
  extra=$(awk '/^Remv/{print $2}' <<<"$sim" | sed 's/:.*//' | grep -vE '^(lib)?nvidia-.*-5[0-9]{2}$|^xserver-xorg-video-nvidia-5[0-9]{2}$' || true)
  [ -z "$extra" ] || { echo "STOP: apt would also remove:"; echo "$extra"; exit 1; }
}

swap() {
  local pkg=$1 ver=$2 want=${2%%-*} k bad=0 a
  # libnvidia-extra-570 ships files that moved into libnvidia-gl-580 without a package conflict, so dpkg refuses to
  # overwrite them (broke the install 2026-12-18). Nothing depends on it; also finishes a half-done install.
  if [ "$pkg" = "$NEW_PKG" ] && dpkg -s libnvidia-extra-570 >/dev/null 2>&1; then dpkg --remove libnvidia-extra-570; fi
  # Half-done earlier run: apt accepts only a bare "-f install" until that is finished
  if ! apt-get check >/dev/null 2>&1; then
    echo "Finishing the interrupted install first..."; guard -f; "${APT[@]}" "${@:3}" -f install
  fi
  guard "$pkg=$ver"
  "${APT[@]}" "${@:3}" install "$pkg=$ver"
  if [ -n "$(dpkg --audit)" ]; then echo "STOP: some packages are not fully installed. NOT rebooting."; dpkg --audit; exit 1; fi
  update-initramfs -u -k all
  for k in $(dpkg -l 'linux-image-[0-9]*' | awk '/^ii/{sub("linux-image-","",$2); print $2}'); do
    a=$(modinfo -k "$k" -F version nvidia 2>/dev/null || echo MISSING)
    echo "kernel $k: nvidia module $a"; [ "$a" = "$want" ] || bad=1
  done
  if [ $bad = 1 ]; then
    echo "STOP: module missing or wrong version. NOT rebooting. Running pods keep the old driver for now."
    echo "See: dkms status; /var/lib/dkms/nvidia/*/build/make.log"; exit 1
  fi
  echo; read -rp "Driver $want is ready. Reboot len now? [y/N] " a
  [ "$a" = y ] && systemctl reboot || echo "Not rebooting. New GPU work will fail until you do: sudo reboot"
}

case "${1:-}" in
  prepare)
    apt-get update -qq
    guard "$NEW_PKG=$NEW_VER"
    "${APT[@]}" install --download-only "$NEW_PKG=$NEW_VER"
    # Old driver is installed, so list its packages explicitly
    mapfile -t old < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package}:${Architecture}=${Version}\n' | awk -v v="=$OLD_VER" '$1=="ii" && index($2,v){print $2}')
    install -d -o _apt /var/cache/nvidia-rollback; (cd /var/cache/nvidia-rollback && apt-get download "${old[@]}")
    cp -n /var/cache/nvidia-rollback/*.deb /var/cache/apt/archives/
    echo "OK: new driver downloaded, ${#old[@]} rollback packages in /var/cache/nvidia-rollback" ;;
  install)  swap "$NEW_PKG" "$NEW_VER" ;;
  rollback) swap "$OLD_PKG" "$OLD_VER" -o Dpkg::Options::=--force-overwrite ;;   # same overlap, other direction
  *) sed -n '2,7p' "$0" | sed 's/^# //'; exit 2 ;;
esac
