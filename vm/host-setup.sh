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

# The sandbox firewall uses nftables `reject` and `ct state` rules. A container in a rootless
# user namespace cannot load their kernel modules, so load them on the host, now and at boot.
printf 'nft_reject_inet\nnft_ct\n' | sudo tee /etc/modules-load.d/bobos-nftables.conf >/dev/null
sudo systemctl restart systemd-modules-load.service

# Bob OS limits the CPU of sandboxes and image builds. systemd gives rootless users only the
# memory and pids cgroup controllers, so delegate cpu too. A user manager gets the change when it
# starts, so restart this user's one. That stops the user's containers. If Bob OS is already
# deployed, start it again afterwards: the start that the restart triggers can race the cleanup
# of the stopped containers and fail.
delegate=/etc/systemd/system/user@.service.d/delegate.conf
if ! grep -qs '^Delegate=.*\bcpu\b' "$delegate"; then
  sudo mkdir -p "$(dirname "$delegate")"
  printf '[Service]\nDelegate=cpu cpuset io memory pids\n' | sudo tee "$delegate" >/dev/null
  sudo systemctl daemon-reload
  sudo systemctl restart "user@$(id -u).service"
  if [ -f "$HOME/.config/systemd/user/bobos.service" ]; then
    systemctl --user restart bobos.service
  fi
fi

systemctl --user enable --now podman.socket
sudo loginctl enable-linger "$USER"

echo "Podman $version, socket /run/user/$(id -u)/podman/podman.sock. The host is ready."
