# Inventory: what er605 and eap225 do today

Everything the homelab-managed router and access point provide on 2026-12-12 (homelab at 5776322). The rebuild is done when every row has a home. Section 10 is from homelab's configuration of warden; the warden and console repos hold the rest of its behaviour and still need reading.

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
| Rebind protection, exception for `mephisto.iamabhay.fyi` (its records point at tailnet addresses) | drop only if mephisto's apps go |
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

| Part | What |
|---|---|
| Connection | MQTT over TLS to Funnel `mephisto.tail6aa22b.ts.net:8443`; user and topic `er605`; last will `offline` |
| `system` | uptime, memory, load, free space on `/overlay` |
| `wake` | Wake-on-LAN for devil (broadcast `192.168.0.255`), ping for its power state |
| `wan` | per ISP: online, loss, latency, degraded, cycle usage, cap, live rates; device preferences |
| `clients` | LAN devices with link (wired or Wi-Fi from eap225's `hostapd.*` `get_clients`) and ISP; `isp` command through `wanpref` |
| Security | user `warden` (UID 200), procd `no_new_privs`, ICMP only through `ping_group_range`, respawn |

The console on mephisto renders all of it from `meta`, `state` and `meta.commands`. Bus contract: [architecture.md](architecture.md#bus-contract).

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

Into 1Password, by hand: Wi-Fi SSID and password, `dhcp_hosts.*` and `wol.*` MACs and IPs, `mqtt.er605`, `ap_api.password` and `ap_api.hash`, root passwords. The mephisto ones (Cloudflare token, Tailscale OAuth client, Postgres, other MQTT users) too, while mephisto stays.
