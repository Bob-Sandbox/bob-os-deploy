#!/usr/bin/env bash
# Run on your Mac. Downloads a Bob OS release bundle, checks it, and copies it with the VM
# scripts to an Oracle VM.
#
#   ./ship.sh <vm-ip> [version]     version defaults to the latest release
#
# BOBOS_VM_USER selects the SSH user (default opc, the Oracle Linux user).
set -euo pipefail

host=${1:?usage: ./ship.sh <vm-ip> [version]}
version=${2:-$(gh release view --repo Bob-Sandbox/bob-os --json tagName -q .tagName)}
version=${version#v}
user=${BOBOS_VM_USER:-opc}
here=$(cd "$(dirname "$0")" && pwd)
bundle=bobos-deploy-$version.tar.gz

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

gh release download "v$version" --repo Bob-Sandbox/bob-os --dir "$work" \
  --pattern "$bundle" --pattern SHA256SUMS
(cd "$work" && grep "  $bundle\$" SHA256SUMS | shasum -a 256 -c -)

scp "$work/$bundle" "$here/vm/host-setup.sh" "$here/vm/deploy.sh" "$here/vm/tls.sh" "$user@$host:"

cat <<EOF

Copied Bob OS $version to $user@$host. Next, on the VM (ssh $user@$host):

  ./host-setup.sh                          once per VM
  podman login ghcr.io -u <github-user>    once, with a read:packages token
  ./deploy.sh $version $host
EOF
