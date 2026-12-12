# Plan

Direction agreed on 2026-12-12 for replacing homelab's Ansible on the router and access point, reviewed against homelab, warden, the console and Tailscale's source. Nothing here is built yet. Items marked *(check)* come from memory of OpenWrt and must be confirmed against the 25.12.6 Image Builder (`make info`, `make manifest`) before relying on them.

## Direction

- **er605 and eap225 become image-built.** Config, packages, scripts and keys go into an OpenWrt image made with the Image Builder in a local container (not ASU/owut while images carry secrets). Every image must pass `check.sh` ([inventory §12](inventory.md#12-operations-ansible-provided)) before it counts.
- **Config files are written out literally**, not templated. Secrets are substituted at build time only into the files that hold them, naming the variables: `sops exec-env secrets.sops.yaml 'envsubst "$WIFI_KEY $MQTT_PASSWORD $AP_API_HASH …" < in > out'`. Scripts (`wanpref`, `wanpref-sync`, `mwan3.user`) and rpcd's literal `$p$root` never go through envsubst: a bare `envsubst` would blank every `$` in them.
- **Packages are removed rather than services disabled:** `-odhcpd-ipv6only -odhcp6c` on both (IPv4 only), `-dnsmasq -ppp -ppp-mod-pppoe` on eap225 *(check names)*. Image Builder images carry no LuCI *(check)*, so eap225 lists `rpcd uhttpd uhttpd-mod-ubus` explicitly ([inventory §1](inventory.md#packages)).
- **A last uci-defaults script, `/etc/uci-defaults/zz-home`,** undoes what package first-boot scripts add (base-files' `ula_prefix`, any edits by https-dns-proxy or adblock), sets the root password hash and appends the `warden` user (UID 200). `/etc/passwd`, `/etc/shadow` and `/etc/group` are never baked whole: packages add their own users at install. A uci-defaults script that exits non-zero runs again every boot.
- **File modes are set by the build**, since git keeps only the executable bit: `/etc/dropbear` 0700, host keys and `authorized_keys` 0600. The host keys are taken from the live devices so `known_hosts` stays valid.
- **State survives a flash through `sysupgrade -f`** *(check)*: the image's `/etc/config` applies, and a small archive restores only `/etc/vnstat/` and, later, `/etc/tailscale/tailscaled.state`. Fallback: stop vnstat and copy `/etc/vnstat` back after first boot.
- **Every build keeps its Image Builder `.manifest` and sha256** beside the image: package revisions move within a release, so builds are not reproducible otherwise.
- **warden is rewritten in Go, client-server**, to [warden-spec.md](warden-spec.md): agents dial out over MQTT to one server, wherever it ends up running ([inventory §15](inventory.md#15-what-the-server-must-provide)), with the broker embedded in the server (e.g. mochi-mqtt). er605: `CGO_ENABLED=0 GOARCH=mipsle GOMIPS=softfloat go build -trimpath -ldflags='-s -w'` (MT7621 has no FPU); expect a 6–12 MB binary and 10–20 MB of RAM, capped with `GOMEMLIMIT`; 64-bit atomics need `atomic.Int64` on 32-bit MIPS. devil: `amd64`. Root actions stay in `wanpref` behind the ubus ACL. Until then the parity image carries Python warden unchanged.
- **eap225 gets no agent**; er605's agent reads it over ubus HTTP.
- **Tailscale on er605 as a subnet router**, only after the checks in step 10. Not an exit node. Clients use `--accept-routes` only if they leave the house (one at home would send the LAN through the tunnel).
- **No ESP32, no power-button hardware.** devil returns to Linux. Someone at home presses the button when needed; free fixes cover the rest: BIOS restore-on-AC-loss and Wake-on-LAN (ErP off), NetworkManager `wake-on-lan magic`, the hardware watchdog (`RuntimeWatchdogSec=30s`; check `wdctl` and `/dev/watchdog0`, often disabled in the BIOS). Remote wake: SSH to `192.168.0.1` over the subnet route and `etherwake -i br-lan <mac>` (package `etherwake`; BusyBox has no applet), or warden's `wake`.
- **Small changes before an image** go through `try.sh`: `scp -O` into `/tmp` (dropbear has no SFTP), arm a detached 120 s restore of `/etc/config` with `start-stop-daemon -b` (dropbear kills background jobs, `nohup` included), apply with the full sequence from [inventory §12](inventory.md#12-operations-ansible-provided) (`reload_config` alone restarts neither mwan3 nor sqm), confirm by touching `/tmp/ok` from a new SSH session.
- **homelab stays until this is stable**, then is archived before it is deleted.

## Decisions this reverses

Record each as a new decision when it is taken:

- Decision 17 rejected Tailscale on the router (RAM, and mephisto already gave a path). Reversed if step 10 passes.
- Decision 22 rejected a local Image Builder (owut and ASU did the job). Reversed because images now carry the whole config.
- Decision 29 moved devil to Windows with PowerChute for UPS shutdown. devil returns to Linux, so UPS shutdown needs NUT again (decision 25).

## Risks

1. **Tailscale drops CGNAT traffic arriving on the WANs.** By default tailscaled's `ts-input` chain drops anything from `100.64.0.0/10` that doesn't arrive on `tailscale0`. All three ISPs are CGNAT (RailWire's gateway is `100.85.128.1`): DHCP renewals and replies from that range could be dropped, leases expire and a WAN go down. Fix: the node attribute `disable-linux-cgnat-drop-rule` (clients from capability version 136, 2026-04) or `--netfilter-mode=off` with forwarding and masquerade in fw4.
2. **Tailscale's own traffic ignores mwan3 failover.** Its WireGuard and DERP packets follow the main table's lowest-metric default route (BSNL) while netifd keeps the link up, so in "BSNL upstream dead, link up" the house fails over but remote access stays down. Candidate fix: `mwan3.user` changes the main-table metric of a WAN on disconnect and connect.
3. **Boot race between tailscaled and mwan3.** tailscaled detects mwan3 once at start (rules at 2001–2004 with a mark) and then places its rules at 1310–1370. Started too early it stays at 52xx, and mwan3's `fwmark 0x100/0x3f00 lookup 1` at 2001 swallows LAN-to-tailnet traffic. Fix: restart tailscale from `mwan3.user` on the first `connected` event if rule 1310 is missing. The mark bits don't overlap (mwan3 `0x3F00`, Tailscale `0xff0000`).
4. **mwan3 restarts briefly remove Tailscale's rules** (it deletes 1000–3999 when it stops); tailscaled restores them about 250 ms later. `check.sh` asserts rules 1310–1370 exist.
5. **Tailscale needs a firewall zone:** fw4 rejects forwarding by default. Zone `tailscale` on `tailscale0`: input only SSH and ICMP, forwarding `tailscale → lan`, masquerade as decided in risk 1.
6. **Tailscale identity on every flash.** `sysupgrade -n` wipes `tailscaled.state`, giving a new node, IP and route approval each time. It is a private key: carry it in the `-f` archive, or re-authenticate with a tagged pre-auth key per flash.
7. **Memory peak, not idle, decides Tailscale:** dnsmasq with ~245k domains, adblock's reload, warden and tailscaled together. Measure during `/etc/init.d/adblock reload`.
8. **No automatic rollback for a flash.** er605 has one firmware slot; the way back is failsafe (the reset button is untested on er605) or serial. An official image with today's config restored leaves DNS broken, since dnsmasq forwards only to the DoH proxies. The rollback image is an owut build of today's state (step 2).
9. **Clock at first boot.** er605 has no RTC; after `-n` the clock starts near the build time. DoH and the adblock feeds need valid TLS, and NTP resolves through DoH. Flash soon after building; `check.sh` confirms `ntpd` synced.
10. **Package first-boot scripts change baked files.** Compare `uci -c /rom/etc/config export <name>` with `uci export <name>` after first boot; a text diff is noisy once `uci commit` rewrites files.
11. **Losing the house's internet during a flash.** er605 is flashed at a quiet hour, with the spare ISP router ready, the last good image and backup on the laptop and the serial adapter at hand.

## Open questions

1. Where the warden server runs. Decided later; nothing else depends on it.
2. Go warden now, or LuCI first (`luci-app-mwan3`, `luci-app-vnstat2` on er605) over Tailscale plus a shell script for degraded-ISP detection, writing Go only for what is missed.
3. Tailscale: `--netfilter-mode=off` with fw4 rules, or the default with `disable-linux-cgnat-drop-rule`? Which tailscale version does 25.12 ship?
4. Do any WANs get 100.64/10 addresses or DHCP servers? (`ip -4 addr`, `ifstatus wan_<isp>`.)
5. Keep secrets out of images entirely? A public-config image (even from ASU/owut) plus a per-flash secrets archive through `sysupgrade -f` would make the images shareable and safe to lose.
6. Does er605's failsafe (reset button at boot) work? Test once with serial ready.
7. Who owns what homelab also deploys today (mephisto's bus, Funnel, console, Postgres, Miniflux, and the tailnet policy) once it is deleted.

## Steps

Each step ends with `check.sh` passing; anything that changes a device has a rollback written down before it starts.

1. Export secrets from homelab's SOPS file into 1Password, and dropbear's host keys from both devices ([inventory §14](inventory.md#14-secrets-to-export-before-deleting-homelab)).
2. Snapshot today's state: `sysupgrade -b` of both; `cat /etc/apk/world` and `apk list --installed` (the package lists); `tar` of `/etc/vnstat` with vnstat stopped. Run `owut download` on each without installing and keep the image: with the backup it restores today's state.
3. Repository guardrails ([inventory §16](inventory.md#16-repository-guardrails-homelab-had)), then `secrets.sops.yaml` and `.sops.yaml` (the same two age recipients) from the 1Password export; `bin/` and images in `.gitignore`, kept only on encrypted disk.
4. `check.sh`, passing against today's Ansible-managed devices: the acceptance test for every image.
5. Measure er605's memory at idle and during an adblock reload.
6. Image Builder in a container, 25.12.6, both profiles; confirm package names with `make info`.
7. Test `sysupgrade -f <archive> <image>` on eap225 with a dummy file.
8. eap225 image; flash; `uci export` diff; `check.sh`.
9. er605 image with Python warden unchanged, for parity; flash in a quiet window; `uci export` diff; `check.sh`; vnstat totals carried over.
10. Tailscale on er605:
    1. WAN addressing for 100.64/10 (question 4).
    2. Netfilter mode and the CGNAT drop rule (question 3).
    3. Tailnet policy: `autoApprovers` for `192.168.0.0/24`, `tag:router` for er605, key expiry off.
    4. fw4 `tailscale` zone.
    5. Start after mwan3; restart from `mwan3.user` if rule 1310 is missing.
    6. Test: reboot with every WAN unplugged then plug one in; BSNL upstream cut; `mwan3 restart`; DHCP renewal on every WAN; subnet route and SSH from outside.
    7. Memory again during an adblock reload.
11. Go warden to [warden-spec.md](warden-spec.md), then the server; swap it into the er605 image.
12. devil on Linux: BIOS, Wake-on-LAN, watchdog, UPS shutdown with NUT and a cut-power test; test waking after a normal shutdown, after pulling power and after an hour off.
13. Archive homelab once question 7 is settled; delete it later.
