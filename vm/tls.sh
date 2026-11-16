#!/usr/bin/env bash
# Run on the VM after deploy.sh. Puts Caddy in front of Bob OS: HTTPS on port 443, with a
# Let's Encrypt certificate for <hostname>, proxied to the API on 127.0.0.1:7700.
#
#   ./tls.sh <hostname>
#
# Without a domain of your own, use the VM's IP with dashes under sslip.io, for example
# 18-116-207-92.sslip.io: sslip.io resolves that name to the IP. Ports 80 and 443 must be open to
# the internet, because Let's Encrypt checks port 80 before it issues the certificate.
set -euo pipefail

host=${1:?usage: ./tls.sh <hostname>}

# Caddy is in EPEL, which host-setup.sh enabled.
sudo dnf install -y caddy

# The event stream uses server-sent events, so the proxy must not buffer (flush_interval -1).
sudo tee /etc/caddy/Caddyfile >/dev/null <<EOF
$host {
	reverse_proxy 127.0.0.1:7700 {
		flush_interval -1
	}
}
EOF

if systemctl is-active --quiet firewalld; then
  sudo firewall-cmd --permanent --add-service=http --add-service=https
  sudo firewall-cmd --reload
fi

sudo systemctl enable caddy
sudo systemctl restart caddy

for _ in $(seq 60); do
  curl -fsS "https://$host/v1/health" >/dev/null 2>&1 && break
  sleep 2
done
curl -fsS "https://$host/v1/health"
echo
echo "Bob OS answers on https://$host"
