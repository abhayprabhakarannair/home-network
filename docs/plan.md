# Plan

Direction agreed on 2026-12-12 for replacing homelab's Ansible on the router and access point, reviewed against homelab, warden, the console and Tailscale's source, then checked against OpenWrt's own source ([Evidence](#evidence)). Nothing here is built yet. What still needs the real devices is listed under [Still unverified](#still-unverified).

## Direction

- **er605 and eap225 become image-built.** Config, packages, scripts and keys go into an OpenWrt image made with the Image Builder in a local container (not ASU/owut while images carry secrets). Every image must pass `check.sh` ([inventory §12](inventory.md#12-operations-ansible-provided)) before it counts.
- **Config files are written out literally**, not templated. Secrets are substituted at build time only into the files that hold them, naming the variables: `sops exec-env secrets.sops.yaml 'envsubst "\$WIFI_KEY \$MQTT_PASSWORD \$AP_API_HASH …" < in > out'` (the `\$` matters: unescaped, the inner shell expands the names to their values, envsubst matches nothing and every placeholder ships as-is). `build.sh` checks this with dummy values: listed placeholders replaced, an unlisted `$name` left intact, and no listed placeholder left in any rendered file. Scripts (`wanpref`, `wanpref-sync`, `mwan3.user`) and rpcd's literal `$p$root` never go through envsubst: a bare `envsubst` would blank every `$` in them.
- **Packages are removed rather than services disabled:** `-odhcpd-ipv6only -odhcp6c -ppp -ppp-mod-pppoe` on both (IPv4 only, no PPPoE), `-dnsmasq` on eap225. Image Builder images carry no LuCI, so eap225 lists `rpcd uhttpd uhttpd-mod-ubus` explicitly ([inventory §1](inventory.md#packages)). The Image Builder enables every installed init script except those in `DISABLED_SERVICES`, which covers anything that can't be removed.
- **A last uci-defaults script, `/etc/uci-defaults/zz-home`,** appends the `warden` user (UID 200; no package uses 200) and anything else that must run on the device. uci-defaults run in name order at boot and one that exits non-zero runs again every boot. Package first-boot scripts on these devices only migrate old option names, which the files here don't use; base-files adds `network.globals.dhcp_default_duid` (bake it to keep the diff clean), and adds a ULA prefix only when `ula_prefix` is `auto`, which the baked `network` doesn't set. `/etc/passwd`, `/etc/shadow` and `/etc/group` are never baked whole: `FILES` is copied before package scripts run, and those add their users (dnsmasq 453, ntp 123) into the image.
- **File modes are set by the build**, since git keeps only the executable bit: `/etc/dropbear` 0700, host keys and `authorized_keys` 0600. The host keys are taken from the live devices so `known_hosts` stays valid. SSH is key-only (dropbear `PasswordAuth off`, `RootPasswordAuth off`): `check.sh`, `try.sh` and flashing run unattended, and every LAN device (TVs, the Jio box, guests' phones) can reach port 22. Root keeps a password in 1Password for the serial console; failsafe needs none.
- **Secrets and state travel in a `sysupgrade -f` archive, not in the image** (recommended; open question 5). `-f` replaces the keep-list backup with the archive you give; early in first boot it is unpacked over the new image, so only the files in it replace the image's, and for `passwd`, `group` and `shadow` the archive's lines win while the image's other users are kept. The archive holds the secret-bearing files (`/etc/config/wireless`, `/etc/config/rpcd`, `/etc/warden/password`, `/etc/warden/wifi-password`, `/etc/shadow`, `/etc/dropbear/*`), state (`/etc/vnstat/`, later `/etc/tailscale/tailscaled.state`) and a timestamp file (risk 9). Because an archived file replaces the image's copy whole, config files are never copied from the live device: `build.sh` renders them complete from the same repository revision as the image, plus secrets from SOPS. Only state and host keys come from the device. The images then hold no secrets: they can live in CI, be shared, or come from ASU/owut.
- **Every build keeps its Image Builder `.manifest` and sha256** beside the image: package revisions move within a release, so builds are not reproducible otherwise.
- **warden is rewritten in Go, client-server**, to [warden-spec.md](warden-spec.md): agents dial out over MQTT to one server, wherever it ends up running ([inventory §15](inventory.md#15-what-the-server-must-provide)), with the broker embedded in the server (e.g. mochi-mqtt). er605: `CGO_ENABLED=0 GOARCH=mipsle GOMIPS=softfloat go build -trimpath -ldflags='-s -w'` (MT7621 has no FPU). Measured with an agent skeleton (paho MQTT over TLS, ICMP, HTTP, JSON): 6.9 MB, 1.7 MB once compressed in squashfs. RAM is expected at 10–20 MB, capped with `GOMEMLIMIT`; 64-bit atomics need `atomic.Int64` on 32-bit MIPS. devil: `amd64`. Root actions stay in `wanpref` behind the ubus ACL. Until then the parity image carries Python warden unchanged.
- **eap225 gets no agent**; er605's agent reads it over ubus HTTP.
- **Tailscale on er605 as a subnet router**, only after the checks in step 10. Not an exit node. Clients use `--accept-routes` only if they leave the house (one at home would send the LAN through the tunnel).
- **No ESP32, no power-button hardware.** devil returns to Linux. Someone at home presses the button when needed; free fixes cover the rest: BIOS restore-on-AC-loss and Wake-on-LAN (ErP off), NetworkManager `wake-on-lan magic`, the hardware watchdog (`RuntimeWatchdogSec=30s`; check `wdctl` and `/dev/watchdog0`, often disabled in the BIOS). Remote wake: SSH to `192.168.0.1` over the subnet route and `etherwake -i br-lan <mac>` (package `etherwake`; OpenWrt's BusyBox leaves out `ether-wake`), or warden's `wake`.
- **Small changes before an image** go through `try.sh`: `scp -O` into `/tmp` (dropbear has no SFTP), arm a detached 120 s restore of `/etc/config` with `start-stop-daemon -b` or `setsid` (both in OpenWrt's BusyBox; `nohup` isn't, and dropbear kills background jobs on logout), apply with the full sequence from [inventory §12](inventory.md#12-operations-ansible-provided) (`reload_config` alone restarts neither mwan3 nor sqm), confirm by touching `/tmp/ok` from a new SSH session.
- **homelab stays until this is stable**, then is archived before it is deleted.

## Decisions this reverses

Record each as a new decision when it is taken:

- Decision 17 rejected Tailscale on the router (RAM, and mephisto already gave a path). Reversed if step 10 passes.
- Decision 22 rejected a local Image Builder (owut and ASU did the job). Reversed because images now carry the whole config; if secrets ride in the `-f` archive, ASU can build the images and only the build trigger changes.
- Decision 29 moved devil to Windows with PowerChute for UPS shutdown. devil returns to Linux, so UPS shutdown needs NUT again (decision 25).

## Risks

1. **Tailscale drops CGNAT traffic arriving on the WANs, but none is needed.** By default tailscaled's `ts-input` chain drops anything addressed to the router from `100.64.0.0/10` that doesn't arrive on `tailscale0`, with no exemption for established connections. Measured 2026-12-13: every WAN sits behind its ISP's ONT or router on a private /24 (BSNL `192.168.20.4` from `192.168.20.1`, RailWire `192.168.51.2` from `192.168.51.1`, Jio `192.168.31.12` from `192.168.31.1`), so DHCP and the router's own traffic are unaffected. What is lost: replies to the router itself from CGNAT hops past an ONT, i.e. inventory §6's `ping -I lan2 100.85.128.1` and those hops in a traceroute from er605. Forwarded LAN traffic is not matched (`ts-forward` drops only CGNAT sources leaving on `tailscale0`). Keep the default; set the node attribute `disable-linux-cgnat-drop-rule` (supported by 1.106.4) only if that diagnostic is wanted, or run it from a LAN host.
2. **Tailscale's own traffic ignores mwan3 failover.** Its WireGuard and DERP packets follow the main table's lowest-metric default route (BSNL) while netifd keeps the link up, so in "BSNL upstream dead, link up" the house fails over but remote access stays down. Candidate fix: `mwan3.user` changes the main-table metric of a WAN on disconnect and connect.
3. **Boot race between tailscaled and mwan3.** tailscaled detects mwan3 once at start (`/etc/config/mwan3` and a rule at 2001–2004 with a mark) and then places its rules at 1310–1370. mwan3 adds those rules only when a WAN comes up (its hotplug script), while tailscale starts at boot (`START=80`), so the race is real. Started too early it stays at 52xx, and mwan3's `fwmark 0x100/0x3f00 lookup 1` at 2001 swallows LAN-to-tailnet traffic. Fix: restart tailscale from `mwan3.user` on the first `connected` event if rule 1310 is missing. The mark bits don't overlap (mwan3 `0x3F00`, Tailscale `0xff0000`).
4. **mwan3 restarts briefly remove Tailscale's rules** (it deletes 1000–3999 when it stops); tailscaled restores them about 250 ms later. `check.sh` asserts rules 1310–1370 exist.
5. **Tailscale needs a firewall zone:** fw4 rejects forwarding by default. Zone `tailscale` on `tailscale0`: input only SSH and ICMP, forwarding `tailscale → lan`, masquerade by tailscaled (default netfilter mode, risk 1).
6. **Tailscale identity on every flash.** `sysupgrade -n` wipes `tailscaled.state`, giving a new node, IP and route approval each time. It is a private key: carry it in the `-f` archive, or re-authenticate with a tagged pre-auth key per flash.
7. **Memory peak, not idle, decides Tailscale:** dnsmasq with ~245k domains, adblock's reload, warden and tailscaled together. Idle, measured 2026-12-13 with Python warden and the blocklist loaded: 243 MiB total, 64 MiB used, 124 MiB available. The peak during `/etc/init.d/adblock reload` is still to measure.
8. **No automatic rollback for a flash.** er605 has one firmware slot; the way back is failsafe (both devices' device trees define a reset button and a failsafe LED, but it is untested on these units) or serial. An official image with today's config restored leaves DNS broken, since dnsmasq forwards only to the DoH proxies. The rollback image is an owut build of today's state (step 4).
9. **Clock at first boot.** er605 has no RTC. At boot `sysfixtime` sets the clock to the newest file in `/etc`, and the Image Builder stamps every file with the release's date (`SOURCE_DATE_EPOCH`), so a fresh image boots in the past. DoH and the adblock feeds need valid TLS, and NTP resolves through DoH. `sysfixtime` uses the newest file's modification time, not when the archive was made, so the archive carries `/etc/home-network.stamp`, touched when the archive is created right before flashing; unpacking keeps its time. `check.sh` confirms, after a cold boot, that `ntpd` synced and DoH resolves.
10. **Package first-boot scripts change baked files.** Compare `uci -c /rom/etc/config export <name>` with `uci export <name>` after first boot; a text diff is noisy once `uci commit` rewrites files.
11. **Losing the house's internet during a flash.** er605 is flashed at a quiet hour, with the spare ISP router ready, the last good image and backup on the laptop and the serial adapter at hand.

## Open questions

1. Where the warden server runs. Decided later; nothing else depends on it.
2. Go warden now, or LuCI first (`luci-app-mwan3`, `luci-app-vnstat2` on er605) over Tailscale plus a shell script for degraded-ISP detection, writing Go only for what is missed.
3. ~~Tailscale netfilter mode~~: the default (risk 1). 25.12 ships 1.106.4.
4. ~~Do any WANs get 100.64/10 addresses or DHCP servers?~~ No (risk 1, measured 2026-12-13).
5. Keep secrets out of images entirely? Verified feasible (`sysupgrade -f`, see Direction); recommended. Deciding it also decides whether a local Image Builder is needed at all.
6. Does er605's failsafe (reset button at boot) work? Test once with serial ready.
7. Who owns what homelab also deploys today (mephisto's bus, Funnel, console, Postgres, Miniflux, and the tailnet policy) once it is deleted.

## Steps

From step 3 on, a step that touches er605 or eap225 ends with `check.sh` passing against the baseline; steps 1, 2 and 12 end with the check they name; anything that changes a device has a rollback written down before it starts. The PR that finishes a step ticks it. A step waits for the ones before it, except those marked *any time*.

1. [ ] Export secrets from homelab's SOPS file into 1Password, and dropbear's host keys from both devices ([inventory §14](inventory.md#14-secrets-to-export-before-deleting-homelab)). Check: every key in the SOPS file has a 1Password item, and the exported host keys' fingerprints match `ssh-keyscan` of both devices.
    - **Done by the user, by hand**: Claude never sees a value. No script: it is one-off, and `op` isn't installed here.
    - **The SOPS file** (`group_vars/all/secrets.sops.yml` at homelab 5776322; key names are plaintext in it): `become.mephisto`, `cloudflare_api_token`, `wifi.{ssid,password}`, `mqtt.{console,probe,er605}`, `dhcp_hosts.{eap225,oneplus,daredevil,old-devil,jio-stb,satan}.{mac,ip}`, `ap_api.{password,hash}`, `tailscale_oauth.{client_id,client_secret}`, `postgres.superuser`, `postgres.apps.miniflux`, `miniflux.admin`, `wol.devil.{mac,ip}`: 28 values. One 1Password item per top-level key, each field named by the rest of its path (e.g. item `dhcp_hosts`, field `jio-stb.mac`), so step 2 can map them back one to one. The two age identities (the `~/.ssh/homelab` key and the offline age key) are already in 1Password ([architecture](architecture.md)); the user confirms both open the file: `SOPS_AGE_KEY_FILE=<offline key> sops -d` and `SOPS_AGE_SSH_PRIVATE_KEY_FILE=~/.ssh/homelab sops -d`, each with the other unset.
    - **Root passwords are not in the SOPS file**, though inventory §14 says so: the runbook sets them by hand. The user confirms each device's is in 1Password, or sets a new one with `passwd` on the device and saves it; this PR corrects §14.
    - **Host keys**: per device, `scp -O root@<ip>:/etc/dropbear/dropbear_{ed25519,rsa}_host_key` into a directory on the encrypted disk, add the four files to 1Password as documents (`er605-dropbear-ed25519` …), then delete the local copies. Dropbear's format is kept as is: step 9 bakes it back unchanged.
    - **Check**: the user ticks each of the 28 paths above (and two root passwords) against 1Password in the PR. For each host key, `sha256sum` of the 1Password document equals `ssh root@<ip> sha256sum /etc/dropbear/<file>`: same bytes, so the same key. The on-device fingerprints already match `ssh-keyscan` ([Evidence](#evidence)).
    - **Files**: `docs/plan.md` (tick, evidence), `docs/inventory.md` §14 (root passwords). Nothing on the devices changes, so no rollback is needed.
2. [ ] The rest of the repository guardrails ([inventory §16](inventory.md#16-repository-guardrails-homelab-had); the deny rules, secret scanning and `main`'s ruleset are in place): CI with gitleaks and a diff budget (a PR changing more than about 150 lines outside `docs/` fails unless labelled `large`), the hooks; then `secrets.sops.yaml` and `.sops.yaml` (the same two age recipients) from the 1Password export; `bin/` and images in `.gitignore`, kept only on encrypted disk. Check: on a test PR, CI passes; it fails on a secret generated at runtime and on a diff over budget, and passes over budget once labelled `large`; `sops -d` opens `secrets.sops.yaml` with each of the two age keys on its own.
3. [ ] `check.sh`, passing against today's Ansible-managed devices: the acceptance test for every image. Save its output from both devices as the baseline, so a failure after a flash can be told apart from one that was already there.
4. [ ] Snapshot today's state and make a verified rollback pair per device, a prerequisite for any flash:
    1. `cat /etc/apk/world` and `apk list --installed` (the package lists); `tar` of `/etc/vnstat` with vnstat stopped.
    2. `owut check` must show no downgrades. Then `owut download --force --init-script /etc/owut.d/homelab-init.sh`: without `--force` owut declines to build when nothing has changed, and without the init script the image's first boot re-enables the services homelab keeps off. owut verifies the checksum and runs `sysupgrade -T` on the result. Copy `/tmp/firmware.bin` off and record its sha256 and owut's build manifest.
    3. `sysupgrade -b` immediately after, so the backup matches that image; `gzip -t` it and list it to confirm `/etc/config`, the keep lists and the host keys are inside.
    4. Prove the pair on eap225: flash it with `sysupgrade -f <backup> <rollback image>` and run `check.sh`; it must match the baseline. er605's pair is the same procedure; it is not flashed unless needed.
5. [ ] *Any time.* Measure er605's memory during an adblock reload (idle is in risk 7).
6. [ ] Image Builder in a container, 25.12.6, both profiles; `make manifest` to record exactly what goes in.
7. [ ] Rehearse `sysupgrade -f <archive> <image>` on eap225 with an archive built by `build.sh`: a dummy file, the stamp file, and a rendered `wireless` that differs from the live one in one harmless option (the 2.4 GHz channel). After a cold boot the dummy file and the new option are live, the clock is current before NTP, and `check.sh` passes.
8. [ ] eap225 image; flash; `uci export` diff; `check.sh`.
9. [ ] er605 image with Python warden unchanged, for parity; flash in a quiet window; `uci export` diff; `check.sh`; vnstat totals carried over.
10. [ ] Tailscale on er605:
    1. Default netfilter mode (risk 1); confirm DHCP renewals on every WAN and that only the CGNAT-hop ping is lost.
    2. Masquerade and forwarding as tailscaled sets them, alongside fw4.
    3. Tailnet policy: `autoApprovers` for `192.168.0.0/24`, `tag:router` for er605, key expiry off.
    4. fw4 `tailscale` zone.
    5. Start after mwan3; restart from `mwan3.user` if rule 1310 is missing.
    6. Test: reboot with every WAN unplugged then plug one in; BSNL upstream cut; `mwan3 restart`; DHCP renewal on every WAN; subnet route and SSH from outside.
    7. Memory again during an adblock reload.
11. [ ] Go warden to [warden-spec.md](warden-spec.md), then the server; swap it into the er605 image.
12. [ ] *Any time.* devil on Linux: BIOS, Wake-on-LAN, watchdog, UPS shutdown with NUT and a cut-power test; test waking after a normal shutdown, after pulling power and after an hour off.
13. [ ] Archive homelab once question 7 is settled; delete it later.

## Evidence

Checked on 2026-12-12 against OpenWrt's `openwrt-25.12` branches (core at b8e9f5f, packages at fd1711d) and Tailscale v1.106.4:

| Claim | Where |
|---|---|
| Router defaults are `dnsmasq firewall4 nftables kmod-nft-offload odhcp6c odhcpd-ipv6only ppp ppp-mod-pppoe`; no LuCI in the Image Builder | `include/target.mk` |
| eap225 v4: `IMAGE_SIZE 13824k`, `wpad-basic-mbedtls` and ath10k by default; er605 v2: `DEVICE_COMPAT_VERSION 1.2` | `target/linux/ath79/…`, `target/linux/ramips/image/mt7621.mk` |
| `FILES` copied first, then package scripts (users added), then every init script enabled unless in `DISABLED_SERVICES`; files stamped with `SOURCE_DATE_EPOCH` | `include/rootfs.mk`, `target/imagebuilder/files/Makefile` |
| uci-defaults run in name order; failures kept and retried | `package/base-files/files/etc/init.d/boot` |
| `sysupgrade -f` uses the given `.tar.gz` as the config archive; preinit unpacks it and merges `passwd`, `group`, `shadow` | `sbin/sysupgrade`, `lib/preinit/80_mount_root` |
| First-boot scripts: base-files DUID and ULA (only if `auto`); https-dns-proxy, adblock, mwan3, rpcd, uhttpd-mod-ubus only migrate old options | the packages' `uci-defaults` |
| Package names: `vnstat2`, `python3`, `python3-paho-mqtt` (1.6.1, which warden supports), `uhttpd-mod-ubus`, `etherwake`, `adblock` 4.5.11 (the Hagezi Pro path and every option homelab sets exist), `https-dns-proxy` 2026.05.06 (likewise) | packages feed |
| `sysfixtime` sets the boot clock from the newest file's modification time under `/etc` | `package/base-files/files/etc/init.d/sysfixtime` |
| `owut download` declines when there are no changes unless `--force` (which also allows downgrades) | owut at 66b7fee (the 25.12 package) |
| BusyBox: `start-stop-daemon`, `setsid`, `flock`, `nslookup` yes; `nohup`, `su`, `base64`, `stat`, `ether-wake` no | `package/utils/busybox/Config-defaults.in` |
| mwan3 2.12.0 adds rules `id+1000/2000/3000` on interface up, deletes all of 1000–3999 on stop; table id = interface order | `net/mwan3` |
| Tailscale 1.106.4, `START=80`, nftables by default; mwan3 detection at start only; `disable-linux-cgnat-drop-rule` supported | `net/tailscale`, `wgengine/router/osrouter/router_linux.go`, `tailcfg/nodecap` |
| WAN addresses and DHCP servers private (`192.168.20/31/51.0/24`); er605 idle 124 MiB available of 243 | `ip -4 addr`, `ifstatus`, `free` on er605, 2026-12-13 (BusyBox `free` ignores `-m`: KiB) |
| `ts-input` drops CGNAT sources not on `tailscale0` with no conntrack exemption; `ts-forward` drops only those leaving on `tailscale0` | `util/linuxfw/nftables_runner.go` at v1.106.4 |
| Host keys (`dropbearkey -y` on the device = `ssh-keyscan`, 2026-12-13): er605 ed25519 `SHA256:NdVHxStnPys2UF8dtHwaMYsUT6ViN7RXEq/rP3YX0kY`, RSA `SHA256:jIwsFyCw6ODnM+PDPTJQfDBFFQ+L/CNLUUPH6SKLTX8`; eap225 ed25519 `SHA256:Jv1GzTNYKMtNfywwGz0tvAk4XNctm4Q4ef6WHMjERb4`, RSA `SHA256:pPntiz05LVxebfxI6HPBt8GEvj2XkcLyU3q7pokWfsw` | both devices |
| homelab's SOPS file holds no root password | key names in `group_vars/all/secrets.sops.yml` at homelab 5776322; `docs/runbooks/openwrt.md` sets them by hand |
| Go agent skeleton for mipsle softfloat: 6.9 MB, 1.7 MB xz | built here with Go 1.24 |

## Still unverified

Needs the devices or a build:

- [ ] Memory during an adblock reload (step 5), and the Go agent's RAM on the router.
- [ ] eap225's actual image size (the release image, with LuCI, leaves 5.8 MB free, so one without LuCI should fit).
- [ ] Tailscale's routing during a BSNL upstream failure (risk 2: the rules are verified, the effect is reasoned, not observed).
- [ ] Failsafe with the reset button on both devices (question 6).
- [ ] `sysupgrade -f` end to end on this hardware (step 7).
