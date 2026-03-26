#!/usr/bin/env bash
# Phase 2: Bootstrap OpenClaw gateway over SSH

[[ $DRY_RUN -eq 1 ]] && { log "[dry-run] would bootstrap gateway at ${GATEWAY_HOST}"; return; }

wait_for_ssh "$GATEWAY_HOST"

log "Bootstrapping gateway at ${GATEWAY_HOST}..."

ssh_cmd "$GATEWAY_HOST" bash << REMOTE
set -euo pipefail

echo "==> apt packages"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ufw curl gnupg2 python3 qemu-guest-agent

echo "==> UFW"
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow in on tailscale0
ufw --force enable

echo "==> Tailscale install"
curl -fsSL https://tailscale.com/install.sh | sh

echo "==> Locale"
locale-gen en_US.UTF-8
update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

echo "==> Node.js 22"
curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nodejs

echo "==> OpenClaw ${OPENCLAW_VERSION}"
npm install -g openclaw@${OPENCLAW_VERSION} --silent

INSTALLED=\$(openclaw --version 2>/dev/null | grep -oE '[0-9]{4}\.[0-9]+\.[0-9]+' | head -1)
if [[ "\$INSTALLED" != "${OPENCLAW_VERSION}" ]]; then
  echo "ERROR: OpenClaw version mismatch — expected ${OPENCLAW_VERSION}, got \$INSTALLED" >&2
  echo "Hint: pass --openclaw-version \$INSTALLED or check npm for available versions" >&2
  exit 1
fi
echo "OpenClaw \$INSTALLED ok"

echo "==> openclaw config"
mkdir -p /root/.openclaw/devices
cat > /root/.openclaw/openclaw.json << JSON
{
  "gateway": {
    "port": ${GATEWAY_PORT},
    "bind": "custom",
    "customBindHost": "0.0.0.0",
    "auth": {
      "mode": "token",
      "token": "${TOKEN}"
    },
    "devices": {
      "autoApprove": "tailscale"
    },
    "tailscale": {
      "mode": "off"
    }
  }
}
JSON

echo '{}' > /root/.openclaw/devices/paired.json
echo '{}' > /root/.openclaw/devices/pending.json

echo "==> token env file"
mkdir -p /etc/openclaw
printf 'OPENCLAW_GATEWAY_TOKEN=%s\n' "${TOKEN}" > /etc/openclaw/gateway.env
chmod 600 /etc/openclaw/gateway.env

echo "==> systemd service"
cat > /etc/systemd/system/openclaw-gateway.service << UNIT
[Unit]
Description=OpenClaw Gateway
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
EnvironmentFile=/etc/openclaw/gateway.env
Environment=OPENCLAW_ALLOW_INSECURE_PRIVATE_WS=1
ExecStart=/usr/local/bin/openclaw gateway --port ${GATEWAY_PORT}
Restart=on-failure
RestartSec=10
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ReadWritePaths=/root/.openclaw /tmp

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable openclaw-gateway
systemctl start openclaw-gateway

sleep 4
ss -tlnp | grep "${GATEWAY_PORT}" || { echo "ERROR: Gateway not listening on ${GATEWAY_PORT}" >&2; exit 1; }
echo "Gateway listening ok"
REMOTE

# ── Tailscale auth ─────────────────────────────────────────────────────────────
log "Starting Tailscale on gateway..."
ssh_cmd "$GATEWAY_HOST" tailscale up --ssh --accept-dns=false --advertise-tags=tag:server 2>&1 | grep -E 'https://|already authenticated' || true

echo ""
warn "═══════════════════════════════════════════════════════════════"
warn "  ACTION REQUIRED: Tailscale auth for GATEWAY (${GATEWAY_HOST})"
warn "  Open the URL printed above in your browser and approve it."
warn "═══════════════════════════════════════════════════════════════"
read -rp "  Press Enter once you have approved the gateway in Tailscale... "

GATEWAY_TS_IP=$(ssh_cmd "$GATEWAY_HOST" tailscale ip --4 2>/dev/null) || {
  die "Tailscale not authenticated on gateway. Fix auth then re-run: ./claw-forge ... --phase 2 --resume"
}

ok "Gateway Tailscale IP: ${GATEWAY_TS_IP}"
state_set "GATEWAY_TS_IP" "$GATEWAY_TS_IP"
