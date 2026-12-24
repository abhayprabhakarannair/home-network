# Inventory: what er605 and eap225 do today

Everything the homelab-managed router and access point provide on 2026-12-12 (homelab at 5776322). The rebuild is done when every row has a home. Section 10 summarises warden (at 51eeaaf) and the console (at 9e9fc36); [warden-spec.md](warden-spec.md) has every behaviour the Go rewrite must keep.

Where each feature ends up:

- **Image**: a file or package baked into the OpenWrt image.
- **Runtime**: state created while the device runs, lost on every `sysupgrade -n`.
- **Code**: something a program does (warden or a script).

Verbatim homelab files (templates, tasks, handlers, `verify.yml`, `CLAUDE.md`'s gotchas) are in [reference/homelab-sources.md](reference/homelab-sources.md): the values here are a summary, that file is the record.

**Scope, 2026-12-13** ([plan](plan.md#direction)): §7 per-device ISP switching (except the Jio box's fixed rule in §6), §8 degraded-ISP detection, §9 usage and shaping and §10 warden are out of the images; they record what homelab did, for if they return.

## 1. Base system and ports (image)

| Feature | Today | Note |
|---|---|---|
| OpenWrt 25.12.6 | owut builds on the ASU server | Image Builder, same release. Profiles: er605 `ramips/mt7621` `tplink_er605-v2` (256 MiB RAM, 128 MiB NAND); eap225 `ath79/generic` `tplink_eap225-v4` (128 MiB RAM, 16 MiB NOR). Never a v3 image on the v4: it can brick it |
| Hostname, IST timezone (`IST-5:30`, `Asia/Kolkata`), 128 KB log, `ttylogin 0`, `urandom_seed 0`; NTP client on `0–3.openwrt.pool.ntp.org`, no NTP server | `system` | er605's `system` has `compat_version '1.2'` (25.12's config version): a baked file without it fails the next sysupgrade image check |
| BSNL on WAN (`wan1`), RailWire on WAN/LAN1 (`lan2`), Jio on WAN/LAN2 (`lan3`) | `network`: interfaces `wan_bsnl`, `wan_railwire`, `wan_jio`, DHCP on each, metrics 10/20/30, `peerdns 0` | The interface names are a contract: mwan3, adblock triggers, `wanpref-sync` (`/var/run/mwan3track/wan_<isp>`), warden's `WARDEN_WANS` and the dhcp `ignore` sections all use them |
| Port MACs copied from the stock firmware | `macaddr` `98:03:8e:71:9d:ba`, `…:bb`, `…:bc` on `wan1`, `lan2`, `lan3`; `…:b9` on the `lan4` and `lan5` devices (not on `br-lan`) | Keep: an ISP that learned a MAC may refuse another |
| LAN bridge on LAN1/LAN2 (`lan4`, `lan5`), `192.168.0.1/24` | `br-lan` | |
| Packet steering across both cores | `network` `globals` | |
| IPv4 only | firewall `disable_ipv6`, odhcpd disabled; no `wan6`, `ula_prefix` or `ip6assign` in `network` | Leave odhcpd out of the image. Keep devil's only uplink on er605's cable: joining an ISP router's Wi-Fi gives it an IPv6 route that bypasses failover and ISP switching |
| Capacity | er605 243 MiB RAM, 124 MiB available at idle (2026-12-13; warden ~20 MB), 94.5 MB free overlay since its image (2026-12-14); eap225 6.7 MB overlay | sizes the Tailscale decision and eap225's image |

### Packages

| Device | Add | Remove |
|---|---|---|
| er605 | `mwan3`, `adblock`, `https-dns-proxy`. Out of scope since 2026-12-13: `python3`, `python3-paho-mqtt`, `vnstat2`, `conntrack`, `sqm-scripts`, `rpcd` | `odhcpd*`, `odhcp6c`, `ppp*` |
| eap225 | Nothing. `rpcd`, `uhttpd`, `uhttpd-mod-ubus` served warden only (out of scope since 2026-12-13). No Python: it needs ~12 MB against ~6 MB free | `dnsmasq`, `odhcpd*`, `odhcp6c`, `ppp*` |

## 2. Firewall (image)

| Feature | Today |
|---|---|
| Input and forward rejected by default; the `wan` zone's forward is DROP, its input REJECT; `lan` accepts everything | `defaults`, zones |
| LAN to all three WANs, NAT, MSS clamping, SYN-flood protection | `wan` zone holds all three |
| DHCP renewals and ping allowed from the WANs (both `family ipv4`); no port forwards | two rules. The stock IPv6, IPsec and ISAKMP rules are left out: don't ship the default `firewall` file |
| mwan3 marks with fwmark mask `0x3F00`; adblock and mwan3 add their own nft tables | `mwan3` globals `mmx_mask` |

## 3. DHCP and local DNS (image, with secrets)

| Feature | Today |
|---|---|
| Pool `.100`–`.249`, 12 h leases, authoritative, `dhcpv4 server` | `dhcp` |
| No DHCP on the ISP ports | a `config dhcp 'wan_<isp>'` with `ignore 1` per WAN |
| Reservations: `dhcp_hosts`, devil's wake entry (`wol.devil`), `wanpref-probe` (`02:00:00:00:00:fe` → `.254`, no device; verify tested switching with it). Each `name` becomes its `.lan` hostname; names must include `jio-stb` (used by `wan_preferences`) and `eap225` (`.2`) | MACs and IPs exist only in homelab's SOPS file: export them |
| `.lan` names, cache 1000, EDNS 1232, LAN-only, leases in RAM; `domainneeded`, `boguspriv`, `filterwin2k 0`, `localise_queries`, `rebind_localhost`, `expandhosts`, `nonegcache 0`, `readethers`, `nonwildcard` | `dhcp` |
| Rebind protection, exception for `mephisto.iamabhay.fyi` and its subdomains (their records point at tailnet addresses) | needed only for names whose public records point at private or tailnet addresses |
| `use-application-dns.net` answered NXDOMAIN so Firefox keeps the router's DNS; iCloud Private Relay's `mask.icloud.com` deliberately not | `dhcp` |

## 4. DNS over HTTPS (image)

| Feature | Today |
|---|---|
| `https-dns-proxy`: `https://cloudflare-dns.com/dns-query` on 127.0.0.1:5053 (bootstrap `1.1.1.1,1.0.0.1`), `https://dns.google/dns-query` on :5054 (bootstrap `8.8.8.8,8.8.4.4`), `force_ip_family ipv4`; enabled and running | `https-dns-proxy` |
| dnsmasq forwards only to them; no plain fallback (it would leak lookups) | `noresolv`, `server` |
| Proxy runs as `nobody`, doesn't edit dnsmasq's config, doesn't force LAN DNS, heartbeat off | `https-dns-proxy` `main` |

## 5. Ad blocking (image; list downloaded at runtime)

| Feature | Today |
|---|---|
| Hagezi Multi Pro (~245k domains) in dnsmasq: feed `hagezi`, `adb_hag_feed 'wildcard/pro-onlydomains.txt'`, `adb_dns dnsmasq`, `adb_fetchcmd uclient-fetch` (no curl on er605); enabled, not kept running (its instance exits once the list is loaded) | `adblock` |
| Daily refresh: `30 4 * * * /etc/init.d/adblock reload` (`reload` downloads; `restart` only rebuilds from the copies in RAM; the init script refuses while a run is in progress) | `/etc/crontabs/root`, 0600: bake it; `cron` enabled and running |
| Lists re-fetched when a WAN comes up | `adb_trigger` per WAN |
| LAN DNS bridged to 1.1.1.1 while dnsmasq restarts | `adb_nftbridge 1`, `adb_bridgednsv4 1.1.1.1` |
| Exempt devices by MAC get plain, unfiltered DNS: `jio-stb`, since 2026-12-13 (live channels failed to load), set by hand on er605, not in homelab | `adb_nftallow 1`, `adb_allowdnsv4 1.1.1.1`, `adb_nftmacallow '20:51:f5:bc:73:88'` |
| Allowlist (empty) | `/etc/adblock/adblock.allowlist` |

After a flash there is no blocklist until a WAN comes up and `adb_trigger` starts the first download.

If a ZEE channel fails on the Jio box it needs `pubads.g.doubleclick.net`: allowlist it for every device or exempt the box (decision 23). Hagezi Multi Normal (~195k) is the step back if Pro breaks sites.

## 6. Multi-WAN (image)

| Feature | Today |
|---|---|
| Ordered failover BSNL → RailWire → Jio, no load balancing | `mwan3` policy `failover` |
| Each WAN pings 1.1.1.1, 8.8.8.8, 9.9.9.9 every second; down after 3 failed rounds, up after 5 | `mwan3` interfaces: `family ipv4`, `reliability 1`, `count 1`, `timeout 1`, `interval 1`, `down 3`, `up 5`; mwan3 enabled and running |
| Per-round latency recorded for warden, without changing up/down | `check_quality`, both limits at the 1 s timeout |
| Connections flushed only when BSNL goes down (a flapping backup would reset the house) | `flush_conntrack` on the first WAN only |
| No route when every WAN is down | `last_resort unreachable` |
| `jio-stb` prefers Jio, then the others in order | members `wan_<isp>_m<1..3>` (metric = position, weight 1); policies `failover` (bsnl, railwire, jio) and `prefer_jio` (jio, bsnl, railwire); rules `device_jio_stb` (`src_ip` its reserved IP) then `default` (`dest_ip 0.0.0.0/0`, `failover`) |

Measured: 4.3 s outage when BSNL's upstream died with the link up, ~2 s for a pulled cable.

The interface order is load-bearing: mwan3 numbers its routing tables by it (bsnl 1, railwire 2, jio 3), and `wanpref-sync` hard-codes that mapping.

Diagnostics: `mwan3 use wan_<isp> uclient-fetch -q -O - https://ipinfo.io/org` shows the ISP behind each WAN; `ping -I lan2` to RailWire's ONT (`192.168.51.1`), `100.85.128.1` and 1.1.1.1 side by side repeats the loss test.

## 7. Per-device ISP switching (scripts in the image, state in RAM)

| Feature | Today |
|---|---|
| `ubus call wanpref set '{"ip":…,"isp":<isp>|"auto"}'`, callable only by the `warden` user | rpcd plugin `/usr/libexec/rpcd/wanpref`, ACL `/usr/share/acl.d/warden.json` |
| Only reserved addresses can be switched (an override follows the address) | `wanpref-sync reserved` |
| Override applies only while its ISP is online and not degraded | `wanpref-sync`, `ip rule` priority 1500 to the ISP's table |
| Rebuilt on every mwan3 event | `/etc/mwan3.user` |
| Overrides on addresses no longer reserved are deleted | `wanpref-sync` |
| A device whose route changes loses its tracked connections, so it moves at once | `conntrack -D` |
| A reboot returns every device to automatic (decision 18) | state in `/tmp/wanpref` |
| `ubus call wanpref degraded '{"isps":[…]}'` suspends overrides to those ISPs | `/tmp/wanpref-degraded` |
| `set` refuses anything but `192.168.0.1`–`.254` without leading zeros; `auto` allowed for any LAN address | `wanpref` |
| Errors come back as `{"error": …}` with exit 0: `invalid JSON`, `isps must be a list`, `unknown isp`, `unknown method`, `not a LAN address`, `not a reserved address`; success returns `{"ip","isp"}` or `{"isps":[…]}` | `wanpref` |
| `/tmp/wanpref` 0755 and its files 0644 so warden can read them; the plugin sets `umask 022` because rpcd runs plugins with 077 | `wanpref`, `wanpref-sync` |
| Only devices whose applied override changed lose connections (`conntrack -D -s` and `-d`; exit 1 means nothing to drop) | `/tmp/wanpref-applied` |
| The hook exists because mwan3 deletes `ip rule`s in 1000–3999 when it stops | `/etc/mwan3.user` |

Files in the image: `/usr/libexec/wanpref-sync` (0755), `/usr/libexec/rpcd/wanpref` (0755; the directory must exist), `/etc/mwan3.user` (0755), `/usr/share/acl.d/warden.json` (0644; methods `set` and `degraded` for user `warden`). rpcd discovers plugins only at start and ubusd reads ACLs only on SIGHUP: after changing them by hand, `/etc/init.d/rpcd restart && kill -HUP $(pidof ubusd)`, then `/usr/libexec/wanpref-sync`.

## 8. Degraded-ISP detection (code)

| Feature | Today |
|---|---|
| Loss and median latency per online ISP over the last minute | warden, from mwan3track's per-round files |
| Degraded at ≥ 5 % loss or ≥ 300 ms; recovered at ≤ 2 % and ≤ 200 ms | warden |
| Degraded set passed to `wanpref degraded` | warden |

Code, like warden (§10) and the `wanpref` scripts (§7). Without it a device switched to RailWire stays on it through 6–10 % loss (decision 26).

## 9. Usage and shaping (image; counters at runtime)

| Feature | Today |
|---|---|
| vnstat per WAN port (`wan1`, `lan2`, `lan3`), database on flash in `/etc/vnstat` | `/etc/config/vnstat`; `vnstat.conf` `DatabaseDir "/etc/vnstat"`. vnstatd doesn't create the directory: `/etc/vnstat` (0755) must exist in the image |
| Months start on the 21st (Jio's billing day) | `MonthRotate 21` in `vnstat.conf` (the package's default is 1) |
| Jio's 1000 GB cap | warden setting |
| cake shaping available, no WAN shaped | `sqm-scripts` installed, `sqm` empty, enabled but not running (no procd instance). To shape: `piece_of_cake.qos`, `cake`, `linklayer ethernet`, `overhead 44`, `tcMPU 84`, rates ~90 % of measured (decision 21) |

`sysupgrade -n` wipes `/etc/vnstat`: copy it off before a flash and back after. vnstat records an interface's month only once it carries traffic, so usage is expected only for online WANs.

## 10. warden on er605 (code)

From warden at 51eeaaf (Python, ~1,500 lines plus tests) and console at 9e9fc36. er605 runs the modules `system`, `wake`, `wan` and `clients`; `power`, `sensors` and `ups` were devil's and return if devil runs an agent again.

### Bus and agent

| Behaviour | Detail |
|---|---|
| Connection | MQTT over TLS (system CA store) to the server (today Funnel on mephisto, `:8443`), user and client id `er605`/`warden-er605`, keepalive 30 s, reconnect every 2–30 s, QoS 1, up to 100 queued messages |
| Topics | `home/er605/meta`, `state`, `status` retained; `event` not; subscribes to `cmd` |
| `status` | plain text: `online` on connect; `suspended` before a suspend (`power`); `offline` as the last will and on a clean stop, only if still `online` |
| `meta` | `kind: warden`, `version`, `modules`, `commands` (plus `refresh`), `wakes` from `wake` |
| `state` | one object keyed by module, published on any change and at least every 30 s |
| Commands | `<command> [args…] [source]`, at most 96 bytes, every word `^[a-z0-9_.-]{1,31}$`, argument count fixed per command; `source` defaults to `mqtt` |
| `refresh` | republishes `meta` and `state` |
| Rejections | event `rejected` with `reason`: `malformed`, `unknown command`, `unknown target`, `invalid ip`, `unknown isp`, `not a reserved address` |
| Resume | a wall-clock jump of more than 5 s over the monotonic clock (suspend) republishes `online` and emits `resumed` |
| Robustness | `wake`, `wan` and `clients` poll on their own threads (`system` is computed when state is built); a failing poll is logged once per distinct error and skipped, so state never freezes while the agent reads online; all module code runs under one lock |

### `system`

`kernel`, `uptime_s`, `boot_time`, `load` (1, 5, 15 min), `mem_used_pct` (from `MemAvailable`), `disks`: `mount`, `used_pct` (as `df`, root-reserved blocks excluded), `size_bytes`, for `/overlay`.

### `wake`

| Behaviour | Detail |
|---|---|
| `wake <target>` | UDP magic packet to `192.168.0.255:9`, always sent even if the target looks online |
| Power state | ICMP echo over an unprivileged socket every 5 s (1 s while waking); `online`, `offline` after 3 misses, `waking`, `unknown` until the first ping; `last_seen_s`, `waking_for_s` |
| Events | `wake_sent`, `wake_failed`, `up` (with `after_s` after a wake), `down`, `wake_timeout` after 180 s |
| Fault | a refused ping socket (`ping_group_range` missing) is logged, not read as offline |

### `wan`

| Behaviour | Detail |
|---|---|
| Links | `bsnl=wan_bsnl/wan1`, `railwire=wan_railwire/lan2`, `jio=wan_jio/lan3` in failover order; polled every second |
| Status | mwan3track's `STATUS` file per interface; missing means `down`; `active` is the first online link |
| Usage | `vnstat --json m 1` every 60 s, rx + tx of the current cycle per device; `cap_bytes` for Jio (1000 GB); on failure the last values stay and `usage_error` says why |
| Live rates | `rx_bps`, `tx_bps` over 5 s from `/sys/class/net/<dev>/statistics`; republished only on a change of at least max(100 kbit/s, 10 % of the last published value) |
| Quality | each new `TRACK_<ip>` round (by mtime) is a sample, with `LATENCY_<ip>` when up; 60 s window, at least 20 samples; `loss_pct`, median `latency_ms`; republished on 1 point of loss or 20 % of latency |
| Degraded | at ≥ 5 % loss or ≥ 300 ms, recovered at ≤ 2 % and latency unknown or ≤ 200 ms; too few samples clears it with `wan_recovered` carrying nulls; going offline clears it with no event |
| Router notification | `ubus call wanpref degraded` on every change and every 60 s, retried after 10 s on failure |
| `isp <ip> <isp\|auto>` | checks the address is canonical IPv4, the ISP known or `auto`, and, for a real ISP only, that the address is reserved (`uci show dhcp`); then `ubus call wanpref set`. `auto` works for any address, so stale overrides can be cleared |
| Overrides | read from `/tmp/wanpref/<ip>`; unreadable keeps the last known set and emits `error` once |
| Per device | `via` (ISP in use: override if online and not degraded, else preference then failover order) and `override` |
| Events | `wan_up`, `wan_down`, `wan_degraded`, `wan_recovered` (with loss and latency), `isp_set`, `isp_failed`, `error` |

### `clients`

| Behaviour | Detail |
|---|---|
| Devices | every `192.168.0.0/24` address in `ip -4 neigh` that is REACHABLE, DELAY, PROBE, STALE or PERMANENT; polled every 5 s |
| One per device | a MAC seen at several addresses is listed at its leased address, else the freshest |
| Names | DHCP reservation, then lease name; `reserved` flag |
| Link | `wifi` with `band` (5 GHz at ≥ 4900 MHz) and `signal`, or `wired`; omitted for every device while eap225 can't be reached; from eap225's `hostapd.*` `get_clients` over ubus JSON-RPC (session login, re-login when it expires) |
| Route | `via` and `override` from `wan` |
| Events | `joined`, `left` |
| Privacy | no MAC addresses published |

### Security and service

- User `warden` (UID 200): `/etc/passwd` `warden:x:200:200:warden:/var/empty:/bin/false`, `/etc/group` `warden:x:200:`, `/etc/shadow` `warden:*:0:0:99999:7:::`.
- `/etc/sysctl.d/90-warden.conf`: `net.ipv4.ping_group_range=200 200`, so it pings without root.
- procd (`/etc/init.d/warden`): `START=99`, user and group `warden`, `no_new_privs 1`, `respawn 3600 5 0`, `stderr 1` (to logread). Today it runs `/usr/bin/python3 -m warden` with `PYTHONPATH=/opt/warden` and `PYTHONDONTWRITEBYTECODE=1`, code in `/opt/warden/warden`.
- Root actions only through `wanpref` behind the ubus ACL.
- `/etc/warden` 0750 root:warden; `env`, `password`, `wifi-password` 0640.
- The wake target must answer ping from `192.168.0.1` (on Linux devil, allow ICMP echo).

### `/etc/warden/env`

```sh
WARDEN_MQTT_HOST=<server>            # today mephisto.tail6aa22b.ts.net
WARDEN_MQTT_PORT=8443
WARDEN_MQTT_USER=er605
WARDEN_MQTT_PASSWORD_FILE=/etc/warden/password
WARDEN_TOPIC=home/er605
WARDEN_MODULES=system,wake,wan,clients
WARDEN_GRACE_S=10
WARDEN_DISKS=/overlay
WARDEN_WAKE_TARGETS=devil=<mac>@<ip>
WARDEN_WAKE_BROADCAST=192.168.0.255
WARDEN_WANS=bsnl=wan_bsnl/wan1,railwire=wan_railwire/lan2,jio=wan_jio/lan3
WARDEN_WAN_CAPS=jio=1000
WARDEN_WAN_PREFERENCES=<jio-stb ip>=jio
WARDEN_LAN=192.168.0.0/24
WARDEN_WIFI_API=http://192.168.0.2/ubus
WARDEN_WIFI_USER=warden
WARDEN_WIFI_PASSWORD_FILE=/etc/warden/wifi-password
```

### Console

- One card per device, built from `meta.kind` and `meta.commands`; no device-specific code; everything rendered with `textContent`.
- Power badge (Online, Asleep, Off, Waking, Agent down, Offline), preferring the waker's ping over the agent's own status; age of the last live (not retained) state, amber after more than 90 s; a stopped agent's retained readings are hidden.
- **Wake** button on each machine in any device's `meta.wakes`, sent through an online waker.
- Uptime, load, memory and disk bars.
- Links in failover order with the active one, live rates, loss and latency, a "degraded" badge, usage with a bar against the cap.
- Devices online with link (wired, or band and signal bars) and the ISP in use; for reserved devices an Auto/ISP choice sent as `isp <ip> <isp|auto>`, a degraded ISP marked, and where traffic actually goes when an override is not in use.
- Recent events; a top bar with the link in use and devices online; light and dark themes.
- A static site that connects over WebSocket at `/mqtt` as the `console` user, which reads `home/#` and writes `home/+/cmd` only. Today served from mephisto; it goes with the server.

## 11. eap225 (image, with secrets)

| Feature | Today |
|---|---|
| One SSID on both bands, WPA2-PSK, country IN | `wireless` (SSID and key in SOPS): interfaces `home_5g`, `home_2g`, `encryption psk2`, `network lan`, `mode ap` |
| 5 GHz channel 36, VHT80; 2.4 GHz auto, HT20 | `radio0` = `pci0000:00/0000:00:00.0` (`5g`), `radio1` = `platform/ahb/18100000.wmac` (`2g`): a baked file must use these board paths |
| Bridged to the LAN, `.2` by reservation | `network`: `br-lan` on `eth0`, `lan` `proto dhcp` with no static address, so it depends on er605's `eap225` reservation |
| No DHCP server, no router adverts | leave dnsmasq and odhcpd out of the image |
| *Out of scope since 2026-12-13, not in the image:* read-only `warden` login for `hostapd.*` `get_clients` | `/etc/config/rpcd`: socket `/var/run/ubus/ubus.sock`, `timeout 30`, root login `$p$root` (read and write `*`), `warden` login (hash in SOPS) with read group `warden`; ACL `/usr/share/rpcd/acl.d/warden.json` (a different path from er605's ubusd ACL); needs `rpcd`, `uhttpd`, `uhttpd-mod-ubus` |

The PoE injector is passive 24 V: never cable a PC to its PoE port.

## 12. Operations Ansible provided

| Today | Replacement to plan |
|---|---|
| Rollback if the router doesn't reconnect within 120 s | none automatic: keep the last good image and a `sysupgrade -b` backup; failsafe (reset at boot); serial on er605 |
| `site.yml --check --diff` | diff `files/` against the live `/etc/config` |
| Applying a change | `reload_config` alone is not enough. Router config: `reload_config && /etc/init.d/system reload && /etc/init.d/mwan3 restart && /etc/init.d/sqm restart`, run detached (it restarts the network under the SSH session). `vnstat.conf`: `/etc/init.d/vnstat restart`. wanpref files: §7. adblock: wait until `/etc/init.d/adblock running` fails, then `restart`. eap225: `reload_config && /etc/init.d/rpcd reload` |
| `verify.yml` | a `check.sh` over SSH; see the list below |
| `sysupgrade -b` backups to `~/openwrt-backups/<host>-<time>.tar.gz`, checked with `gzip -t` | keep: they hold `/etc/shadow`, the Wi-Fi key and warden's passwords, so private |
| Never `apk upgrade` (each package stored twice on the overlay), never `sysupgrade -F` | still true |
| owut upgrades with a backup first | new Image Builder release |
| SSH with the homelab key, root password | bake `authorized_keys` and the root hash; host keys ride in the `-f` archive, copied from the device |

### What `verify.yml` checked on er605, eap225 and warden

The full playbook is in [reference/homelab-sources.md](reference/homelab-sources.md).

- **Router basics:** `nslookup one.one.one.one 127.0.0.1` and `ping -c1 -W2 1.1.1.1` from the router; odhcpd not running.
- **WANs:** at least one online; traffic on the first online one; down WANs reported, not failed; cake on both directions of every shaped WAN that is up.
- **DNS:** `uci get dhcp.@dnsmasq[0].server` is exactly `127.0.0.1#5053` and `#5054`, and both proxies are listening.
- **Ad blocking:** status `enabled` with more than 50,000 domains in `/var/run/adblock/adblock.runtime.json`; from a LAN client `googlesyndication.com` is NXDOMAIN and `one.one.one.one` resolves; each exempt MAC is in `nft list set inet adblock mac_allow`.
- **DHCP and preferences:** every reservation MAC in `uci show dhcp`; each preference has its `device_*` rule and a `prefer_*` policy with that ISP's `_m1` first.
- **ISP switching, as the `warden` user:** a non-LAN address refused; unreserved `.253` refused for an ISP and accepted for `auto`; the probe's override file readable; `degraded` with an unknown ISP refused; the override dropped while degraded and restored after; `wanpref-sync` deletes an unreserved override and keeps a reserved one. BusyBox has no `su`: verify dropped privileges with Python's `os.setuid`, which a Python-free image needs another way to do.
- **eap225:** exactly 2 radios, both up, both on the home SSID; no `dnsmasq` or `odhcpd` process; clock within 60 s.
- **warden over MQTT:** `home/er605/status` online and `meta.kind` `warden`; `state.wan.links` named `[bsnl, railwire, jio]` in order; `used_bytes` on each online link and no `usage_error`; `rx_bps` on the active link; `state.system.disks` mounts `[/overlay]`; no retained topics from removed devices.
- **Updates:** `owut check` reported pending updates. With Image Builder images that compares against ASU builds, not yours: restate it as "a newer release or package revisions available", or drop it.

## 13. Image pitfalls

1. Packages' first-boot defaults change baked files (after upgrades they restored odhcpd's sections and `dhcp_default_duid`). Diff `/etc/config` against `files/` after each new image's first boot.
2. `sysupgrade` without `-n` restores the old `/etc/config`, so the image's config never applies; with `-n` the vnstat database and host keys go unless handled.
3. Images contain secrets (Wi-Fi key, MQTT password, rpcd hash, root hash): never public.
4. eap225 has 16 MiB flash; its image-built system leaves 6.7 MB free (2026-12-14). Image Builder images carry no LuCI; `rpcd`, `uhttpd` and `uhttpd-mod-ubus` are needed only if warden returns.
5. er605's dropbear has no sftp server: OpenSSH's `scp` needs `-O`. Dropbear drops a session whose command exceeds 9000 bytes, and kills its background jobs on logout, `nohup` included (detach another way). BusyBox there has no `base64` or `stat`.
6. Stock TP-Link SSH (dropbear 2018) needs `-o HostKeyAlgorithms=ssh-rsa`; only relevant when reinstalling from stock.
7. The devices carry homelab's keep lists (`/lib/upgrade/keep.d/homelab-router`, `homelab-ap`, `warden`) and owut's first-boot script (`/etc/owut.d/homelab-init.sh`), and so does any `sysupgrade -b` backup. Leave them out of the images; a backup restored with `-r` brings them back.
8. ntpd runs in a ujail and, started before the LAN's DHCP lease brings DNS, never resolves its servers: the clock stays wrong after every boot. eap225's image restarts sysntpd on lan's `ifup` (`files/eap225/etc/hotplug.d/iface/90-ntp`); er605 needs nothing: its `resolv.conf` points at dnsmasq from the start, and it synced unaided after three boots (plan step 9).

## 14. Secrets to export before deleting homelab

None ([plan step 1](plan.md#steps)). The DHCP reservations and Wake-on-LAN MACs and IPs are in er605's `uci show dhcp`; `mqtt.er605` and `ap_api.*` are on the devices; the Wi-Fi password and root passwords (never in SOPS: the runbook sets them by hand) are known to the user. The rest of homelab's SOPS file is homelab's and can be regenerated, and it stays readable in the archived repository while `~/.ssh/homelab` is in 1Password. Dropbear's host keys are copied from the device into each flash's `-f` archive.

## 15. What the server must provide

Where it runs is open. Whatever runs it, agents and the console need:

| Need | Why |
|---|---|
| MQTT 3.1.1 semantics: retained messages, last will, QoS 1, clean sessions | `meta`, `state` and `status` are retained; `offline` is the last will, fired on keepalive loss (agents use 30 s, so within ~45 s) |
| The retain flag set only on delivery from the retained store, clear on live forwards | the console ages state and ignores retained events by it |
| Retained messages survive a server restart | otherwise every card disappears until each agent reconnects |
| An empty retained payload deletes the retained message | how removed devices are cleaned up |
| No small packet-size limit | `state` grows by ~120 bytes per LAN device; `cmd` may be capped at 96 bytes |
| TLS, a certificate clients verify against the system CA store | agents use no CA file |
| Reachable by agents dialling out from behind CGNAT | no agent accepts connections |
| A login per client; the username is the topic id (`^[a-z0-9_-]{1,31}$`) and the ACL is keyed by it; no anonymous access | client ids differ: `warden-<user>`, and `console-<random>` with several sessions under one `console` user |
| ACL: a device writes only its own `meta`, `status`, `state`, `event` and reads only its own `cmd`; a UI user reads `home/#` and writes `home/+/cmd` | one compromised agent cannot command the others |
| WebSocket at `/mqtt` on the same origin as the console's static files over HTTPS (or a generated `config.url`), and the console's credentials in a generated `config.js` | the console runs in a browser |
| No retained topics left behind by removed devices | homelab's verify checked this |

## 16. Repository guardrails homelab had

All in place here since step 2 (2026-12-13), except a `check` job, which arrives with the first code (step 3). This repository adds a `budget` job (over 150 lines outside `docs/` fails unless labelled `large`).

- `.claude/settings.json` denying force pushes, pushes to `main`, `--no-verify`, changing `core.hooksPath`, merging PRs, `gh repo edit` and branch-protection API calls.
- CI jobs `check` (lint and tests) and `secrets` (gitleaks over the branch's history); a Claude review on every PR (`code-review.yml`; removed here 2026-12-24, plan step 15).
- A gitleaks pre-commit hook and a pre-push hook refusing `main`.
- GitHub secret scanning and push protection; `main` protected (PR only, checks green, conversations resolved, squash merge).
