# home-network

The home router (TP-Link ER605 v2, OpenWrt) and access point (TP-Link EAP225 v4, OpenWrt), moving from homelab's Ansible to image-built OpenWrt. Public, like homelab: secrets are only ever committed SOPS-encrypted, and built images (which contain them) are never committed or published.

| Doc | What |
|---|---|
| [AGENTS.md](AGENTS.md) | How agents work here: one plan step per PR, plan before code, the least code |
| [docs/plan.md](docs/plan.md) | Direction, open questions, steps; the tracker |
| [docs/inventory.md](docs/inventory.md) | Every feature the devices provide today: the checklist for the rebuild |
| [docs/warden-spec.md](docs/warden-spec.md) | Every warden behaviour and console dependency the Go rewrite must keep |
| [docs/decisions.md](docs/decisions.md) | homelab's decision log, with what was rejected and why |
| [docs/architecture.md](docs/architecture.md) | homelab's architecture: network, ISPs, measurements, bus contract |
| [docs/runbooks/openwrt.md](docs/runbooks/openwrt.md) | Installing OpenWrt and recovering both devices over serial and TFTP |
| [docs/reference/homelab-sources.md](docs/reference/homelab-sources.md) | homelab's OpenWrt and warden templates, verbatim |

Secrets never go in plain text: what the images need is SOPS-encrypted in `secrets.sops.yaml`, the rest (root passwords, SSH keys) is in 1Password.
