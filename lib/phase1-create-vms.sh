#!/usr/bin/env bash
# Phase 1: Create gateway and node VMs from Ubuntu 24.04 cloud image

IMAGE_DIR="/var/lib/vz/template/qemu"
IMAGE_FILE="${IMAGE_DIR}/ubuntu-24.04-cloudimg-amd64.img"
IMAGE_URL="https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
IMAGE_SHA256_URL="https://cloud-images.ubuntu.com/noble/current/SHA256SUMS"
BRIDGE="vmbr0"
SSH_PUBKEY_FILE="/root/.ssh/id_ed25519.pub"
STORAGE="local-lvm"

[[ -f "$SSH_PUBKEY_FILE" ]] || die "SSH public key not found at ${SSH_PUBKEY_FILE}"

mkdir -p "$IMAGE_DIR"

# ── Download image ─────────────────────────────────────────────────────────────
if [[ ! -f "$IMAGE_FILE" ]]; then
  log "Downloading Ubuntu 24.04 cloud image..."
  [[ $DRY_RUN -eq 1 ]] && { log "[dry-run] wget $IMAGE_URL"; } || {
    wget -q --show-progress -O "$IMAGE_FILE" "$IMAGE_URL"
    # Verify checksum
    EXPECTED=$(wget -qO- "$IMAGE_SHA256_URL" | grep "noble-server-cloudimg-amd64.img" | awk '{print $1}')
    ACTUAL=$(sha256sum "$IMAGE_FILE" | awk '{print $1}')
    [[ "$EXPECTED" == "$ACTUAL" ]] || die "Checksum mismatch on cloud image"
    ok "Image downloaded and verified"
  }
else
  ok "Cloud image already cached: ${IMAGE_FILE}"
fi

# ── Helper: create one VM ──────────────────────────────────────────────────────
create_vm() {
  local vmid=$1 name=$2 cores=$3 ram=$4 disk=$5 ip=$6

  if qm status "$vmid" &>/dev/null; then
    warn "VM ${vmid} already exists — skipping creation"
    return
  fi

  log "Creating VM ${vmid} (${name})..."
  [[ $DRY_RUN -eq 1 ]] && { log "[dry-run] qm create $vmid ..."; return; }

  qm create "$vmid" \
    --name "$name" \
    --cores "$cores" \
    --memory "$ram" \
    --cpu x86-64-v2-AES \
    --machine q35 \
    --net0 virtio,bridge="${BRIDGE}" \
    --scsihw virtio-scsi-single \
    --ostype l26 \
    --agent 1 \
    --onboot 1 \
    --serial0 socket \
    --vga serial0

  qm importdisk "$vmid" "$IMAGE_FILE" "$STORAGE" -format qcow2

  local disk_ref
  disk_ref=$(qm config "$vmid" | awk -F': ' '/^unused[0-9]+:/{print $2; exit}')
  [[ -n "$disk_ref" ]] || die "Could not find imported disk for VM ${vmid}"

  local host_ip="${ip%%/*}"
  local gw="${host_ip%.*}.1"
  qm set "$vmid" \
    --scsi0 "${disk_ref},discard=on" \
    --ide2 "${STORAGE}:cloudinit" \
    --boot order=scsi0 \
    --ciuser root \
    --sshkeys "$SSH_PUBKEY_FILE" \
    --ipconfig0 "ip=${ip},gw=${gw}" \
    --ciupgrade 0

  qm resize "$vmid" scsi0 "${disk}G"
  ok "VM ${vmid} created"
}

create_vm "$GATEWAY_ID" "openclaw-gateway" "$GATEWAY_CORES" "$GATEWAY_RAM" "$GATEWAY_DISK" "$GATEWAY_IP"
create_vm "$NODE_ID"    "openclaw-agents"  "$NODE_CORES"    "$NODE_RAM"    "$NODE_DISK"    "$NODE_IP"

# ── Start VMs ─────────────────────────────────────────────────────────────────
for vmid in "$GATEWAY_ID" "$NODE_ID"; do
  STATUS=$(qm status "$vmid" 2>/dev/null | awk '{print $2}')
  if [[ "$STATUS" != "running" ]]; then
    log "Starting VM ${vmid}..."
    [[ $DRY_RUN -eq 0 ]] && qm start "$vmid"
  else
    ok "VM ${vmid} already running"
  fi
done

# ── Wait for QEMU guest agent ──────────────────────────────────────────────────
[[ $DRY_RUN -eq 0 ]] && {
  wait_for_agent "$GATEWAY_ID"
  wait_for_agent "$NODE_ID"
}

ok "Both VMs up and agent-ready"
