#!/usr/bin/env bash
# Shared helpers for claw-forge

# Anchored to script directory by claw-forge before sourcing this file
STATE_FILE="${STATE_FILE:-.claw-forge-state}"

# ── Colours ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

log()   { echo -e "${CYAN}[claw-forge]${RESET} $*"; }
ok()    { echo -e "${GREEN}[✓]${RESET} $*"; }
warn()  { echo -e "${YELLOW}[!]${RESET} $*"; }
die()   { echo -e "${RED}[✗] ERROR:${RESET} $*" >&2; exit 1; }
phase() { echo -e "\n${BOLD}━━━ Phase $1: $2 ━━━${RESET}\n"; }

# ── State file ─────────────────────────────────────────────────────────────────
state_set() { local key=$1 val=$2
  # Delete existing line, then append — avoids sed metacharacter issues
  local tmp
  tmp=$(grep -v "^${key}=" "$STATE_FILE" 2>/dev/null || true)
  printf '%s\n' "$tmp" > "$STATE_FILE" 2>/dev/null || true
  printf '%s=%s\n' "$key" "$val" >> "$STATE_FILE"
}

state_get() { local key=$1
  grep "^${key}=" "$STATE_FILE" 2>/dev/null | cut -d= -f2-
}

phase_done() { state_set "PHASE_${1}_DONE" 1; }
phase_is_done() { [[ "$(state_get "PHASE_${1}_DONE")" == "1" ]]; }

# ── Retry loop ─────────────────────────────────────────────────────────────────
# retry <timeout_seconds> <interval_seconds> <description> <command...>
retry() {
  local timeout=$1 interval=$2 desc=$3; shift 3
  local elapsed=0
  log "Waiting for: ${desc} (timeout ${timeout}s)"
  while ! "$@" &>/dev/null; do
    sleep "$interval"
    elapsed=$(( elapsed + interval ))
    [[ $elapsed -ge $timeout ]] && die "Timed out waiting for: ${desc}"
    echo -n "."
  done
  echo ""
  ok "${desc}"
}

# ── SSH helpers ────────────────────────────────────────────────────────────────
ssh_cmd() {
  local host=$1; shift
  ssh -o StrictHostKeyChecking=accept-new \
      -o ConnectTimeout=5 \
      -o BatchMode=yes \
      root@"$host" "$@"
}

ssh_ready() { ssh_cmd "$1" true; }

wait_for_ssh() {
  local host=$1
  retry 120 5 "SSH on ${host}" ssh_ready "$host"
}

# ── QEMU guest agent ───────────────────────────────────────────────────────────
wait_for_agent() {
  local vmid=$1
  retry 60 5 "QEMU agent on VM ${vmid}" qm agent "$vmid" ping
}
