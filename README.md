[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Proxmox VE](https://img.shields.io/badge/Proxmox-VE%208.x-E57000?logo=proxmox&logoColor=white)](https://www.proxmox.com)
[![OpenClaw](https://img.shields.io/badge/OpenClaw-2026.3.24-blueviolet)](https://openclaw.dev)
[![Tailscale](https://img.shields.io/badge/Tailscale-required-0B2C66?logo=tailscale&logoColor=white)](https://tailscale.com)
[![Ubuntu](https://img.shields.io/badge/Ubuntu-24.04%20LTS-E95420?logo=ubuntu&logoColor=white)](https://ubuntu.com)
[![Shell](https://img.shields.io/badge/shell-bash%205-4EAA25?logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/)

# claw-forge

Provision two Proxmox KVM VMs with OpenClaw (gateway + node), paired over Tailscale, hardened and ready — in one command.

## What it does

1. **Create VMs** — Ubuntu 24.04 cloud image, static IPs, QEMU agent, onboot=1
2. **Bootstrap Gateway** — UFW (tailscale-only inbound), Tailscale, Node.js 22, OpenClaw gateway service
3. **Bootstrap Node** — same stack, node role, identity generated
4. **Pair** — injects node public key directly into gateway `paired.json` (reliable workaround for [openclaw/openclaw#6836](https://github.com/openclaw/openclaw/issues/6836))
5. **Harden** — rotates auth token, restarts both services, verifies connection

> Both VMs communicate exclusively over Tailscale. No SSH or OpenClaw ports exposed to LAN.

## Requirements

- Proxmox VE 8.x host (root access)
- `qm` and `pvesm` available (standard Proxmox)
- Internet access from host and VMs
- Tailscale account (free tier works)
- Two available VM IDs and static LAN IPs
- SSH public key at `/root/.ssh/id_ed25519.pub`

## Usage

```bash
git clone https://github.com/YOUR_USERNAME/clawmox
cd clawmox
chmod +x claw-forge

./claw-forge \
  --gateway-ip 192.168.0.215/24 \
  --node-ip 192.168.0.220/24
```

> You will be prompted twice to approve Tailscale auth (once per VM) in your browser.

## Flags

| Flag | Default | Description |
|------|---------|-------------|
| `--gateway-ip` | required | Gateway VM static IP (CIDR) |
| `--node-ip` | required | Node VM static IP (CIDR) |
| `--gateway-id` | `215` | Proxmox VM ID |
| `--node-id` | `220` | Proxmox VM ID |
| `--gateway-cores` | `2` | vCPUs |
| `--gateway-ram` | `2048` | RAM in MB |
| `--gateway-disk` | `20` | Disk in GB |
| `--node-cores` | `4` | vCPUs |
| `--node-ram` | `4096` | RAM in MB |
| `--node-disk` | `40` | Disk in GB |
| `--gateway-port` | `18789` | OpenClaw WebSocket port |
| `--display-name` | `openclaw-agents` | Node display name |
| `--token` | auto-generated | Auth token (hex) |
| `--openclaw-version` | `2026.3.24` | Pinned OpenClaw version |
| `--resume` | — | Skip completed phases |
| `--reset` | — | Clear state and start over |
| `--phase <n>` | — | Run only phase N (1–5) |
| `--dry-run` | — | Print actions, no changes |

## Resuming after failure

```bash
# Resume from where it stopped:
./claw-forge --gateway-ip 192.168.0.215/24 --node-ip 192.168.0.220/24 --resume

# Re-run a specific phase:
./claw-forge --gateway-ip 192.168.0.215/24 --node-ip 192.168.0.220/24 --phase 4
```

## Notes

- OpenClaw version is pinned — script aborts if installed version doesn't match `--openclaw-version` (protects against breaking changes in `paired.json` format)
- Pairing method (direct `paired.json` injection) is a known workaround for [openclaw/openclaw#6836](https://github.com/openclaw/openclaw/issues/6836)
- Auth token is printed at the end — save it

## License

MIT
