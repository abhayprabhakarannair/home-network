# Inventory: what er605 and eap225 do today

Everything the homelab-managed router and access point provide on 2026-12-12 (homelab at 5776322). The rebuild is done when every row has a home. Section 10 summarises warden (at 51eeaaf) and the console (at 9e9fc36); [warden-spec.md](warden-spec.md) has every behaviour the Go rewrite must keep.

Where each feature ends up:

- **Image**: a file or package baked into the OpenWrt image.
- **Runtime**: state created while the device runs, lost on every `sysupgrade -n`.
- **Code**: something a program does (warden or a script).

The verbatim templates are in [reference/homelab-sources.md](reference/homelab-sources.md).

## 1. Base system and ports (image)

| Feature | Today | Note |
|---|---|---|
| OpenWrt 25.12.6 | owut builds on the ASU server | Image Builder, same release |
| Hostname, IST timezone, NTP client, 128 KB log | `system` | |
| BSNL on WAN (`wan1`), RailWire on WAN/LAN1 (`lan2`), Jio on WAN/LAN2 (`lan3`) | `network`: DHCP on each, metrics 10/20/30, `peerdns 0` | |
| Port MACs copied from the stock firmware | `macaddr` on `wan1`, `lan2`, `lan3` (`…:ba`, `…:bb`, `…:bc`) and LAN (`…:b9`) | Keep: an ISP that learned a MAC may refuse another |
| LAN bridge on LAN1/LAN2 (`lan4`, `lan5`), `192.168.0.1/24` | `br-lan` | |
| Packet steering across both cores | `network` `globals` | |
| IPv4 only | firewall `disable_ipv6`, odhcpd disabled | Leave odhcpd out of the image |

## 2. Firewall (image)

| Feature | Today |
|---|---|
| Input and forward rejected by default | `defaults` |
| LAN to all three WANs, NAT, MSS clamping, SYN-flood protection | `wan` zone holds all three |
| DHCP renewals and ping allowed from the WANs | two rules |

## 3. DHCP and local DNS (image, with secrets)

| Feature | Today |
|---|---|
| Pool `.100`–`.249`, 12 h leases, authoritative | `dhcp` |
| Reservations: `dhcp_hosts`, devil's wake entry (`wol.devil`), `wanpref-probe` (`02:00:00:00:00:fe` → `.254`, no device; verify tested switching with it) | MACs and IPs exist only in homelab's SOPS file: export them |
| `.lan` names, cache 1000, EDNS 1232, LAN-only, leases in RAM | `dhcp` |
| Rebind protection, exception for `mephisto.iamabhay.fyi` (its records point at tailnet addresses) | needed only for names whose public records point at private or tailnet addresses |
| `use-application-dns.net` answered NXDOMAIN so Firefox keeps the router's DNS | `dhcp` |

## 4. DNS over HTTPS (image)

| Feature | Today |
|---|---|
| `https-dns-proxy`: Cloudflare on 127.0.0.1:5053, Google on :5054, fixed bootstrap IPs | `https-dns-proxy` |
| dnsmasq forwards only to them; no plain fallback (it would leak lookups) | `noresolv`, `server` |
| Proxy runs as `nobody`, doesn't edit dnsmasq's config, doesn't force LAN DNS, heartbeat off | `https-dns-proxy` `main` |

## 5. Ad blocking (image; list downloaded at runtime)

| Feature | Today |
|---|---|
| Hagezi Multi Pro (~245k domains) in dnsmasq | `adblock` |
| Daily refresh at 04:30 | root's crontab: bake it |
| Lists re-fetched when a WAN comes up | `adb_trigger` per WAN |
| LAN DNS bridged to 1.1.1.1 while dnsmasq restarts | `adb_nftbridge` |
| Exempt devices by MAC get plain, unfiltered DNS (none; the Jio box is the candidate) | `adb_nftmacallow` |
| Allowlist (empty) | `/etc/adblock/adblock.allowlist` |

After a flash the blocklist is empty until the first download.

## 6. Multi-WAN (image)

| Feature | Today |
|---|---|
| Ordered failover BSNL → RailWire → Jio, no load balancing | `mwan3` policy `failover` |
| Each WAN pings 1.1.1.1, 8.8.8.8, 9.9.9.9 every second; down after 3 failed rounds, up after 5 | `mwan3` interfaces |
| Per-round latency recorded for warden, without changing up/down | `check_quality`, both limits at the 1 s timeout |
| Connections flushed only when BSNL goes down (a flapping backup would reset the house) | `flush_conntrack` on the first WAN only |
| No route when every WAN is down | `last_resort unreachable` |
| `jio-stb` prefers Jio, then the others in order | policy `prefer_jio`, rule on its address |

Measured: 4.3 s outage when BSNL's upstream died with the link up, ~2 s for a pulled cable.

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

## 8. Degraded-ISP detection (code)

| Feature | Today |
|---|---|
| Loss and median latency per online ISP over the last minute | warden, from mwan3track's per-round files |
| Degraded at ≥ 5 % loss or ≥ 300 ms; recovered at ≤ 2 % and ≤ 200 ms | warden |
| Degraded set passed to `wanpref degraded` | warden |

The only feature that is code rather than config. Without it a device switched to RailWire stays on it through 6–10 % loss (decision 26).

## 9. Usage and shaping (image; counters at runtime)

| Feature | Today |
|---|---|
| vnstat per WAN port, database on flash in `/etc/vnstat` | `vnstat`, `vnstat.conf` `DatabaseDir` |
| Months start on the 21st (Jio's billing day) | `MonthRotate 21` |
| Jio's 1000 GB cap | warden setting |
| cake shaping available, no WAN shaped | `sqm-scripts` installed, `sqm` empty |

`sysupgrade -n` wipes `/etc/vnstat`: copy it off before a flash and back after.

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

### Security

User `warden` (UID 200, no shell), procd `no_new_privs`, respawn; ICMP only through `ping_group_range`; root actions only through `wanpref` behind the ubus ACL; secrets in `/etc/warden/{password,wifi-password}`, mode 0640, group `warden`.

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
| One SSID on both bands, WPA2-PSK, country IN | `wireless` (SSID and key in SOPS) |
| 5 GHz channel 36, VHT80; 2.4 GHz auto, HT20 | `wireless` |
| Bridged to the LAN, `.2` by reservation | `network` |
| No DHCP server, no router adverts | leave dnsmasq and odhcpd out of the image |
| Read-only `warden` login for `hostapd.*` `get_clients` | `rpcd` login (hash in SOPS) and ACL; needs `rpcd` and `uhttpd-mod-ubus` |

The PoE injector is passive 24 V: never cable a PC to its PoE port.

## 12. Operations Ansible provided

| Today | Replacement to plan |
|---|---|
| Rollback if the router doesn't reconnect within 120 s | none automatic: keep the last good image and a `sysupgrade -b` backup; failsafe (reset at boot); serial on er605 |
| `site.yml --check --diff` | diff `files/` against the live `/etc/config` |
| `verify.yml` | a `check.sh` over SSH, covering: a WAN online and traffic on the first online one; usage per WAN; unreserved addresses refused, stale overrides deleted, overrides to a degraded ISP suspended; cake on shaped WANs; DNS only through a running DoH proxy; an ad domain refused and a normal one resolved from the LAN; exempt devices in the bypass set; pending firmware updates |
| owut upgrades with a backup first | new Image Builder release |
| SSH with the homelab key, root password | bake `authorized_keys`, the root hash and dropbear's host keys |

## 13. Image pitfalls

1. Packages' first-boot defaults change baked files (after upgrades they restored odhcpd's sections and `dhcp_default_duid`). Diff `/etc/config` against `files/` after each new image's first boot.
2. `sysupgrade` without `-n` restores the old `/etc/config`, so the image's config never applies; with `-n` the vnstat database and host keys go unless handled.
3. Images contain secrets (Wi-Fi key, MQTT password, rpcd hash, root hash, host keys): never public.
4. eap225 has 16 MiB flash, ~6 MB free: drop LuCI if the image doesn't fit.

## 14. Secrets to export from homelab's SOPS file before deleting it

Into 1Password, by hand: Wi-Fi SSID and password, `dhcp_hosts.*` and `wol.*` MACs and IPs, `mqtt.er605`, `ap_api.password` and `ap_api.hash`, root passwords, the other MQTT users. The rest of the file (Cloudflare token, Tailscale OAuth client, Postgres) too, so nothing is lost with the repo.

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
