#!/usr/bin/env bash
# Run on the VM. Deploys Bob OS, or upgrades it to another version.
#
#   ./deploy.sh <version> <public-ip>
#
# Needs ~/bobos-deploy-<version>.tar.gz (ship.sh copies it), host-setup.sh run once, and
# `podman login ghcr.io`.
#
# The settings live in ~/bobos/.env and are kept across versions: the database password and the
# vault key must not change on an upgrade. Each version is unpacked to ~/bobos/bobos-deploy-<v>,
# and ~/bobos/current points to the running one.
set -euo pipefail

version=${1:?usage: ./deploy.sh <version> <public-ip>}
public_ip=${2:?usage: ./deploy.sh <version> <public-ip>}
root=$HOME/bobos
env_file=$root/.env
bundle=$HOME/bobos-deploy-$version.tar.gz
dir=$root/bobos-deploy-$version
compose=(podman compose -f compose.yaml -f compose.sandboxes.yaml)

[ -f "$bundle" ] || { echo "Missing $bundle. Run ship.sh on your Mac first." >&2; exit 1; }
podman login --get-login ghcr.io >/dev/null 2>&1 \
  || { echo "Sign in to the registry first: podman login ghcr.io -u <github-user>" >&2; exit 1; }

# Sets KEY=VALUE in the env file: replaces the line in place (later lines refer to earlier
# ones, such as BOBOS_VERSION), or appends it when the file has no such line.
set_var() {
  local key=$1 value=$2
  if grep -q "^$key=" "$env_file"; then
    sed -i "s|^$key=.*|$key=$(printf '%s' "$value" | sed 's/[\\|&]/\\&/g')|" "$env_file"
  else
    printf '%s=%s\n' "$key" "$value" >> "$env_file"
  fi
}

mkdir -p "$root"
tar xzf "$bundle" -C "$root"

if [ ! -f "$env_file" ]; then
  echo "First deploy: creating $env_file with new secrets."
  server_image=ghcr.io/bob-sandbox/bobos-server:$version
  install -m 600 "$dir/.env.example" "$env_file"
  set_var BOBOS_API_TOKEN "$(podman run --rm "$server_image" bobos-admin token create)"
  set_var BOBOS_VAULT_KEY "$(podman run --rm "$server_image" bobos-admin vault create-key)"
  set_var POSTGRES_PASSWORD "$(openssl rand -hex 24)"
  set_var BOBOS_ENGINE_SOCKET "/run/user/$(id -u)/podman/podman.sock"
  # Sandboxes already drop private and link-local addresses; the public one must be listed.
  set_var BOBOS_EGRESS_BLOCK "$public_ip"
  first=1
elif [ "$(podman inspect -f '{{.State.Running}}' bobos-server 2>/dev/null)" = true ]; then
  backup=$root/backup-$(date +%Y%m%d-%H%M%S).dump
  echo "Upgrade: backing up the database to $backup."
  podman exec bobos-server bobos-admin backup --out - > "$backup"
fi

set_var BOBOS_VERSION "$version"
ln -sf "$env_file" "$dir/.env"
ln -sfn "$dir" "$root/current"

cd "$dir"
"${compose[@]}" pull
"${compose[@]}" up -d

# Start the stack at boot. Rootless Podman does not do it by itself, even with restart policies.
mkdir -p "$HOME/.config/systemd/user"
cat > "$HOME/.config/systemd/user/bobos.service" <<'EOF'
[Unit]
Description=Bob OS
Wants=network-online.target podman.socket
After=network-online.target podman.socket

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=%h/bobos/current
ExecStart=/usr/bin/podman compose -f compose.yaml -f compose.sandboxes.yaml up -d
ExecStop=/usr/bin/podman compose -f compose.yaml -f compose.sandboxes.yaml stop

[Install]
WantedBy=default.target
EOF
systemctl --user daemon-reload
systemctl --user enable bobos.service

for _ in $(seq 60); do
  curl -fsS http://127.0.0.1:7700/v1/health >/dev/null 2>&1 && break
  sleep 2
done
"${compose[@]}" exec -T server bobos-admin doctor

echo
echo "Bob OS $version runs on 127.0.0.1:7700. The installation token is BOBOS_API_TOKEN in $env_file."
if [ -n "${first:-}" ]; then
  echo "Keep a copy of BOBOS_VAULT_KEY from $env_file off this VM: without it, stored secrets are lost."
fi
