# warden behaviour spec

What the Go rewrite must preserve, from warden at 51eeaaf (Python) and the console at 9e9fc36, which depends on it. Source references are `w/` for warden and `c/` for console. Tests in both repos encode the edge cases; this file lists them so the rewrite can be checked against it. [inventory.md §10](inventory.md#10-warden-on-er605-code) has the summary.

Note: homelab's roadmap says er605 runs warden 0.4.0, but the code at 51eeaaf reports 0.5.0. Check `meta.version` on the router before building the parity image.

## Wire format

- JSON is compact (separators `,` and `:`, no spaces); `event` is the first key of an event. Go escapes `<>&` by default: use `SetEscapeHTML(false)` for byte-identical output (the console works either way).
- `status` is plain text: `online`, `offline` or `suspended`.
- Absent values are `null`, not omitted, for: `active`, `name`, `via`, `override`, `pending`, `signal`, and `loss_pct`/`latency_ms` in `wan_recovered`.
- Optional values are omitted, not `null`, for: `used_bytes`, `cap_bytes`, `rx_bps`, `tx_bps`, `loss_pct`, `latency_ms`, `usage_error`, `link`, `band`, `last_seen_s`, `waking_for_s` and the `system` fields.
- Error strings (`error`, `usage_error`, `reason`, `wake_failed.error`, `isp_failed.error`, `failed.error`) are cut to 200 characters.

| Field | Unit |
|---|---|
| `uptime_s`, `boot_time`, `slept_s`, `after_s`, `last_seen_s`, `waking_for_s` | integer seconds, truncated; `boot_time` is epoch seconds (now − uptime) |
| `in_s` | integer seconds, rounded, never below 0 |
| `load` | three numbers, 2 decimals |
| `mem_used_pct`, `used_pct`, `loss_pct` | 1 decimal |
| `latency_ms` | integer (median, truncated) |
| `rx_bps`, `tx_bps` | integer bit/s |
| `used_bytes`, `cap_bytes` | integer bytes; a cap in GB is × 10^9 |
| `signal` | integer dBm |
| `band` | `"5 GHz"` (frequency ≥ 4900 MHz) or `"2.4 GHz"` |

## Agent and bus

- MQTT 3.1.1 over TLS, hostname verified against the system CA store; username = topic id; client id `warden-<user>`; clean session (commands sent while disconnected are lost); keepalive 30 s; reconnect every 2–30 s; QoS 1; up to 100 queued messages. `WARDEN_TOPIC` may override `home/<user>`.
- Will: `status` = `offline`, QoS 1, retained.
- On connect: subscribe to `cmd` (QoS 1), then publish `status` online, `meta`, `state`, all retained.
- `meta`: `kind: "warden"`, `version`, `modules`, `commands` (module order, then `refresh`), plus each module's additions (`wakes`). Published on connect and on `refresh` only.
- `state`: one object with every module's key. Published after any command, poll or timer that changed something, and at least every 30 s counted from the last publish on the monotonic clock (any publish resets it). The tick runs every second.
- `system` and `sensors` don't poll: their values are computed when `state` is built. Every other module polls on its own thread; all module code runs under one lock. A failing poll is logged once per distinct error until a poll succeeds; the agent stays online and the module keeps its last state.
- Stop: `offline` only if the status is still `online` (a suspended or powering-off agent keeps its status); on close, wait up to 3 s for the last publish, only while connected.
- Resume: on the 1 s tick, a wall-clock jump of more than 5 s over the monotonic clock republishes `status` online, emits `resumed{slept_s}` and forces a state publish.

### Commands

- `<command> [args…] [source]`; payload at most 96 bytes; invalid UTF-8 is malformed.
- Leading and trailing whitespace stripped, split on single spaces, empty words dropped (`"  ping  "` is valid); a tab is not a separator.
- Every word matches `^[a-z0-9_.-]{1,31}$`, so case matters (`PING`, `wake Devil` are malformed).
- Each command takes a fixed number of arguments plus an optional source (default `mqtt`); a wrong count is malformed. `refresh` takes none (`refresh a b` is malformed).
- Two modules may not define the same command, or `refresh`: refused at startup.
- Rejections:
  - `{"event":"rejected","reason":"malformed"}` (no `command`)
  - `{"event":"rejected","command":"<c>","reason":"unknown command"}`
  - module rejections add `target` (`unknown target`), `ip` (`invalid ip`, `not a reserved address`) or `isp` (`unknown isp`); `power` adds `"<action> already pending"` and `"nothing pending"`.

## `system`

`kernel`, `uptime_s`, `boot_time`, `load`, `mem_used_pct` (from `MemTotal` and `MemAvailable`), `disks[]` of `{mount, used_pct, size_bytes}` as `df` reports (root-reserved blocks count as neither used nor free). Each field is omitted on its own when its `/proc` source is missing or unparsable; `mem_used_pct` when `MemAvailable` is missing or above `MemTotal`; `disks` when no mount is valid. er605: `WARDEN_DISKS=/overlay`.

## `wake`

- `wake <target>`: UDP magic packet (6 × `ff`, MAC × 16) to the broadcast address, port 9, always sent even if the target looks online. Events `wake_sent{target,source}`, `wake_failed{target,source,error}`.
- Ping: ICMP echo over an unprivileged socket, 1 s timeout; a reply counts only from the target's IP, type 0, same sequence number. Every 5 s, every 1 s while any target is waking. A routing error is unreachable; a refused socket (`ping_group_range`) aborts the whole poll, so no target updates, and is logged.
- Power per target: `unknown` until the first ping; `unknown` → `offline` on the first miss with no event; `online` → `offline` after 3 consecutive misses, emitting `down{target}`; `offline` → `online` emits `up{target}`; `waking` while a wake is pending, whatever ping says.
- After a wake: the first reply emits `up{target,after_s}`, unless the target answered before the wake and never missed since (then nothing); `wake_timeout{target,after_s}` after 180 s, then power returns to the ping state. A new wake restarts the timer.
- State: `targets{name: {power, last_seen_s?, waking_for_s?}}`; `meta.wakes` lists targets in config order.
- A target's name becomes a console card id and merges with the agent of the same id: it must equal that machine's MQTT username (`devil`).

## `wan`

- Links in failover order, `name=mwan3-interface/device` (`bsnl=wan_bsnl/wan1`, `railwire=wan_railwire/lan2`, `jio=wan_jio/lan3`); polled every second.
- Status: mwan3track's `STATUS` per interface; missing file = `down`, empty = `unknown`, other values passed through. `active` = first `online` link or `null`. `wan_up{wan,status}`/`wan_down{wan,status}` only when crossing `online`; none on the first poll. Every link entry always has `degraded`.
- Usage: on the first poll, then every 60 s, `vnstat --json m 1` (10 s timeout) for links with a device, rx + tx of the last month entry. Each successful read replaces the map (a device vnstat doesn't list loses `used_bytes`). On failure the last values stay, `usage_error` is set and `error{reason}` is emitted once per distinct reason. `cap_bytes` for Jio.
- Rates: every 5 s or more, bits over the real elapsed monotonic time from `/sys/class/net/<dev>/statistics/{rx,tx}_bytes`. None in the first window; a counter that went down or can't be read drops that link's rate for the window. A change republishes only if it moves by at least max(100 kbit/s, 10 % of the last published value), or a rate appears or disappears.
- Quality: each `TRACK_<ip>` whose mtime advanced is one sample, stamped with the poll time; `up` with `LATENCY_<ip>` (accepted if 0 ≤ ms < 999999), `down` without; `skipped` and other values ignored. Samples kept while the link is online and evicted at 60 s; at least 20 needed. `loss_pct` and median `latency_ms` republish on a move of 1 point of loss or 20 % of max(previous latency, 1) ms, or when either appears or disappears.
- Degraded at loss ≥ 5 % or latency ≥ 300 ms; recovered at loss ≤ 2 % and latency unknown or ≤ 200 ms (unknown latency alone keeps it degraded). Events `wan_degraded{wan,loss_pct,latency_ms}`, `wan_recovered{wan,loss_pct,latency_ms}`. Too few samples clears it with `wan_recovered` carrying nulls; going offline clears flag and quality with no event.
- Router: `ubus call wanpref degraded '{"isps":[…sorted]}'` on the first poll (even `[]`, which resets the router after a warden restart), on every change and every 60 s; on failure retried after 10 s, `error{reason:"cannot report degraded links: …"}` once per distinct reason.
- `isp <ip> <isp|auto>`: checks in order canonical IPv4 (`192.0.2.07`, `999.1.1.1` refused), known ISP or `auto`, then, only for a real ISP, that the address is reserved (`uci show dhcp`, read on every command; `auto` is allowed for any address so stale overrides can be cleared). Then `ubus call wanpref set '{"ip":…,"isp":…}'` (10 s timeout); `isp_set{ip,isp,source}` or `isp_failed{ip,isp,source,error}`.
- Overrides: `/tmp/wanpref/<ip>` holding an ISP name; no directory = none; files not named by a canonical IPv4 or holding an unknown ISP are ignored, a file vanishing mid-read is skipped. If the directory can't be read, the last set stays and `error` is emitted once until it clears; after a successful `isp` the local copy is patched with the accepted change.
- Route per device (used by `clients`): `override` only for reserved addresses (else `null`); `via` = the override if online and not degraded, else the preference then failover order among online links, else `null`. A preference ignores degradation, as mwan3's `prefer_*` policies do.

## `clients`

- Every 5 s: `ip -4 neigh show` entries in the LAN with `lladdr` and state PERMANENT or REACHABLE (rank 0), DELAY or PROBE (1), STALE (2). One address per MAC: the leased one, then the freshest, then the lowest IP.
- Names: DHCP reservation (a `dhcp` host with both `ip` and `name`), then the lease name from `/tmp/dhcp.leases` (`*` = none). `reserved` true only for reservations. `uci` and `ip neigh` time out after 5 s and yield nothing.
- Wi-Fi from the AP's ubus JSON-RPC: login with the anonymous session (`0` × 32), 3 s timeout; `get_clients` on each `hostapd.*` object in sorted order; MACs lowercased; `signal` `null` if missing or not an integer; one re-login on ubus status 6 or JSON-RPC error −32002. `link` is `wifi` with `band` and `signal`, or `wired`; when the AP can't be reached `link` is omitted for every device. er605: `WARDEN_WIFI_API=http://192.168.0.2/ubus`, user `warden`.
- State `online[]` sorted by IP numerically: `{name, ip, reserved, link?, band?, signal?, via, override}`. `via` and `override` are computed when state is built. Republishes only when the device set changes.
- Events `joined{ip,name}` then `left{ip,name}`, each sorted by IP, none on the first poll; a device that changed address gives both.
- No MAC addresses published.

## `power`, `sensors`, `ups` (a Linux PC)

- `power`: `shutdown`, `reboot`, `suspend`, `cancel`. Runs `systemctl poweroff|reboot|suspend --check-inhibitors=no` after `WARDEN_GRACE_S` (default 10, 0–3600). State `pending`: `null` or `{action, source, in_s}`. Events `pending{action,source,in_s}`, `cancelled{action,source}` (source = who cancelled), `executing{action,source}`, `failed{action,error}` (trimmed output or `exit N`). One action at a time. Before running, `status` becomes `suspended` (suspend) or `offline`, back to `online` on failure or in dry run (`WARDEN_DRY_RUN=1`). A token stops a stale timer firing a newer request.
- `sensors`: `temps{chip:{label:°C}}` from `/sys/class/hwmon/hwmon*` in numeric order, named by `name` (else the directory), duplicates suffixed `-2`, `-3`; `temp<N>_input` in numeric order, labelled by `temp<N>_label` (else `temp<N>`), duplicates suffixed likewise; millidegrees kept between −50000 and 200000, rounded to 0.1 °C; chips with no valid reading omitted.
- `ups`: `upsc name@host[:port]` every 5 s (10 s timeout); better read upsd's protocol directly in Go. `status` from `ups.status`: LB, then OB, then OL, else `unknown`; `flags` raw. `charge_pct`, `load_pct`, `input_v` rounded; `runtime_s` integer; `power_w` = round(load × `ups.realpower.nominal` / 100) only with a rating; `model` from `device.model`, else `ups.model`; non-finite, negative or missing numbers omitted. Publishes on any change except `input_v`, runtime compared by the minute. `{"status":"unknown"}` before the first read. On failure last values stay with `error`; `ups_lost{error}` once, `ups_found` on recovery. `on_battery`, `low_battery`, `on_line` carry `charge_pct` and `runtime_s`; none on the first read or a change to `unknown`; `on_line` only after battery.

## What the console relies on

- **Retain flag.** A retained `state` gets no age; only a live state sets its arrival time, so agents must republish live state periodically. Stale means strictly more than 90 s. A power countdown (`arrival + in_s`) shows only after a live state. Retained events are ignored.
- **A stopped agent's readings are hidden.** While `status` is `offline` or `suspended` the retained state is ignored (facts, meters, temperatures, UPS, links, clients, pending), and so is an offline waker's view of its targets. A device whose status was never seen still shows its state.
- **Waker choice.** Devices sorted by id (`localeCompare`); the first online waker listing the target is used, else Wake is disabled with "`<id>` is offline". Only `online`, `offline` and `waking` from `wake.targets` override an agent's status (`unknown` falls through). A target with no agent of its own gets a `machine` card. Wake is the primary button unless the target is online or waking.
- **Badges:** waking → Waking; suspended → Asleep; offline and wakeable → Off; offline and not wakeable → Offline; answers ping but has `meta` and status ≠ online → Agent down; online → Online; nothing known → Unknown.
- **ISP choice:** only when `reserved` is true, `meta.commands` has `isp` and the device reports links. Options Auto then link names in state order; sends `isp <ip> <isp|auto> console`; selected = `override ?? auto`. Disabled while the router is not online. A degraded link stays selectable but marked. Note `"<override> degraded|<status> → via <via>"` when both are set and differ.
- **Payload checks:** ignores a `meta` without a non-empty string `kind`, a `status` other than the three values, a non-object `state`, an event without a string `event` or with the retain flag, a topic not exactly `home/<id>/<leaf>`. Keeps 20 events per device, shows 5. An empty retained payload clears `meta`, `status` or `state`; a device with all three empty is forgotten.
- **Thresholds:** memory, disk and cap warn at 80, critical at 90; temperature warn at 70 °C, critical at 85 °C, hottest per family (name up to the first `-` or `_`); UPS charge critical below 30, warn below 60; signal bars 4 at ≥ −55, 3 at ≥ −65, 2 at ≥ −75, else 1. Decimal units. A card goes wide with more than 4 clients. The top bar uses the first device by id with links. Uptime ticks from `boot_time`.
- **Connection:** `config.url`, else `wss://<page host>/mqtt`; `config.js` sets `window.CONSOLE = {username, password[, url]}`; client id `console-<8 hex>` per tab; reconnect every 3 s, connect timeout 8 s; subscribes to `home/#` and publishes commands at QoS 1, not retained; MQTT 3.1.1.
- **Static files:** `index.html`, `app.js`, `model.js`, `view.js`, `format.js`, `style.css`, `favicon.svg`, `vendor/mqtt-<version>.min.js` (immutable), plus the generated `config.js`.
