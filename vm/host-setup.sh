#!/usr/bin/env bash
# Run once on the Oracle Linux 9 VM, as the user that runs Bob OS (opc), over a real SSH login.
# Installs Podman and podman-compose, starts the user's Podman socket, and keeps the user's
# containers running after logout. Safe to run again.
set -euo pipefail

[ "$(id -u)" -ne 0 ] || { echo "Run as the Bob OS user, not as root." >&2; exit 1; }

# podman-compose is in Oracle's developer EPEL repository, not in the base repositories.
sudo dnf install -y oracle-epel-release-el9
sudo dnf config-manager --enable ol9_developer_EPEL
sudo dnf install -y podman podman-compose openssl

version=$(podman version --format '{{.Client.Version}}')
if [ "$(printf '%s\n' 4.9 "$version" | sort -V | head -1)" != 4.9 ]; then
  echo "Podman $version is too old: Bob OS needs 4.9 or later." >&2
  exit 1
fi

systemctl --user enable --now podman.socket
sudo loginctl enable-linger "$USER"

echo "Podman $version, socket /run/user/$(id -u)/podman/podman.sock. The host is ready."
