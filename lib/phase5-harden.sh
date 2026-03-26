#!/usr/bin/env bash
# Phase 5: Rotate auth token to final hardened value, verify, print summary

GATEWAY_TS_IP=$(state_get "GATEWAY_TS_IP")
NODE_TS_IP=$(state_get "NODE_TS_IP")
[[ -n "$GATEWAY_TS_IP" ]] || die "GATEWAY_TS_IP not in state — run phase 2 first"
[[ -n "$NODE_TS_IP" ]]    || die "NODE_TS_IP not in state — run phase 3 first"

# TOKEN was generated at startup and stored in state; re-read in case of --resume
FINAL_TOKEN="${TOKEN}"
[[ -n "$FINAL_TOKEN" ]] || FINAL_TOKEN=$(state_get "TOKEN")
[[ -n "$FINAL_TOKEN" ]] || die "TOKEN not set — re-run without --phase to regenerate"

[[ $DRY_RUN -eq 1 ]] && { log "[dry-run] would harden token on both VMs"; return; }

log "Updating gateway token..."
ssh_cmd "$GATEWAY_HOST" python3 << PYEOF
import json

path = '/root/.openclaw/openclaw.json'
with open(path) as f:
    cfg = json.load(f)

cfg['gateway']['auth']['token'] = '${FINAL_TOKEN}'
cfg.setdefault('gateway', {}).setdefault('remote', {})['token'] = '${FINAL_TOKEN}'

with open(path, 'w') as f:
    json.dump(cfg, f, indent=2)

print('Gateway openclaw.json updated')
PYEOF

ssh_cmd "$GATEWAY_HOST" bash << REMOTE
set -euo pipefail
printf 'OPENCLAW_GATEWAY_TOKEN=%s\n' '${FINAL_TOKEN}' > /etc/openclaw/gateway.env
chmod 600 /etc/openclaw/gateway.env
echo "Gateway env file updated"
REMOTE

log "Updating node service token..."
ssh_cmd "$NODE_HOST" bash << REMOTE
set -euo pipefail
printf 'OPENCLAW_GATEWAY_TOKEN=%s\n' '${FINAL_TOKEN}' > /etc/openclaw/node.env
chmod 600 /etc/openclaw/node.env
echo "Node service token updated"
REMOTE

log "Restarting services..."
ssh_cmd "$GATEWAY_HOST" systemctl restart openclaw-gateway
sleep 4
ssh_cmd "$NODE_HOST" systemctl restart openclaw-node
sleep 8

log "Final verification (up to 30s)..."
CONNECTED=0
for i in $(seq 1 6); do
  STATUS=$(ssh_cmd "$GATEWAY_HOST" \
    "OPENCLAW_ALLOW_INSECURE_PRIVATE_WS=1 openclaw nodes status \
     --url ws://127.0.0.1:${GATEWAY_PORT} \
     --token ${FINAL_TOKEN} 2>/dev/null || true")
  if echo "$STATUS" | grep -q "connected"; then
    CONNECTED=1
    break
  fi
  log "Attempt ${i}/6 — waiting 5s..."
  sleep 5
done

[[ $CONNECTED -eq 1 ]] || die "Final verification failed — re-run: ./claw-forge ... --phase 5"

state_set "TOKEN" "$FINAL_TOKEN"

# ── Summary ───────────────────────────────────────────────────────────────────
GW_IP="${GATEWAY_IP%%/*}"
ND_IP="${NODE_IP%%/*}"

echo ""
echo -e "\033[1;32m╔══════════════════════════════════════════════════════════╗\033[0m"
echo -e "\033[1;32m║                claw-forge complete ✓                    ║\033[0m"
echo -e "\033[1;32m╠══════════════════════════════════════════════════════════╣\033[0m"
printf "\033[1;32m║\033[0m  %-22s %-32s \033[1;32m║\033[0m\n" "Gateway VM ID:"    "$GATEWAY_ID"
printf "\033[1;32m║\033[0m  %-22s %-32s \033[1;32m║\033[0m\n" "Gateway LAN IP:"   "$GW_IP"
printf "\033[1;32m║\033[0m  %-22s %-32s \033[1;32m║\033[0m\n" "Gateway TS IP:"    "$GATEWAY_TS_IP"
printf "\033[1;32m║\033[0m  %-22s %-32s \033[1;32m║\033[0m\n" "Node VM ID:"       "$NODE_ID"
printf "\033[1;32m║\033[0m  %-22s %-32s \033[1;32m║\033[0m\n" "Node LAN IP:"      "$ND_IP"
printf "\033[1;32m║\033[0m  %-22s %-32s \033[1;32m║\033[0m\n" "Node TS IP:"       "$NODE_TS_IP"
printf "\033[1;32m║\033[0m  %-22s %-32s \033[1;32m║\033[0m\n" "Gateway port:"     "$GATEWAY_PORT"
printf "\033[1;32m║\033[0m  %-22s %-32s \033[1;32m║\033[0m\n" "OpenClaw version:" "$OPENCLAW_VERSION"
echo -e "\033[1;32m╠══════════════════════════════════════════════════════════╣\033[0m"
echo -e "\033[1;32m║\033[0m  \033[1mAuth token\033[0m (SAVE THIS):                              \033[1;32m║\033[0m"
printf "\033[1;32m║\033[0m  %-56s \033[1;32m║\033[0m\n" "$FINAL_TOKEN"
echo -e "\033[1;32m╚══════════════════════════════════════════════════════════╝\033[0m"
echo ""
