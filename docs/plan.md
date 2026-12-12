# Plan

Direction agreed on 2026-12-12, replacing homelab's Ansible for the router and access point. Nothing here is built yet.

## Direction

- **er605 and eap225 become image-built.** Each device's config, packages, scripts and keys go into an OpenWrt image made with the Image Builder in a local container (not ASU/owut: the images carry secrets). Flash with `sysupgrade -n`. Small changes can be tested with `scp` and `reload_config`, then folded into the next image.
- **Write the final config files literally.** The Jinja loops only expanded three WANs and one preference; secrets are substituted at build time from SOPS (`sops exec-env … envsubst`).
- **Remove packages instead of disabling services**: odhcpd on both, dnsmasq on eap225.
- **warden is rewritten in Go**, client-server: agents dial out to one server over MQTT (broker embedded in the server, e.g. mochi-mqtt), keeping the bus contract `home/<id>/{meta,status,state,event,cmd}`. er605: `GOARCH=mipsle GOMIPS=softfloat`; devil: `amd64`. Root actions stay in `wanpref` behind the ubus ACL.
- **eap225 gets no agent**; er605's agent reads it over ubus HTTP.
- **Tailscale on er605 as a subnet router** replaces mephisto's role as the way in from outside CGNAT, if RAM allows (check `free -m`; ~30–45 MB, cap with `GOMEMLIMIT`). Not an exit node.
- **No ESP32, no power-button hardware.** devil returns to Linux. Someone at home presses the button when needed; free fixes cover the rest: BIOS restore-on-AC-loss and Wake-on-LAN (ErP off), NetworkManager `wake-on-lan magic`, systemd hardware watchdog (`RuntimeWatchdogSec=30s`). Wake from anywhere with `etherwake` over Tailscale SSH.
- **homelab is archived rather than deleted** until this repo covers everything in the [inventory](inventory.md).

## Open questions

1. Where the warden server runs: er605 (with Tailscale) or a relay elsewhere.
2. warden in Go now, or start with LuCI (`luci-app-mwan3`, `luci-app-vnstat2`) over Tailscale plus a shell script for degraded-ISP detection, and write Go only for what is missed.
3. How to keep the vnstat database across `sysupgrade -n`.
4. What replaces `verify.yml` (`check.sh` over SSH).
5. Where the console and the bus live if mephisto goes: today the broker (with its ACL), Funnel and the console are all on mephisto.
6. Whether mephisto stays for Miniflux and Postgres (affects the rebind exception and its secrets).

## Steps

1. Export secrets from homelab's SOPS file into 1Password ([inventory §14](inventory.md#14-secrets-to-export-from-homelabs-sops-file-before-deleting-it)).
2. `sysupgrade -b` backups of er605 and eap225; `pg_dump` of Miniflux if mephisto is touched.
3. ~~Read warden and console; complete inventory §10.~~ Done: the Go warden must match §10, including the console's needs.
4. Measure er605's free RAM.
5. Image Builder in a container; eap225 image first (smaller, the router keeps the house online).
6. er605 image with Python warden as is, for parity.
7. `check.sh`.
8. Tailscale on er605.
9. Go warden.
10. devil on Linux: BIOS, Wake-on-LAN, watchdog; test the three wake cases (normal shutdown, after pulling power, after an hour off).
11. Archive homelab.
