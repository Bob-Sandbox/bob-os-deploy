#!/usr/bin/env bash
# Run once on the VM (Oracle Linux 9, AlmaLinux 9 or Rocky Linux 9), as the user that runs
# Bob OS, over a real SSH login. Installs Podman and podman-compose, starts the user's Podman
# socket, and keeps the user's containers running after logout. Safe to run again.
set -euo pipefail

[ "$(id -u)" -ne 0 ] || { echo "Run as the Bob OS user, not as root." >&2; exit 1; }

# Podman first, from the base repositories only: with EPEL enabled, dnf can satisfy Podman's
# iptables dependency with iptables-legacy, whose kernel module a rootless user cannot load.
sudo dnf install -y podman openssl
if rpm -q iptables-legacy >/dev/null; then
  sudo dnf swap -y iptables-legacy iptables-nft
fi

# podman-compose comes from EPEL. Oracle Linux has its own copy, the developer EPEL repository.
. /etc/os-release
case "$ID" in
  ol)
    sudo dnf install -y oracle-epel-release-el9
    sudo dnf config-manager --enable ol9_developer_EPEL
    ;;
  almalinux | rocky) sudo dnf install -y epel-release ;;
  *) echo "Unsupported distribution '$ID': use Oracle Linux 9, AlmaLinux 9 or Rocky Linux 9." >&2; exit 1 ;;
esac
sudo dnf install -y podman-compose

version=$(podman version --format '{{.Client.Version}}')
if [ "$(printf '%s\n' 4.9 "$version" | sort -V | head -1)" != 4.9 ]; then
  echo "Podman $version is too old: Bob OS needs 4.9 or later." >&2
  exit 1
fi

systemctl --user enable --now podman.socket
sudo loginctl enable-linger "$USER"

echo "Podman $version, socket /run/user/$(id -u)/podman/podman.sock. The host is ready."
