# home-network

The home router (TP-Link ER605 v2, OpenWrt) and access point (TP-Link EAP225 v4, OpenWrt), moving from homelab's Ansible to image-built OpenWrt. Private: it holds the network layout and, later, encrypted secrets.

| Doc | What |
|---|---|
| [docs/plan.md](docs/plan.md) | Direction, open questions, steps |
| [docs/inventory.md](docs/inventory.md) | Every feature the devices provide today: the checklist for the rebuild |
| [docs/decisions.md](docs/decisions.md) | homelab's decision log, with what was rejected and why |
| [docs/architecture.md](docs/architecture.md) | homelab's architecture: network, ISPs, measurements, bus contract |
| [docs/runbooks/openwrt.md](docs/runbooks/openwrt.md) | Installing OpenWrt and recovering both devices over serial and TFTP |
| [docs/reference/homelab-sources.md](docs/reference/homelab-sources.md) | homelab's OpenWrt and warden templates, verbatim |

Secrets never go in plain text: 1Password now, SOPS-encrypted here once images are built.
