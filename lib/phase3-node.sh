#!/usr/bin/env bash
# Phase 3: Bootstrap OpenClaw node over SSH

[[ $DRY_RUN -eq 1 ]] && { log "[dry-run] would bootstrap node at ${NODE_HOST}"; return; }

GATEWAY_TS_IP=$(state_get "GATEWAY_TS_IP")
[[ -n "$GATEWAY_TS_IP" ]] || die "GATEWAY_TS_IP not in state — run phase 2 first"

wait_for_ssh "$NODE_HOST"

log "Bootstrapping node at ${NODE_HOST}..."

ssh_cmd "$NODE_HOST" bash << REMOTE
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
mkdir -p /root/.openclaw/identity
cat > /root/.openclaw/openclaw.json << JSON
{
  "gateway": {
    "mode": "local"
  }
}
JSON

cat > /root/.openclaw/node.json << JSON
{
  "version": 1,
  "displayName": "${DISPLAY_NAME}",
  "gateway": {
    "host": "${GATEWAY_TS_IP}",
    "port": ${GATEWAY_PORT},
    "tls": false
  }
}
JSON

echo "==> Generate node identity"
# Run openclaw briefly to trigger identity generation (device.json), then kill it
OPENCLAW_ALLOW_INSECURE_PRIVATE_WS=1 OPENCLAW_GATEWAY_TOKEN=${TOKEN} \
  timeout 8 openclaw node run \
  --host ${GATEWAY_TS_IP} --port ${GATEWAY_PORT} \
  --display-name "${DISPLAY_NAME}" 2>/dev/null || true

[[ -f /root/.openclaw/identity/device.json ]] \
  || { echo "ERROR: device.json not generated — identity init failed" >&2; exit 1; }
echo "Identity generated ok"

echo "==> token env file"
mkdir -p /etc/openclaw
printf 'OPENCLAW_GATEWAY_TOKEN=%s\n' "${TOKEN}" > /etc/openclaw/node.env
chmod 600 /etc/openclaw/node.env

echo "==> systemd service (disabled until paired)"
cat > /etc/systemd/system/openclaw-node.service << UNIT
[Unit]
Description=OpenClaw Node
After=network-online.target tailscaled.service
Wants=network-online.target

[Service]
Type=simple
User=root
EnvironmentFile=/etc/openclaw/node.env
Environment=OPENCLAW_ALLOW_INSECURE_PRIVATE_WS=1
ExecStart=/usr/local/bin/openclaw node run --host ${GATEWAY_TS_IP} --port ${GATEWAY_PORT} --display-name "${DISPLAY_NAME}"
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
systemctl enable openclaw-node
echo "Node service registered (not started — pairing required)"
REMOTE

# ── Tailscale auth ─────────────────────────────────────────────────────────────
log "Starting Tailscale on node..."
ssh_cmd "$NODE_HOST" tailscale up --ssh --accept-dns=false --advertise-tags=tag:server 2>&1 | grep -E 'https://|already authenticated' || true

echo ""
warn "═══════════════════════════════════════════════════════════════"
warn "  ACTION REQUIRED: Tailscale auth for NODE (${NODE_HOST})"
warn "  Open the URL printed above in your browser and approve it."
warn "═══════════════════════════════════════════════════════════════"
read -rp "  Press Enter once you have approved the node in Tailscale... "

NODE_TS_IP=$(ssh_cmd "$NODE_HOST" tailscale ip --4 2>/dev/null) || {
  die "Tailscale not authenticated on node. Fix auth then re-run: ./claw-forge ... --phase 3 --resume"
}

ok "Node Tailscale IP: ${NODE_TS_IP}"
state_set "NODE_TS_IP" "$NODE_TS_IP"
