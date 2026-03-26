#!/usr/bin/env bash
# Phase 4: Inject node into gateway paired.json and verify connection

[[ $DRY_RUN -eq 1 ]] && { log "[dry-run] would pair node to gateway"; return; }

GATEWAY_TS_IP=$(state_get "GATEWAY_TS_IP")
[[ -n "$GATEWAY_TS_IP" ]] || die "GATEWAY_TS_IP not in state — run phase 2 first"

log "Reading node identity from ${NODE_HOST}..."

DEVICE_JSON=$(ssh_cmd "$NODE_HOST" cat /root/.openclaw/identity/device.json)
DEVICE_ID=$(echo "$DEVICE_JSON" | python3 -c "import json,sys; print(json.load(sys.stdin)['deviceId'])")
PUB_KEY_PEM=$(echo "$DEVICE_JSON" | python3 -c "import json,sys; print(json.load(sys.stdin)['publicKeyPem'])")

[[ -n "$DEVICE_ID" ]]   || die "Could not extract deviceId from node identity"
[[ -n "$PUB_KEY_PEM" ]] || die "Could not extract publicKeyPem from node identity"

# Convert Ed25519 PEM → base64url (strip 12-byte ASN.1 DER header, take last 32 bytes)
PUB_KEY_B64=$(python3 -c "
import base64, sys
pem = '''${PUB_KEY_PEM}'''
lines = pem.strip().split('\n')
der = base64.b64decode(''.join(lines[1:-1]))
raw = der[-32:]
print(base64.urlsafe_b64encode(raw).decode().rstrip('='))
")

[[ -n "$PUB_KEY_B64" ]] || die "Failed to convert public key to base64url"

ok "Device ID:  ${DEVICE_ID}"
ok "Public key: ${PUB_KEY_B64}"
state_set "DEVICE_ID" "$DEVICE_ID"

log "Injecting node into gateway paired.json at ${GATEWAY_HOST}..."

NOW_MS=$(date +%s%3N)

ssh_cmd "$GATEWAY_HOST" python3 << PYEOF
import json, sys

path = '/root/.openclaw/devices/paired.json'
with open(path) as f:
    paired = json.load(f)

paired['${DEVICE_ID}'] = {
    'deviceId':       '${DEVICE_ID}',
    'publicKey':      '${PUB_KEY_B64}',
    'platform':       'linux',
    'clientId':       'node-host',
    'clientMode':     'node',
    'role':           'node',
    'roles':          ['node'],
    'scopes':         ['node.read', 'node.write', 'node.execute'],
    'approvedScopes': ['node.read', 'node.write', 'node.execute'],
    'tokens':         {},
    'displayName':    '${DISPLAY_NAME}',
    'createdAtMs':    ${NOW_MS},
    'approvedAtMs':   ${NOW_MS},
}

with open(path, 'w') as f:
    json.dump(paired, f, indent=2)

print('paired.json updated ok')
PYEOF

log "Restarting gateway service..."
ssh_cmd "$GATEWAY_HOST" systemctl restart openclaw-gateway
sleep 4

log "Starting node service..."
ssh_cmd "$NODE_HOST" systemctl start openclaw-node
sleep 6

log "Verifying node connection (up to 30s)..."
CONNECTED=0
for i in $(seq 1 6); do
  STATUS=$(ssh_cmd "$GATEWAY_HOST" \
    "OPENCLAW_ALLOW_INSECURE_PRIVATE_WS=1 openclaw nodes status \
     --url ws://127.0.0.1:${GATEWAY_PORT} \
     --token ${TOKEN} 2>/dev/null || true")
  if echo "$STATUS" | grep -q "connected"; then
    CONNECTED=1
    break
  fi
  log "Attempt ${i}/6 — waiting 5s..."
  sleep 5
done

if [[ $CONNECTED -eq 0 ]]; then
  warn "Node not confirmed connected. Dumping paired.json for inspection:"
  ssh_cmd "$GATEWAY_HOST" cat /root/.openclaw/devices/paired.json
  die "Pairing verification failed. Fix and re-run: ./claw-forge ... --phase 4"
fi

ok "Node paired and connected to gateway"
