# homelab sources

The OpenWrt and warden files from homelab at 5776322, verbatim, as the starting point for the image's `files/` tree. They are Jinja templates: `{{ … }}` are variables (values at the end), `secrets.*` came from SOPS and are not here.

## `roles/router/templates/network.j2`

````text

config interface 'loopback'
	option device 'lo'
	option proto 'static'
	list ipaddr '127.0.0.1/8'

config globals 'globals'
	option packet_steering '1'

config device
	option name 'br-lan'
	option type 'bridge'
{% for port in lan_ports %}
	list ports '{{ port }}'
{% endfor %}

{% for port in lan_ports %}
config device
	option name '{{ port }}'
	option macaddr '{{ lan_macaddr }}'

{% endfor %}
config interface 'lan'
	option device 'br-lan'
	option proto 'static'
	option ipaddr '{{ lan_address }}'
{% for wan in wans %}

config device
	option name '{{ wan.device }}'
	option macaddr '{{ wan.macaddr }}'

config interface 'wan_{{ wan.name }}'
	option device '{{ wan.device }}'
	option proto 'dhcp'
	option metric '{{ loop.index * 10 }}'
	option peerdns '0'
{% endfor %}
````

## `roles/router/templates/firewall.j2`

````text

config defaults
	option syn_flood '1'
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'REJECT'
	option disable_ipv6 '1'

config zone
	option name 'lan'
	list network 'lan'
	option input 'ACCEPT'
	option output 'ACCEPT'
	option forward 'ACCEPT'

config zone
	option name 'wan'
{% for wan in wans %}
	list network 'wan_{{ wan.name }}'
{% endfor %}
	option input 'REJECT'
	option output 'ACCEPT'
	option forward 'DROP'
	option masq '1'
	option mtu_fix '1'

config forwarding
	option src 'lan'
	option dest 'wan'

config rule
	option name 'Allow-DHCP-Renew'
	option src 'wan'
	option proto 'udp'
	option dest_port '68'
	option target 'ACCEPT'
	option family 'ipv4'

config rule
	option name 'Allow-Ping'
	option src 'wan'
	option proto 'icmp'
	option icmp_type 'echo-request'
	option family 'ipv4'
	option target 'ACCEPT'
````

## `roles/router/templates/dhcp.j2`

````text

config dnsmasq
	option domainneeded '1'
	option boguspriv '1'
	option filterwin2k '0'
	option localise_queries '1'
	option rebind_protection '1'
	option rebind_localhost '1'
{% for name in rebind_domains %}
	list rebind_domain '{{ name }}'
{% endfor %}
	option local '/lan/'
	option domain 'lan'
	option expandhosts '1'
	option nonegcache '0'
	option cachesize '1000'
	option authoritative '1'
	option readethers '1'
	option leasefile '/tmp/dhcp.leases'
	option noresolv '1'
{% for resolver in doh_resolvers %}
	list server '127.0.0.1#{{ resolver.port }}'
{% endfor %}
	list server '/use-application-dns.net/'
	option nonwildcard '1'
	option localservice '1'
	option ednspacket_max '1232'

config dhcp 'lan'
	option interface 'lan'
	option start '100'
	option limit '150'
	option leasetime '12h'
	option dhcpv4 'server'
{% for wan in wans %}

config dhcp 'wan_{{ wan.name }}'
	option interface 'wan_{{ wan.name }}'
	option ignore '1'
{% endfor %}
{% for name, host in dhcp_hosts | dictsort %}

config host
	option name '{{ name }}'
	option mac '{{ host.mac | lower }}'
	option ip '{{ host.ip }}'
{% endfor %}
````

## `roles/router/templates/https-dns-proxy.j2`

````text

config main 'config'
	option dnsmasq_config_update '-'
	option force_dns '0'
	option force_ip_family 'ipv4'
	option heartbeat_domain '-'
	option listen_addr '127.0.0.1'
	option user 'nobody'
	option group 'nogroup'
{% for resolver in doh_resolvers %}

config https-dns-proxy
	option resolver_url '{{ resolver.url }}'
	option bootstrap_dns '{{ resolver.bootstrap | join(',') }}'
	option listen_port '{{ resolver.port }}'
{% endfor %}
````

## `roles/router/templates/adblock.j2`

````text

config adblock 'global'
	option adb_enabled '1'
	option adb_dns 'dnsmasq'
	option adb_fetchcmd 'uclient-fetch'
{% for wan in wans %}
	list adb_trigger 'wan_{{ wan.name }}'
{% endfor %}
	list adb_feed 'hagezi'
	list adb_hag_feed 'wildcard/{{ router_adblock_hagezi }}-onlydomains.txt'
	option adb_nftbridge '1'
	option adb_bridgednsv4 '{{ dns_servers[0] }}'
{% if router_adblock_exempt %}
	option adb_nftallow '1'
	option adb_allowdnsv4 '{{ dns_servers[0] }}'
{% for name in router_adblock_exempt %}
	list adb_nftmacallow '{{ dhcp_hosts[name].mac | lower }}'
{% endfor %}
{% endif %}
````

## `roles/router/templates/adblock.allowlist.j2`

````text
{% for domain in router_adblock_allowlist %}
{{ domain }}
{% endfor %}
````

## `roles/router/templates/crontab.j2`

````sh
# Refreshes the blocklist feeds; start and restart only reuse the copies in RAM.
30 4 * * * /etc/init.d/adblock reload
````

## `roles/router/templates/mwan3.j2`

````text

config globals 'globals'
	option mmx_mask '0x3F00'
{% for wan in wans %}

config interface 'wan_{{ wan.name }}'
	option enabled '1'
	option family 'ipv4'
{% for ip in track_ips %}
	list track_ip '{{ ip }}'
{% endfor %}
	option reliability '1'
	option count '1'
	option timeout '1'
	option interval '{{ wan.interval }}'
	option down '3'
	option up '5'
	# Quality mode only to record each round's latency for warden (LATENCY_<ip>); with one ping per round and
	# both latency limits at the 1 s timeout, a reply is still up and a timeout still down.
	option check_quality '1'
	option failure_latency '1000'
	option recovery_latency '1000'
{% if loop.first %}
	list flush_conntrack 'disconnected'
{% endif %}
{% for position in range(1, wans | length + 1) %}

config member 'wan_{{ wan.name }}_m{{ position }}'
	option interface 'wan_{{ wan.name }}'
	option metric '{{ position }}'
	option weight '1'
{% endfor %}
{% endfor %}

config policy 'failover'
{% for wan in wans %}
	list use_member 'wan_{{ wan.name }}_m{{ loop.index }}'
{% endfor %}
	option last_resort 'unreachable'
{% for primary in (wan_preferences | default({})).values() | unique | sort %}
{% set order = [primary] + (wans | map(attribute='name') | reject('eq', primary) | list) %}

config policy 'prefer_{{ primary }}'
{% for name in order %}
	list use_member 'wan_{{ name }}_m{{ loop.index }}'
{% endfor %}
	option last_resort 'unreachable'
{% endfor %}
{% for device, primary in wan_preferences | default({}) | dictsort %}

config rule 'device_{{ device | replace('-', '_') }}'
	option src_ip '{{ dhcp_hosts[device].ip }}'
	option family 'ipv4'
	option use_policy 'prefer_{{ primary }}'
{% endfor %}

config rule 'default'
	option dest_ip '0.0.0.0/0'
	option family 'ipv4'
	option use_policy 'failover'
````

## `roles/router/templates/mwan3.user.j2`

````sh
# mwan3 runs this on every interface event; ISP overrides follow the links' state.
/usr/libexec/wanpref-sync
````

## `roles/router/templates/sqm.j2`

````text
{% for wan in wans if wan.sqm is defined %}
config queue '{{ wan.name }}'
	option enabled '1'
	option interface '{{ wan.device }}'
	option download '{{ wan.sqm.down }}'
	option upload '{{ wan.sqm.up }}'
	option qdisc 'cake'
	option script 'piece_of_cake.qos'
	option linklayer 'ethernet'
	option overhead '44'
	option tcMPU '84'
{% if not loop.last %}

{% endif %}
{% endfor %}
````

## `roles/router/templates/vnstat.j2`

````text

config vnstat
{% for wan in wans %}
	list interface '{{ wan.device }}'
{% endfor %}
````

## `roles/router/templates/system.j2`

````text

config system
	option hostname '{{ inventory_hostname }}'
	option timezone 'IST-5:30'
	option zonename 'Asia/Kolkata'
	option ttylogin '0'
	option log_size '128'
	option urandom_seed '0'
	option compat_version '1.2'

config timeserver 'ntp'
	option enabled '1'
	option enable_server '0'
	list server '0.openwrt.pool.ntp.org'
	list server '1.openwrt.pool.ntp.org'
	list server '2.openwrt.pool.ntp.org'
	list server '3.openwrt.pool.ntp.org'
````

## `roles/router/templates/wanpref.j2`

````sh
#!/bin/sh
# rpcd exec plugin, run as root. Only the warden user may call it (/usr/share/acl.d/warden.json).
# `ubus call wanpref set '{"ip":"…","isp":"<isp>|auto"}'` routes one LAN device through one ISP. Only DHCP
# reservations can be routed (an override follows the address, which another device could lease next); auto is
# allowed for any LAN address.
# `ubus call wanpref degraded '{"isps":[…]}'` records the ISPs warden measures as degraded (lossy or slow while
# tracked online); overrides to them are suspended until they recover. A wrong list can only send devices back
# to their automatic order.

. /usr/share/libubox/jshn.sh

# rpcd runs plugins with umask 077; warden reads the overrides unprivileged.
umask 022

fail() {
	json_init
	json_add_string error "$1"
	json_dump
	exit 0
}

case "$1" in
list)
	echo '{ "set": { "ip": "str", "isp": "str" }, "degraded": { "isps": "array" } }'
	;;
call)
	read -r input
	json_load "$input" || fail "invalid JSON"
	if [ "$2" = degraded ]; then
		json_select isps || fail "isps must be a list"
		json_get_keys keys
		list=""
		for key in $keys; do
			json_get_var isp "$key"
			case "$isp" in
{% for wan in wans %}
			{{ wan.name }}) ;;
{% endfor %}
			*) fail "unknown isp" ;;
			esac
			list="$list$isp
"
		done
		json_select ..
		printf %s "$list" > /tmp/wanpref-degraded
		/usr/libexec/wanpref-sync
		json_init
		json_add_array isps
		for isp in $list; do json_add_string "" "$isp"; done
		json_close_array
		json_dump
		exit 0
	fi
	[ "$2" = set ] || fail "unknown method"
	json_get_var ip ip
	json_get_var isp isp
	prefix="{{ (lan_address | split('.'))[:3] | join('.') }}."
	octet=${ip#"$prefix"}
	case "$octet" in
	"$ip"|''|0*|*[!0-9]*) fail "not a LAN address" ;;
	esac
	[ "$octet" -ge 1 ] && [ "$octet" -le 254 ] || fail "not a LAN address"
	[ "$isp" = auto ] || /usr/libexec/wanpref-sync reserved "$ip" || fail "not a reserved address"
	case "$isp" in
	auto) rm -f "/tmp/wanpref/$ip" ;;
{% for wan in wans %}
	{{ wan.name }}) mkdir -p /tmp/wanpref && echo {{ wan.name }} > "/tmp/wanpref/$ip" && chmod 644 "/tmp/wanpref/$ip" ;;
{% endfor %}
	*) fail "unknown isp" ;;
	esac
	/usr/libexec/wanpref-sync
	json_init
	json_add_string ip "$ip"
	json_add_string isp "$isp"
	json_dump
	;;
esac
````

## `roles/router/templates/wanpref-sync.j2`

````sh
#!/bin/sh
# Rebuilds the per-device ISP override rules from /tmp/wanpref/<ip> (contents: an ISP name).
# An override applies only while its ISP is tracked online and not listed in /tmp/wanpref-degraded (written by
# `wanpref degraded`); one whose address is no longer a DHCP reservation is deleted, since the next device leasing
# that address would inherit it. A device whose route changed loses its tracked connections, so it moves at once.
# `wanpref-sync reserved <ip>` only tells whether ip is a reservation.
# mwan3 deletes rules in its 1000-3999 range when it stops, so this runs on every mwan3 interface event.

PRIORITY=1500
APPLIED=/tmp/wanpref-applied

reserved() {
	uci -q show dhcp | grep "^dhcp\.@host\[[0-9]*\]\.ip=" | cut -d= -f2 | grep -qxF "'$1'"
}

if [ "$1" = reserved ]; then
	reserved "$2"
	exit
fi

table() {
	case "$1" in
{% for wan in wans %}
	{{ wan.name }}) echo {{ loop.index }} ;;
{% endfor %}
	esac
}

# warden reads the overrides unprivileged; older helpers created them root-only.
if [ -d /tmp/wanpref ]; then
	chmod 755 /tmp/wanpref
	chmod 644 /tmp/wanpref/* 2>/dev/null
fi

while ip rule del priority "$PRIORITY" 2>/dev/null; do :; done

applied=""
for file in /tmp/wanpref/*; do
	[ -f "$file" ] || continue
	isp=$(cat "$file")
	id=$(table "$isp")
	[ -n "$id" ] || continue
	ip=${file##*/}
	reserved "$ip" || { rm -f "$file"; continue; }
	[ "$(cat "/var/run/mwan3track/wan_$isp/STATUS" 2>/dev/null)" = online ] || continue
	grep -qxF "$isp" /tmp/wanpref-degraded 2>/dev/null && continue
	ip rule add from "$ip" lookup "$id" priority "$PRIORITY"
	applied="$applied$ip $isp
"
done

# Devices that gained, lost or changed an applied override.
before=$(cat "$APPLIED" 2>/dev/null)
printf %s "$applied" > "$APPLIED"
printf '%s\n%s\n' "$before" "$applied" | grep . | sort | uniq -u | cut -d' ' -f1 | sort -u | while read -r ip; do
	conntrack -D -s "$ip" >/dev/null 2>&1
	conntrack -D -d "$ip" >/dev/null 2>&1
done
# conntrack exits 1 when a device had no connections to drop.
exit 0
````

## `roles/router/templates/warden-acl.json.j2`

````json
{
	"user": "warden",
	"access": {
		"wanpref": {
			"methods": [ "set", "degraded" ]
		}
	}
}
````

## `roles/router/templates/upgrade-keep.j2`

````text
# Files sysupgrade keeps besides /etc/config and package conffiles; this list keeps itself.
/lib/upgrade/keep.d/homelab-router
/etc/vnstat/
/etc/crontabs/root
{% for f in router_scripts %}
{{ f.path }}
{% endfor %}
````

## `roles/router/templates/upgrade-init.j2`

````sh
# First boot of an owut-built image (upgrade.yml): services the router role keeps off.
{% for s in router_services_off %}
[ -x /etc/init.d/{{ s }} ] && /etc/init.d/{{ s }} disable
{% endfor %}
exit 0
````

## `roles/ap/templates/network.j2`

````text

config interface 'loopback'
	option device 'lo'
	option proto 'static'
	list ipaddr '127.0.0.1/8'

config device
	option name 'br-lan'
	option type 'bridge'
	list ports 'eth0'

config interface 'lan'
	option device 'br-lan'
	option proto 'dhcp'
````

## `roles/ap/templates/wireless.j2`

````text
{% set ssid = secrets.wifi.ssid | replace("'", "'\\''") %}
{% set key = secrets.wifi.password | replace("'", "'\\''") %}

config wifi-device 'radio0'
	option type 'mac80211'
	option path 'pci0000:00/0000:00:00.0'
	option band '5g'
	option channel '36'
	option htmode 'VHT80'
	option country 'IN'

config wifi-iface 'home_5g'
	option device 'radio0'
	option network 'lan'
	option mode 'ap'
	option ssid '{{ ssid }}'
	option encryption 'psk2'
	option key '{{ key }}'

config wifi-device 'radio1'
	option type 'mac80211'
	option path 'platform/ahb/18100000.wmac'
	option band '2g'
	option channel 'auto'
	option htmode 'HT20'
	option country 'IN'

config wifi-iface 'home_2g'
	option device 'radio1'
	option network 'lan'
	option mode 'ap'
	option ssid '{{ ssid }}'
	option encryption 'psk2'
	option key '{{ key }}'
````

## `roles/ap/templates/rpcd.j2`

````text

config rpcd
	option socket /var/run/ubus/ubus.sock
	option timeout 30

config login
	option username 'root'
	option password '$p$root'
	list read '*'
	list write '*'

config login
	option username 'warden'
	option password '{{ secrets.ap_api.hash }}'
	list read 'warden'
````

## `roles/ap/templates/rpcd-acl.json.j2`

````json
{
	"warden": {
		"description": "er605's warden: Wi-Fi client list only",
		"read": {
			"ubus": {
				"hostapd.*": [ "get_clients" ]
			}
		}
	}
}
````

## `roles/ap/templates/system.j2`

````text

config system
	option hostname '{{ inventory_hostname }}'
	option timezone 'IST-5:30'
	option zonename 'Asia/Kolkata'
	option ttylogin '0'
	option log_size '128'
	option urandom_seed '0'

config timeserver 'ntp'
	option enabled '1'
	option enable_server '0'
	list server '0.openwrt.pool.ntp.org'
	list server '1.openwrt.pool.ntp.org'
	list server '2.openwrt.pool.ntp.org'
	list server '3.openwrt.pool.ntp.org'
````

## `roles/ap/templates/upgrade-keep.j2`

````text
# Files sysupgrade keeps besides /etc/config and package conffiles; this list keeps itself.
{% for f in ap_files if not f.path.startswith('/etc/config/') and not f.path.startswith('/etc/owut.d/') %}
{{ f.path }}
{% endfor %}
````

## `roles/ap/templates/upgrade-init.j2`

````sh
# First boot of an owut-built image (upgrade.yml): services the ap role keeps off.
{% for s in ap_services_off %}
[ -x /etc/init.d/{{ s }} ] && /etc/init.d/{{ s }} disable
{% endfor %}
exit 0
````

## `roles/warden/templates/warden.init.j2`

````sh
#!/bin/sh /etc/rc.common

START=99
USE_PROCD=1

start_service() {
	procd_open_instance
	procd_set_param command /usr/bin/python3 -m warden
	procd_set_param env PYTHONPATH=/opt/warden PYTHONDONTWRITEBYTECODE=1 $(grep '^WARDEN_' /etc/warden/env)
	procd_set_param user warden
	procd_set_param group warden
	procd_set_param no_new_privs 1
	procd_set_param respawn 3600 5 0
	procd_set_param stderr 1
	procd_close_instance
}
````

## `roles/warden/templates/env.j2`

````text
WARDEN_MQTT_HOST={{ mqtt.funnel_host }}
WARDEN_MQTT_PORT={{ mqtt.funnel_port }}
WARDEN_MQTT_USER={{ inventory_hostname }}
WARDEN_MQTT_PASSWORD_FILE=/etc/warden/password
WARDEN_TOPIC={{ topic_root }}/{{ inventory_hostname }}
WARDEN_MODULES={{ warden_modules | join(',') }}
WARDEN_GRACE_S={{ warden_grace_s | default(10) }}
{% if warden_disks is defined %}
WARDEN_DISKS={{ warden_disks | join(',') }}
{% endif %}
{% if 'wake' in warden_modules %}
WARDEN_WAKE_TARGETS={% for name in warden_wakes %}{{ name }}={{ secrets.wol[name].mac }}@{{ secrets.wol[name].ip }}{{ '' if loop.last else ',' }}{% endfor %}

WARDEN_WAKE_BROADCAST={{ lan_broadcast }}
{% endif %}
{% if 'wan' in warden_modules %}
WARDEN_WANS={% for wan in wans %}{{ wan.name }}=wan_{{ wan.name }}/{{ wan.device }}{{ '' if loop.last else ',' }}{% endfor %}

WARDEN_WAN_CAPS={{ wans | selectattr('cap_gb', 'defined') | map(attribute='name') | zip(wans | selectattr('cap_gb', 'defined') | map(attribute='cap_gb')) | map('join', '=') | join(',') }}
WARDEN_WAN_PREFERENCES={% for device, isp in (wan_preferences | default({})) | dictsort %}{{ dhcp_hosts[device].ip }}={{ isp }}{{ '' if loop.last else ',' }}{% endfor %}

{% endif %}
{% if 'clients' in warden_modules %}
WARDEN_LAN={{ lan_cidr }}
{% if warden_wifi_api is defined %}
WARDEN_WIFI_API={{ warden_wifi_api }}
WARDEN_WIFI_USER=warden
WARDEN_WIFI_PASSWORD_FILE=/etc/warden/wifi-password
{% endif %}
{% endif %}
````

## `roles/warden/templates/upgrade-keep.j2`

````text
# Files sysupgrade keeps besides /etc/config and package conffiles; this list keeps itself.
/lib/upgrade/keep.d/warden
/opt/warden/
/etc/warden/
/etc/init.d/warden
/etc/rc.d/S*warden
/etc/sysctl.d/90-warden.conf
````

## `roles/warden/tasks/prereqs.yml`

````yaml
# OpenWrt has no useradd; procd drops to this user when starting the service. The wake module pings over
# unprivileged ICMP sockets, allowed only for groups in net.ipv4.ping_group_range.
- name: Runtime dependency, service user and ping permission
  ansible.builtin.raw: |
    check={{ ansible_check_mode | int }}
    range='{{ warden_uid }} {{ warden_uid }}'
    ensure() {
      grep -qxF "$3" "$1" 2>/dev/null && return
      echo "$1"
      [ "$check" = 1 ] && return
      touch "$1" && sed -i "/$2/d" "$1" && echo "$3" >> "$1" || exit 1
    }
    if [ ! -e /usr/lib/python3.13/site-packages/paho/mqtt/client.pyc ]; then
      echo python3-paho-mqtt
      [ "$check" = 1 ] || apk add python3-paho-mqtt >/dev/null || exit 1
    fi
    ensure /etc/group '^warden:' 'warden:x:{{ warden_uid }}:'
    ensure /etc/passwd '^warden:' 'warden:x:{{ warden_uid }}:{{ warden_uid }}:warden:/var/empty:/bin/false'
    ensure /etc/shadow '^warden:' 'warden:*:0:0:99999:7:::'
    ensure /etc/sysctl.d/90-warden.conf '^net\.ipv4\.ping_group_range=' "net.ipv4.ping_group_range=$range"
    set -- $(sysctl -n net.ipv4.ping_group_range)
    if [ "$*" != "$range" ]; then
      echo ping_group_range
      [ "$check" = 1 ] || sysctl -w "net.ipv4.ping_group_range=$range" >/dev/null || exit 1
    fi
  register: warden_prereqs
  changed_when: warden_prereqs.stdout | trim | length > 0
  check_mode: false
````

## `host_vars/er605.yml`

````yaml
# Ordered failover: first entry is primary. MACs are the stock firmware's per-port WAN MACs. `sqm` shapes a link
# with cake at these rates (kbit/s, ~90 % of measured); a link without it is not shaped.
wans:
  - {name: bsnl, device: wan1, macaddr: "98:03:8e:71:9d:ba", interval: 1}
  - {name: railwire, device: lan2, macaddr: "98:03:8e:71:9d:bb", interval: 1}
  - {name: jio, device: lan3, macaddr: "98:03:8e:71:9d:bc", interval: 1, cap_gb: 1000}
lan_ports: [lan4, lan5]
lan_macaddr: "98:03:8e:71:9d:b9"
lan_address: 192.168.0.1/24
# Jio's billing cycle restarts on the 21st; usage counters roll over then.
router_cycle_day: 21
# Upstream DNS, over HTTPS so the ISPs neither see nor rewrite lookups. Each resolver gets a local
# https-dns-proxy instance on its port; bootstrap addresses resolve the resolver's own name at start.
doh_resolvers:
  - {url: "https://cloudflare-dns.com/dns-query", bootstrap: [1.1.1.1, 1.0.0.1], port: 5053}
  - {url: "https://dns.google/dns-query", bootstrap: [8.8.8.8, 8.8.4.4], port: 5054}
# Plain DNS for adblock: the bridge while dnsmasq restarts and the exempt devices.
dns_servers: [1.1.1.1]
track_ips: [1.1.1.1, 8.8.8.8, 9.9.9.9]
# Names whose public records point at tailnet addresses; dnsmasq's rebind protection drops them otherwise.
rebind_domains: ["mephisto.{{ domain }}"]
# A reservation with no device, outside the DHCP pool: verify.yml switches its ISP to test the switch end to end.
wanpref_probe: {mac: "02:00:00:00:00:fe", ip: 192.168.0.254}
dhcp_hosts: "{{ secrets.wol | combine(secrets.dhcp_hosts, {'wanpref-probe': wanpref_probe}) }}"
# Devices whose traffic prefers another ISP; the rest of `wans` stays as fallback in order. Keys are dhcp_hosts names.
wan_preferences:
  jio-stb: jio
# DNS ad blocking for the LAN. Exempt devices (dhcp_hosts names) get unfiltered plain DNS; the Jio box is the first
# candidate if its apps break, since they call Jio ad and analytics domains the list blocks. Allowlisted domains are
# never blocked.
router_adblock_exempt: []
router_adblock_allowlist: []

warden_uid: 200
warden_modules: [system, wake, wan, clients]
warden_disks: [/overlay]
warden_wakes: [devil]
warden_wifi_api: http://192.168.0.2/ubus
````

## `roles/router/defaults/main.yml`

````yaml
router_rollback_after: 120
router_cycle_day: 1
router_adblock_hagezi: pro
router_adblock_exempt: []
router_adblock_allowlist: []
````

## `roles/router/vars/main.yml`

````yaml
router_configs: [system, network, dhcp, firewall, mwan3, vnstat, sqm, https-dns-proxy]
router_scripts:
  - {src: wanpref-sync.j2, path: /usr/libexec/wanpref-sync, mode: "0755"}
  - {src: wanpref.j2, path: /usr/libexec/rpcd/wanpref, mode: "0755"}
  - {src: mwan3.user.j2, path: /etc/mwan3.user, mode: "0755"}
  - {src: warden-acl.json.j2, path: /usr/share/acl.d/warden.json, mode: "0644"}
# DNS ad blocking (adblock package) and the cron job that refreshes its feeds.
router_adblock_files:
  - {src: adblock.j2, path: /etc/config/adblock, mode: "0644"}
  - {src: adblock.allowlist.j2, path: /etc/adblock/adblock.allowlist, mode: "0644"}
  - {src: crontab.j2, path: /etc/crontabs/root, mode: "0600"}
# Read by sysupgrade and by owut (upgrade.yml), so an upgrade keeps the files above and the services stay off.
router_upgrade_files:
  - {src: upgrade-keep.j2, path: /lib/upgrade/keep.d/homelab-router, mode: "0644"}
  - {src: upgrade-init.j2, path: /etc/owut.d/homelab-init.sh, mode: "0644"}
router_services_off: [odhcpd]
# On OpenWrt /var is RAM: the usage database lives on flash so cycle totals survive reboots. vnstatd does not
# create its database directory.
router_files: >-
  {{ [{'path': '/etc/vnstat', 'mode': '0755', 'dir': true},
      {'path': '/usr/libexec/rpcd', 'mode': '0755', 'dir': true},
      {'path': '/etc/vnstat.conf', 'mode': '0644'}]
     + router_configs | map('regex_replace', '^', '/etc/config/') | map('community.general.dict_kv', 'path')
       | map('combine', {'mode': '0644'}) | list
     + (router_scripts + router_adblock_files + router_upgrade_files)
       | map('ansible.utils.remove_keys', target=['src']) | list }}
````

## `roles/router/tasks/apply.yml`

````yaml
# reload_config restarts the network under this SSH session, so it and the rollback
# timer run detached. If Ansible cannot reach the router again and confirm within
# router_rollback_after seconds, the router restores the snapshot taken before templating.
- name: Clear previous confirmation
  ansible.builtin.file:
    path: /tmp/config.confirmed
    state: absent

- name: Arm rollback
  ansible.builtin.shell: |
    sleep {{ router_rollback_after }}
    [ -f /tmp/config.confirmed ] && exit 0
    cp -a /tmp/config.rollback/. /etc/config/
    /etc/init.d/mwan3 stop
    reload_config
  async: "{{ router_rollback_after + 60 }}"
  poll: 0
  changed_when: false

- name: Reload config
  ansible.builtin.shell: >-
    sleep 2 && reload_config && /etc/init.d/system reload && /etc/init.d/mwan3 restart && /etc/init.d/sqm restart
  async: 60
  poll: 0
  changed_when: true

- name: Reconnect after the network restart
  ansible.builtin.wait_for_connection:
    delay: 15
    timeout: 60

- name: Confirm config
  ansible.builtin.file:
    path: /tmp/config.confirmed
    state: touch
    mode: "0600"
  changed_when: false
````

## `roles/ap/defaults/main.yml`

````yaml
ap_files:
  - {path: /etc/config/system, template: system.j2}
  - {path: /etc/config/network, template: network.j2}
  - {path: /etc/config/wireless, template: wireless.j2}
  - {path: /etc/config/rpcd, template: rpcd.j2}
  - {path: /usr/share/rpcd/acl.d/warden.json, template: rpcd-acl.json.j2}
  # Read by sysupgrade and by owut (upgrade.yml), so an upgrade keeps the files above and the services stay off.
  - {path: /lib/upgrade/keep.d/homelab-ap, template: upgrade-keep.j2}
  - {path: /etc/owut.d/homelab-init.sh, template: upgrade-init.j2}
# er605 is the LAN's only DHCP server.
ap_services_off: [dnsmasq, odhcpd]
````

## `group_vars/all/main.yml`

````yaml
domain: iamabhay.fyi
lan_cidr: 192.168.0.0/24
lan_broadcast: 192.168.0.255
tailnet_cidr: 100.64.0.0/10
topic_root: home

mqtt:
  port: 1883
  ws_port: 9001
  funnel_port: 8443
  funnel_host: mephisto.tail6aa22b.ts.net
  devices: [er605, probe]
  ui: [console]

images:
  mosquitto: docker.io/library/eclipse-mosquitto:2.1.4-alpine
  caddy: docker.io/library/caddy:2.11.9
  caddy_builder: docker.io/library/caddy:2.11.9-builder
  caddy_dns_cloudflare: github.com/caddy-dns/cloudflare@v0.2.4
  lego: docker.io/goacme/lego:v5.7.0
  postgres: docker.io/library/postgres:18.7-trixie
  miniflux: docker.io/miniflux/miniflux:2.3.5-distroless

postgres:
  port: 5432
  max_connections: 100
  shared_buffers: 1GB
  apps:
    miniflux: {conn_limit: 25}

miniflux:
  port: 8080
  admin: admin
  batch_size: 200  # feeds refreshed per hourly poll; above the feed count, so every feed is checked hourly

warden:
  repo: "{{ lookup('env', 'HOME') }}/Projects/warden"

console:
  repo: "{{ lookup('env', 'HOME') }}/Projects/console"
````


# Tasks, handlers and checks

How homelab applied and verified the files above: the package list, service states, apply sequences and every check `verify.yml` ran.

## `roles/router/tasks/main.yml`

````yaml
# Runs even in check mode. Only applying config and handlers use Python modules; the rest is raw
# (each Python module costs ~9 s here). Reinstalled after each OpenWrt upgrade.
- name: Install Python
  ansible.builtin.raw: command -v python3 >/dev/null || { apk update && apk add python3; }
  register: router_python
  changed_when: "'OK:' in router_python.stdout"
  check_mode: false

- name: Install packages
  ansible.builtin.raw: |
    for p in mwan3:/usr/sbin/mwan3 vnstat2:/usr/sbin/vnstatd conntrack:/usr/sbin/conntrack \
      sqm-scripts:/usr/lib/sqm/run.sh adblock:/usr/bin/adblock.sh \
      https-dns-proxy:/usr/sbin/https-dns-proxy; do
      [ -e "${p#*:}" ] && continue
      echo "${p%%:*}"
      {{ ':' if ansible_check_mode else 'apk add "${p%%:*}" >/dev/null || exit 1' }}
    done
  register: router_packages
  changed_when: router_packages.stdout | trim | length > 0
  check_mode: false

- name: Read managed files
  ansible.builtin.include_role:
    name: mirror
    tasks_from: pull
  vars:
    mirror_entries: "{{ router_files }}"

- name: Write config
  ansible.builtin.template:
    src: "{{ item }}.j2"
    dest: "{{ mirror_copy.work }}/etc/config/{{ item }}"
    mode: "0644"
  loop: "{{ router_configs }}"
  delegate_to: localhost
  notify: Apply router config

- name: Usage counter settings
  ansible.builtin.lineinfile:
    path: "{{ mirror_copy.work }}/etc/vnstat.conf"
    regexp: "^;?{{ item.key }} "
    line: "{{ item.key }} {{ item.value }}"
  loop:
    - {key: DatabaseDir, value: '"/etc/vnstat"'}
    - {key: MonthRotate, value: "{{ router_cycle_day }}"}
  loop_control:
    label: "{{ item.key }}"
  delegate_to: localhost
  when: not (ansible_check_mode and router_packages is changed)
  notify: Restart vnstat

- name: ISP override helper
  ansible.builtin.template:
    src: "{{ item.src }}"
    dest: "{{ mirror_copy.work }}{{ item.path }}"
    mode: "{{ item.mode }}"
  loop: "{{ router_scripts }}"
  loop_control:
    label: "{{ item.path }}"
  delegate_to: localhost
  notify:
    - Reload ubus services
    - Sync ISP overrides

- name: Ad blocking
  ansible.builtin.template:
    src: "{{ item.src }}"
    dest: "{{ mirror_copy.work }}{{ item.path }}"
    mode: "{{ item.mode }}"
  loop: "{{ router_adblock_files }}"
  loop_control:
    label: "{{ item.path }}"
  delegate_to: localhost
  notify: Restart adblock

- name: Upgrade keep list and first-boot script
  ansible.builtin.template:
    src: "{{ item.src }}"
    dest: "{{ mirror_copy.work }}{{ item.path }}"
    mode: "{{ item.mode }}"
  loop: "{{ router_upgrade_files }}"
  loop_control:
    label: "{{ item.path }}"
  delegate_to: localhost

- name: Snapshot config for rollback
  ansible.builtin.raw: mkdir -p /tmp/config.rollback && cp -a /etc/config/. /tmp/config.rollback/
  changed_when: false

- name: Write managed files
  ansible.builtin.include_role:
    name: mirror
    tasks_from: push

# Converges after a run that failed between writing and applying: reload_config records the applied state of each
# config in /var/run/config.md5, so anything that differs from it is still waiting to be applied.
- name: Find config written but not applied
  ansible.builtin.raw: |
    for f in {{ router_configs | join(' ') }}; do
      applied=$(grep " /var/run/config.check/$f$" /var/run/config.md5 | cut -d' ' -f1)
      current=$(uci show "$f" 2>/dev/null | md5sum | cut -d' ' -f1)
      [ "$applied" = "$current" ] || echo "$f"
    done
  register: router_pending
  changed_when: router_pending.stdout | trim | length > 0
  check_mode: false
  notify: Apply router config

- name: Service state
  ansible.builtin.raw: |
    check={{ ansible_check_mode | int }}
    # enabled: started by hotplug, reload and interface triggers rather than kept running (sqm has no procd
    # instance; the adblock instance exits once the blocklist is loaded).
    want() {
      if [ "$2" != off ]; then
        /etc/init.d/$1 enabled || { echo "$1 enable"; [ "$check" = 1 ] || /etc/init.d/$1 enable; }
        [ "$2" = enabled ] && return 0
        /etc/init.d/$1 running || { echo "$1 start"; [ "$check" = 1 ] || /etc/init.d/$1 start; }
      else
        /etc/init.d/$1 enabled && { echo "$1 disable"; [ "$check" = 1 ] || /etc/init.d/$1 disable; }
        /etc/init.d/$1 running && { echo "$1 stop"; [ "$check" = 1 ] || /etc/init.d/$1 stop; }
      fi
      return 0
    }
    {% for s in router_services_off %}
    want {{ s }} off
    {% endfor %}
    want mwan3 on
    want https-dns-proxy on
    want sqm enabled
    want cron on
    want adblock enabled
  register: router_services
  changed_when: router_services.stdout | trim | length > 0
  check_mode: false
  when: not (ansible_check_mode and router_packages is changed)
````

## `roles/router/handlers/main.yml`

````yaml
- name: Apply router config
  ansible.builtin.include_tasks: apply.yml

- name: Restart vnstat
  ansible.builtin.raw: /etc/init.d/vnstat restart
  changed_when: true

# rpcd discovers exec plugins at start; ubusd reads ACL files on SIGHUP.
- name: Reload ubus services
  ansible.builtin.raw: /etc/init.d/rpcd restart && kill -HUP "$(pidof ubusd)"
  changed_when: true

- name: Sync ISP overrides
  ansible.builtin.raw: /usr/libexec/wanpref-sync
  changed_when: true

# restart rebuilds the blocklist from the feed copies in RAM and reloads the exemptions; only reload downloads.
# The init script refuses while a run is in progress (the package starts one on install, cron and WAN events too).
- name: Restart adblock
  ansible.builtin.raw: |
    for _ in $(seq 60); do /etc/init.d/adblock running || break; sleep 5; done
    /etc/init.d/adblock restart
  changed_when: true
````

## `roles/ap/tasks/main.yml`

````yaml
# OpenWrt has no room for Python on this AP, so every task is raw or runs on the controller.
- name: Read config files
  ansible.builtin.raw: cat {{ item.path }} 2>/dev/null || true
  loop: "{{ ap_files }}"
  loop_control:
    label: "{{ item.path }}"
  register: ap_current
  changed_when: false
  check_mode: false
  no_log: true

- name: Compare with templates
  ansible.utils.fact_diff:
    before: "{{ current | regex_replace(key_line, masked) }}"
    after: "{{ wanted | regex_replace(key_line, masked) }}"
  vars:
    current: "{{ ap_current.results[index].stdout_lines | join('\n') | trim }}"
    wanted: "{{ lookup('template', item.template) | trim }}"
    key_line: "(?m)^(\\s*option (?:key|password|ssid) ).*$"
    masked: "\\1<secret>"
  changed_when: current != wanted
  loop: "{{ ap_files }}"
  loop_control:
    label: "{{ item.path }}"
    index_var: index
  register: ap_diff

- name: Write config files
  ansible.builtin.raw: |
    cat > {{ item.item.path }} <<'EOF'
    {{ lookup('template', item.item.template) | trim }}
    EOF
  when: item.changed and not ansible_check_mode
  changed_when: true
  loop: "{{ ap_diff.results }}"
  loop_control:
    label: "{{ item.item.path }}"
  no_log: true
  notify: Reload OpenWrt config

# In check mode the loop only lists what it would disable.
- name: Disable DHCP and router advertisements
  ansible.builtin.raw: |
    for s in {{ ap_services_off | join(' ') }}; do
      /etc/init.d/$s enabled || continue
      {{ 'true' if ansible_check_mode else '/etc/init.d/$s disable && /etc/init.d/$s stop' }}
      echo "disabled $s"
    done
  check_mode: false
  register: ap_services
  changed_when: "'disabled' in ap_services.stdout"
````

## `roles/ap/handlers/main.yml`

````yaml
# rpcd re-reads its logins and ACL files on reload.
- name: Reload OpenWrt config
  ansible.builtin.raw: reload_config && /etc/init.d/rpcd reload
  changed_when: true
````

## `roles/warden/tasks/main.yml`

````yaml
- name: Runtime dependency and service user
  ansible.builtin.include_tasks: prereqs.yml

# One reproducible archive per commit: its checksum says whether the code changed, and unpacking it
# into an emptied directory drops files that left the repo. gzip rather than git's own compression,
# whose output depends on the zlib it was built with and so differs between control nodes.
- name: Archive the committed warden tree
  ansible.builtin.shell: |
    set -euo pipefail
    mkdir -p "$(dirname "{{ warden_archive }}")"
    git -C "{{ warden.repo }}" -c tar.umask=022 archive --format=tar HEAD warden | gzip -9n > "{{ warden_archive }}"
  args:
    executable: /bin/bash
  delegate_to: localhost
  become: false
  changed_when: false
  check_mode: false

- name: Read managed files
  ansible.builtin.include_role:
    name: mirror
    tasks_from: pull
  vars:
    mirror_entries: "{{ warden_files }}"

- name: Code archive
  ansible.builtin.copy:
    src: "{{ warden_archive }}"
    dest: "{{ mirror_copy.work }}/opt/warden/warden.tar.gz"
    mode: "0644"
  delegate_to: localhost
  become: false

- name: MQTT password
  ansible.builtin.copy:
    dest: "{{ mirror_copy.work }}/etc/warden/password"
    content: "{{ secrets.mqtt[inventory_hostname] }}\n"
    mode: "0640"
  delegate_to: localhost
  become: false
  no_log: true
  notify: Restart warden

- name: Access point API password
  ansible.builtin.copy:
    dest: "{{ mirror_copy.work }}/etc/warden/wifi-password"
    content: "{{ secrets.ap_api.password }}\n"
    mode: "0640"
  delegate_to: localhost
  become: false
  when: warden_wifi_api is defined
  no_log: true
  notify: Restart warden

- name: Environment
  ansible.builtin.template:
    src: env.j2
    dest: "{{ mirror_copy.work }}/etc/warden/env"
    mode: "0640"
  delegate_to: localhost
  become: false
  notify: Restart warden

- name: Service definition
  ansible.builtin.template:
    src: "{{ item.src }}"
    dest: "{{ mirror_copy.work }}{{ item.path }}"
    mode: "{{ item.mode }}"
  loop: "{{ warden_init_files }}"
  loop_control:
    label: "{{ item.path }}"
  delegate_to: localhost
  become: false
  notify: Restart warden

- name: Write managed files
  ansible.builtin.include_role:
    name: mirror
    tasks_from: push

# Converges on its own: the marker holds the checksum of the archive last unpacked successfully, so a
# failed or interrupted unpack, or a deleted tree, is redone on the next run. The new tree is swapped in by rename.
- name: Code
  ansible.builtin.raw: |
    set -e
    cd /opt/warden
    sum=$(sha256sum warden.tar.gz)
    sum=${sum%% *}
    if [ -d warden ] && [ "$(cat .unpacked 2>/dev/null)" = "$sum" ]; then exit 0; fi
    rm -rf .new .old
    mkdir .new
    tar -xzf warden.tar.gz -C .new
    if [ -d warden ]; then mv warden .old; fi
    mv .new/warden warden
    rm -rf .new .old
    echo "$sum" > .unpacked
    echo unpacked
  register: warden_unpack
  changed_when: "'unpacked' in warden_unpack.stdout"
  notify: Restart warden

- name: Service
  ansible.builtin.include_tasks: service.yml
````

## `roles/warden/tasks/service.yml`

````yaml
- name: Apply pending changes
  ansible.builtin.meta: flush_handlers

- name: Running and enabled
  ansible.builtin.raw: |
    /etc/init.d/warden enabled || { /etc/init.d/warden enable && echo enabled; }
    /etc/init.d/warden running || { /etc/init.d/warden start && echo started; }
  register: warden_service
  changed_when: warden_service.stdout | trim | length > 0
````

## `roles/warden/handlers/main.yml`

````yaml
- name: Restart warden
  ansible.builtin.raw: /etc/init.d/warden restart
  changed_when: true
  when: not ansible_check_mode
````

## `roles/warden/vars/main.yml`

````yaml
warden_init_files:
  - {src: warden.init.j2, path: /etc/init.d/warden, mode: "0755"}
  # OpenWrt's sysupgrade keeps the files listed here.
  - {src: upgrade-keep.j2, path: /lib/upgrade/keep.d/warden, mode: "0644"}
warden_files: >-
  {{ [{'path': '/opt/warden', 'mode': '0755', 'dir': true},
      {'path': '/opt/warden/warden.tar.gz', 'mode': '0644'},
      {'path': '/etc/warden', 'mode': '0750', 'group': 'warden', 'dir': true},
      {'path': '/etc/warden/password', 'mode': '0640', 'group': 'warden'},
      {'path': '/etc/warden/env', 'mode': '0640', 'group': 'warden'}]
     + ([{'path': '/etc/warden/wifi-password', 'mode': '0640', 'group': 'warden'}]
        if warden_wifi_api is defined else [])
     + warden_init_files | map('ansible.utils.remove_keys', target=['src']) | list }}
````

## `roles/warden/defaults/main.yml`

````yaml
warden_archive: "{{ lookup('env', 'HOME') }}/.cache/homelab/warden.tar.gz"
````

## `roles/upgrade/tasks/main.yml`

````yaml
# Every task is raw or runs on the controller: eap225 has no Python, and the router's goes away while it flashes.
- name: Upgrade keep list and first-boot script are deployed
  ansible.builtin.raw: test -s /etc/owut.d/homelab-init.sh && ls /lib/upgrade/keep.d/homelab-*
  changed_when: false
  check_mode: false

- name: Check for updates
  ansible.builtin.raw: owut check {{ upgrade_owut_version }}
  register: upgrade_check
  changed_when: "'safe to proceed' in upgrade_check.stdout"
  failed_when: upgrade_check.rc != 0 or 'downgrades' in upgrade_check.stdout
  check_mode: false

- name: Nothing to upgrade
  ansible.builtin.meta: end_host
  when: upgrade_check is not changed or ansible_check_mode

# Holds /etc/shadow, the Wi-Fi key and warden's password: private to the user, never in the repo.
- name: Back up the config to the controller
  ansible.builtin.shell: |
    set -euo pipefail
    umask 077
    mkdir -p {{ upgrade_backup_dir }}
    file={{ upgrade_backup_dir }}/{{ inventory_hostname }}-$(date +%Y%m%dT%H%M).tar.gz
    ssh -o BatchMode=yes {{ ansible_user }}@{{ ansible_host }} sysupgrade -b - > "$file"
    gzip -t "$file"
    echo "$file"
  args:
    executable: /bin/bash
  delegate_to: localhost
  changed_when: true

# Builds on the server (a few minutes), downloads to /tmp/firmware.bin, checks its checksum and sysupgrade -T.
- name: Build and download the image
  ansible.builtin.raw: owut download {{ upgrade_owut_version }} --init-script /etc/owut.d/homelab-init.sh
  changed_when: true

# owut hands the image to procd, which flashes and reboots without this session: dropbear is killed, so losing
# the connection here is the expected outcome.
- name: Install
  ansible.builtin.raw: owut install
  register: upgrade_install
  failed_when: upgrade_install.rc | default(0) not in [0, 255]
  ignore_unreachable: true
  changed_when: true

- name: Wait for the device to go down
  ansible.builtin.wait_for:
    host: "{{ ansible_host }}"
    port: 22
    state: stopped
    timeout: 300
  delegate_to: localhost

- name: Wait for it to come back
  ansible.builtin.wait_for:
    host: "{{ ansible_host }}"
    port: 22
    search_regex: SSH
    delay: 30
    timeout: 900
  delegate_to: localhost

- name: Running the new build
  ansible.builtin.raw: owut check {{ upgrade_owut_version }}
  register: upgrade_after
  changed_when: false
  failed_when: upgrade_after.rc != 0 or 'no changes' not in upgrade_after.stdout
````

## `roles/upgrade/defaults/main.yml`

````yaml
# Release to move to (`owut versions` lists them); by default the installed one with current packages.
upgrade_version: ""
upgrade_backup_dir: ~/openwrt-backups
upgrade_owut_version: "{{ '--version-to ' ~ upgrade_version if upgrade_version else '' }}"
````

## `upgrade.yml`

````yaml
# Upgrades OpenWrt in place with owut: the official build server builds the release with current package
# revisions and everything installed, and the device keeps its config. Run by hand, never from site.yml:
#   ansible-playbook upgrade.yml [-e upgrade_version=25.12.7]
# Then `site.yml --check --diff` (expect no changes) and `verify.yml`; see docs/runbooks/openwrt.md.
- name: Access point first
  hosts: access_points
  gather_facts: false
  roles:
    - upgrade

- name: Then the router
  hosts: routers
  gather_facts: false
  roles:
    - upgrade
````

## `inventory.yml`

````yaml
all:
  children:
    platform:
      hosts:
        mephisto:
          ansible_become_password: "{{ secrets.become.mephisto }}"
    wardens:
      hosts:
        er605:
    routers:
      hosts:
        er605:
          ansible_host: 192.168.0.1
          ansible_user: root
          ansible_python_interpreter: /usr/bin/python3
          ansible_ssh_transfer_method: piped
          ansible_become: false
    access_points:
      hosts:
        eap225:
          ansible_host: 192.168.0.2
          ansible_user: root
````

## `verify.yml`

````yaml
- name: Verify platform
  hosts: platform
  become: true
  gather_facts: false
  vars:
    pub: podman exec mqtt mosquitto_pub -h 127.0.0.1 -p {{ mqtt.port }} -q 1
    sub: podman exec mqtt mosquitto_sub -h 127.0.0.1 -p {{ mqtt.port }} -C 1 -W 3
    probe: -i verify-probe -u probe -P {{ secrets.mqtt.probe }}
    console: -i verify-console -u console -P {{ secrets.mqtt.console }}
    db_host: db.{{ inventory_hostname }}.{{ domain }}
  tasks:
    - name: Gather service state
      ansible.builtin.service_facts:

    - name: Services are running
      ansible.builtin.assert:
        that: ansible_facts.services[item].state == 'running'
      loop: [mqtt.service, caddy.service, postgres.service, miniflux.service]

    - name: Read the renewal timer
      ansible.builtin.systemd_service:
        name: certs-renew.timer
      register: certs_timer

    - name: Certificate renewal is scheduled
      ansible.builtin.assert:
        that: certs_timer.status.ActiveState == 'active'

    - name: Every certificate is for its name and valid for more than 14 days
      ansible.builtin.command: >-
        openssl x509 -noout -in {{ item.0.value.dest }}/server.crt
        {{ '-checkhost ' ~ item.0.key ~ '.' ~ inventory_hostname ~ '.' ~ domain if item.1 == 'name'
           else '-checkend 1209600' }}
      loop: "{{ certs | dict2items | product(['name', 'expiry']) }}"
      loop_control:
        label: "{{ item.0.key }} {{ item.1 }}"
      register: cert_check
      changed_when: false
      failed_when: >-
        cert_check.rc != 0
        or (item.1 == 'name' and 'does match certificate' not in cert_check.stdout)

    - name: Collect listening sockets
      ansible.builtin.command: ss -tlnH
      register: sockets
      changed_when: false

    - name: Broker is bound to localhost only, Caddy to the tailnet only
      ansible.builtin.assert:
        that:
          - listeners | select('search', ':' ~ mqtt.port ~ '$') | reject('match', '127\.0\.0\.1:') | list == []
          - listeners | select('search', ':' ~ mqtt.ws_port ~ '$') | reject('match', '127\.0\.0\.1:') | list == []
          - listeners | select('search', ':443$') | list | length > 0
          - listeners | select('search', ':443$') | reject('match', '100\.') | list == []
          - listeners | select('search', ':80$') | list == []
      vars:
        listeners: "{{ sockets.stdout_lines | map('split') | map(attribute=3) | list }}"

    - name: Postgres listens on the tailnet only
      ansible.builtin.assert:
        that:
          - listeners | select('search', ':' ~ postgres.port ~ '$') | list | length > 0
          - listeners | select('search', ':' ~ postgres.port ~ '$') | reject('match', '100\.') | list == []
      vars:
        listeners: "{{ sockets.stdout_lines | map('split') | map(attribute=3) | list }}"

    - name: Miniflux listens on localhost only
      ansible.builtin.assert:
        that:
          - listeners | select('search', ':' ~ miniflux.port ~ '$') | list | length > 0
          - listeners | select('search', ':' ~ miniflux.port ~ '$') | reject('match', '127\.0\.0\.1:') | list == []
      vars:
        listeners: "{{ sockets.stdout_lines | map('split') | map(attribute=3) | list }}"

    - name: Read firewall zones
      ansible.posix.firewalld_info:
        active_zones: true
      register: zones

    - name: Only the tailnet zone opens Postgres
      ansible.builtin.assert:
        that:
          - others | selectattr('value.services', 'contains', 'postgresql') | list == []
          - others | map(attribute='value.ports') | flatten | select('eq', postgres.port | string) | list == []
      vars:
        others: "{{ zones.firewalld_info.zones | dict2items | rejectattr('key', 'eq', 'tailnet') | list }}"

    - name: Postgres refuses connections without TLS
      ansible.builtin.command: >-
        psql -w -c 'select 1'
        'host={{ db_host }} port={{ postgres.port }} dbname={{ item }} user={{ item }} sslmode=disable'
      loop: "{{ postgres.apps.keys() }}"
      register: result
      changed_when: false
      failed_when: result.rc == 0 or 'no encryption' not in result.stderr

    - name: Every app connects with a verified certificate over TLS 1.3
      ansible.builtin.command: >-
        psql -w -Atc
        'select version from pg_stat_ssl where pid = pg_backend_pid()'
        'host={{ db_host }} port={{ postgres.port }} dbname={{ item }} user={{ item }}
        sslmode=verify-full sslrootcert=system'
      environment:
        PGPASSWORD: "{{ secrets.postgres.apps[item] }}"
      loop: "{{ postgres.apps.keys() }}"
      register: result
      changed_when: false
      failed_when: result.rc != 0 or result.stdout != 'TLSv1.3'
      no_log: true

    # Miniflux closes idle connections; its health check pings the database, which opens one to inspect.
    - name: Miniflux opens a database connection
      ansible.builtin.uri:
        url: "http://127.0.0.1:{{ miniflux.port }}/healthcheck"
      changed_when: false

    - name: Read the encryption of Miniflux's connections
      ansible.builtin.command: >-
        podman exec postgres psql -U postgres -Atc
        "select distinct ssl, version from pg_stat_activity join pg_stat_ssl using (pid)
        where usename = 'miniflux'"
      register: miniflux_ssl
      changed_when: false

    - name: Miniflux reaches its database over TLS 1.3 only
      ansible.builtin.assert:
        that: miniflux_ssl.stdout_lines == ['t|TLSv1.3']

    - name: The superuser cannot connect over the network
      ansible.builtin.command: >-
        psql -w -c 'select 1'
        'host={{ db_host }} port={{ postgres.port }} dbname=postgres user=postgres
        sslmode=verify-full sslrootcert=system'
      register: result
      changed_when: false
      failed_when: result.rc == 0 or 'no pg_hba.conf entry' not in result.stderr

    - name: Anonymous clients are refused
      ansible.builtin.command: "{{ pub }} -i verify-anon -t {{ topic_root }}/probe/state -m x"
      register: result
      failed_when: result.rc == 0
      changed_when: false

    - name: Wrong passwords are refused
      ansible.builtin.command: "{{ pub }} -i verify-wrong -u probe -P wrong -t {{ topic_root }}/probe/state -m x"
      register: result
      failed_when: result.rc == 0
      changed_when: false

    - name: Probe publishes its own state
      ansible.builtin.command: "{{ pub }} {{ probe }} -r -t {{ topic_root }}/probe/state -m verify-own"
      changed_when: false
      no_log: true

    - name: Console reads it
      ansible.builtin.command: "{{ sub }} {{ console }} -t {{ topic_root }}/probe/state"
      register: result
      failed_when: result.stdout != 'verify-own'
      changed_when: false
      no_log: true

    - name: Probe writes into another device's topics
      ansible.builtin.command: "{{ pub }} {{ probe }} -r -t {{ topic_root }}/nobody/meta -m verify-foreign"
      changed_when: false
      no_log: true

    - name: Console overwrites a device's state
      ansible.builtin.command: "{{ pub }} {{ console }} -r -t {{ topic_root }}/probe/state -m verify-ui"
      changed_when: false
      no_log: true

    - name: Neither write was accepted
      ansible.builtin.command: >-
        {{ sub }} {{ console }} -C 2 -t {{ topic_root }}/nobody/meta -t {{ topic_root }}/probe/state
      register: result
      failed_when: "'verify-foreign' in result.stdout or 'verify-ui' in result.stdout"
      changed_when: false
      no_log: true

    - name: Probe cannot read another device's commands
      ansible.builtin.shell: |
        {{ sub }} {{ probe }} -t {{ topic_root }}/nobody/cmd & reader=$!
        sleep 1
        {{ pub }} {{ console }} -t {{ topic_root }}/nobody/cmd -m verify-cmd
        wait "$reader"
      register: result
      failed_when: "'verify-cmd' in result.stdout"
      changed_when: false
      no_log: true

    - name: Console can command a device
      ansible.builtin.shell: |
        {{ sub }} {{ probe }} -t {{ topic_root }}/probe/cmd & reader=$!
        sleep 1
        {{ pub }} {{ console }} -t {{ topic_root }}/probe/cmd -m verify-cmd
        wait "$reader"
      register: result
      failed_when: result.stdout != 'verify-cmd'
      changed_when: false
      no_log: true

    - name: Remove retained test messages
      ansible.builtin.command: "{{ pub }} {{ probe }} -r -n -t {{ topic_root }}/probe/state"
      changed_when: false
      no_log: true

    - name: Every warden host announces itself
      ansible.builtin.command: >-
        {{ sub }} {{ console }} -C 2 -t {{ topic_root }}/{{ item }}/status -t {{ topic_root }}/{{ item }}/meta
      loop: "{{ groups['wardens'] }}"
      register: wardens
      changed_when: false
      failed_when: >-
        wardens.stdout_lines | length != 2 or 'online' not in wardens.stdout_lines
        or (wardens.stdout_lines | reject('eq', 'online') | first | from_json).kind != 'warden'
      no_log: true

    - name: Read every retained device topic
      ansible.builtin.command: >-
        podman exec mqtt mosquitto_sub -h 127.0.0.1 -p {{ mqtt.port }} {{ console }} --retained-only -W 2
        -t {{ topic_root }}/+/meta -t {{ topic_root }}/+/status -t {{ topic_root }}/+/state -F %t
      register: retained
      changed_when: false
      failed_when: retained.rc not in [0, 27]
      no_log: true

    # A device removed from mqtt.devices cannot clear its own retained topics, and the console would keep its card:
    # clear them with its credentials first.
    - name: Retained topics belong only to current devices
      ansible.builtin.assert:
        that:
          - retained.stdout_lines != []
          - unknown == []
        fail_msg: >-
          Retained topics of removed devices: {{ unknown }}. Put the id back in mqtt.devices, apply, publish empty
          retained payloads to its meta, status and state as that user (mosquitto_pub -r -n), then remove it again.
        quiet: true
      vars:
        unknown: >-
          {{ retained.stdout_lines | map('split', '/') | map(attribute=1) | unique | difference(mqtt.devices) }}

    - name: Every router reports usage for each online WAN
      ansible.builtin.command: "{{ sub }} {{ console }} -t {{ topic_root }}/{{ item }}/state"
      loop: "{{ groups['routers'] }}"
      register: router_state
      changed_when: false
      failed_when: >-
        router_state.rc != 0
        or links | map(attribute='name') | list != hostvars[item].wans | map(attribute='name') | list
        or links | selectattr('status', 'eq', 'online') | rejectattr('used_bytes', 'defined') | list != []
        or wan.usage_error is defined
        or (wan.active and (links | selectattr('name', 'eq', wan.active) | first).rx_bps is not defined)
      vars:
        wan: "{{ (router_state.stdout | from_json).wan }}"
        links: "{{ wan.links }}"
      no_log: true

    - name: Every warden host reports its disks
      ansible.builtin.command: "{{ sub }} {{ console }} -t {{ topic_root }}/{{ item }}/state"
      loop: "{{ groups['wardens'] }}"
      register: warden_state
      changed_when: false
      failed_when: >-
        warden_state.rc != 0
        or state.system.disks | default([]) | map(attribute='mount') | list
           != hostvars[item].warden_disks | default(['/'])
      vars:
        state: "{{ warden_state.stdout | from_json }}"
      no_log: true

    - name: Console page is served over HTTPS
      ansible.builtin.uri:
        url: "https://console.{{ inventory_hostname }}.{{ domain }}/"
        return_content: true
      delegate_to: localhost
      become: false
      register: console_page
      failed_when: console_page.status != 200 or '<title>console</title>' not in console_page.content

    - name: Console assets are compressed and cached by kind
      ansible.builtin.uri:
        url: "https://console.{{ inventory_hostname }}.{{ domain }}/{{ item.path }}"
        headers:
          Accept-Encoding: zstd, gzip
        return_content: false
      loop:
        - {path: "", cache: "no-cache"}
        - {path: "{{ console_page.content | regex_search('vendor/mqtt-[^\"]+\\.js') }}", cache: immutable}
      loop_control:
        label: "{{ item.path or '/' }}"
      delegate_to: localhost
      become: false
      register: console_asset
      failed_when: >-
        console_asset.status != 200
        or console_asset.content_encoding | default('') not in ['zstd', 'gzip']
        or item.cache not in console_asset.cache_control | default('')

    - name: Console proxies the bus over WebSocket  # noqa: command-instead-of-module (uri cannot do an upgrade)
      ansible.builtin.command: >-
        curl -sS -o /dev/null -w '%{http_code}' --max-time 5 --http1.1
        -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13'
        -H 'Sec-WebSocket-Key: {{ lookup('ansible.builtin.password', '/dev/null', length=16) | b64encode }}'
        -H 'Sec-WebSocket-Protocol: mqtt'
        https://console.{{ inventory_hostname }}.{{ domain }}/mqtt
      delegate_to: localhost
      become: false
      register: console_ws
      changed_when: false
      failed_when: console_ws.stdout != '101'

    - name: Read tailnet name
      ansible.builtin.command: tailscale status --self --json
      register: status
      changed_when: false

    - name: Valid certificates on the tailnet site and the Funnel endpoint
      ansible.builtin.command:
        cmd: openssl s_client -brief -verify_return_error -servername {{ item.0 }} -connect {{ item.0 }}:{{ item.1 }}
        stdin: ""
      loop:
        - ["verify.{{ inventory_hostname }}.{{ domain }}", 443]
        - ["{{ tailnet_name }}", "{{ mqtt.funnel_port }}"]
      vars:
        tailnet_name: "{{ (status.stdout | from_json).Self.DNSName | regex_replace('\\.$', '') }}"
      delegate_to: localhost
      become: false
      register: tls
      changed_when: false
      failed_when: >-
        tls.rc != 0 or "Verification: OK" not in tls.stderr

    - name: Miniflux answers through Caddy
      ansible.builtin.uri:
        url: "https://rss.{{ inventory_hostname }}.{{ domain }}/healthcheck"
        return_content: true
      delegate_to: localhost
      become: false
      register: miniflux_health
      failed_when: miniflux_health.status != 200 or miniflux_health.content != 'OK'

    - name: Postgres serves a valid certificate to tailnet clients, over TLS 1.3 only
      ansible.builtin.shell: |
        set -eo pipefail
        openssl s_client -brief -verify_return_error -starttls postgres -servername {{ db_host }} \
          -connect {{ db_host }}:{{ postgres.port }} </dev/null 2>&1 | grep -q 'Verification: OK'
        openssl s_client -starttls postgres -servername {{ db_host }} -connect {{ db_host }}:{{ postgres.port }} \
          </dev/null 2>/dev/null | openssl x509 -noout -checkend 1209600
        ! openssl s_client -tls1_2 -starttls postgres -connect {{ db_host }}:{{ postgres.port }} \
          </dev/null >/dev/null 2>&1
      args:
        executable: /bin/bash
      delegate_to: localhost
      become: false
      changed_when: false

- name: Verify access points
  hosts: access_points
  gather_facts: false
  tasks:
    - name: Read radio state
      ansible.builtin.raw: ubus call network.wireless status
      register: radios
      changed_when: false
      no_log: true

    - name: Both radios broadcast the home SSID
      ansible.builtin.assert:
        that:
          - state | length == 2
          - state | rejectattr('up') | list == []
          - state | map(attribute='interfaces') | flatten | map(attribute='config.ssid') | unique == [secrets.wifi.ssid]
        quiet: true
      vars:
        state: "{{ radios.stdout | from_json | dict2items | map(attribute='value') }}"
      no_log: true

    - name: No DHCP or router advertisement servers run
      ansible.builtin.raw: pgrep -l 'dnsmasq|odhcpd'
      register: servers
      changed_when: false
      failed_when: servers.rc == 0

    - name: Read clock
      ansible.builtin.raw: date +%s
      register: clock
      changed_when: false

    - name: Clock is synchronised
      ansible.builtin.assert:
        that: (clock.stdout | trim | int - now().timestamp() | int) | abs < 60
        quiet: true

- name: Verify routers
  hosts: routers
  gather_facts: false
  tasks:
    - name: Read failover state
      ansible.builtin.command: mwan3 interfaces
      register: mwan3
      changed_when: false

    - name: Read active policy
      ansible.builtin.command: mwan3 policies
      register: policies
      changed_when: false

    - name: At least one WAN is online and traffic uses the first of them
      ansible.builtin.assert:
        that:
          - online | length > 0
          - policies.stdout is search('failover:\\s+' ~ online[0] ~ ' \\(100%\\)')
        quiet: true
      vars:
        online: "{{ mwan3.stdout_lines | select('search', ' is online') | map('split') | map(attribute=1) | list }}"

    - name: Router resolves and reaches the internet
      ansible.builtin.command: "{{ item }}"
      loop:
        - nslookup one.one.one.one 127.0.0.1
        - ping -c1 -W2 1.1.1.1
      changed_when: false

    # dnsmasq forwards only to the local DoH proxies, so a LAN client's answers (below) came over HTTPS.
    - name: Read DNS upstreams and listeners
      ansible.builtin.shell: uci get dhcp.@dnsmasq[0].server && netstat -lnu
      register: doh
      changed_when: false

    - name: DNS leaves only through a running DoH proxy for each resolver
      ansible.builtin.assert:
        that:
          - upstreams == ports | map('regex_replace', '^', '127.0.0.1#') | sort
          - ports | map('regex_replace', '^', '127.0.0.1:') | reject('in', doh.stdout) | list == []
        quiet: true
      vars:
        ports: "{{ doh_resolvers | map(attribute='port') | map('string') | list }}"
        upstreams: "{{ doh.stdout_lines[0] | split | reject('match', '/') | sort }}"

    - name: Read ad blocking state
      ansible.builtin.command: >-
        jsonfilter -i /var/run/adblock/adblock.runtime.json -e @.adblock_status -e @.blocked_domains
      register: adblock
      changed_when: false

    - name: Ad blocking is enabled with a loaded list
      ansible.builtin.assert:
        that:
          - adblock.stdout_lines[0] == 'enabled'
          - adblock.stdout_lines[1] | regex_replace('[^0-9]', '') | int > 50000  # printed with digit groups: 244 975
        quiet: true

    - name: A LAN client gets ad domains refused and other names resolved
      ansible.builtin.command: dig +time=2 +tries=2 @{{ lan_address | split('/') | first }} {{ item.name }}
      loop:
        - {name: googlesyndication.com, status: NXDOMAIN}
        - {name: one.one.one.one, status: NOERROR}
      loop_control:
        label: "{{ item.name }}"
      register: adblock_dig
      changed_when: false
      failed_when: "('status: ' ~ item.status ~ ',') not in adblock_dig.stdout"
      delegate_to: localhost

    - name: Read the devices exempt from ad blocking
      ansible.builtin.command: nft list set inet adblock mac_allow
      register: adblock_exempt_set
      changed_when: false
      no_log: true
      when: router_adblock_exempt | length > 0

    - name: Every exempt device bypasses ad blocking
      ansible.builtin.assert:
        that: dhcp_hosts[item].mac | lower in adblock_exempt_set.stdout
        quiet: true
      loop: "{{ router_adblock_exempt }}"
      no_log: true

    - name: Read DHCP config
      ansible.builtin.command: uci show dhcp
      register: dhcp
      changed_when: false

    - name: Every reservation is configured
      ansible.builtin.assert:
        that: (".mac='" ~ item.value.mac | lower ~ "'") in dhcp.stdout
        quiet: true
      loop: "{{ dhcp_hosts | dict2items }}"
      loop_control:
        label: "{{ item.key }}"
      no_log: true

    - name: Read failover config
      ansible.builtin.command: uci show mwan3
      register: mwan3_config
      changed_when: false
      no_log: true

    - name: Every device preference has its rule and a policy that tries that ISP first
      ansible.builtin.assert:
        that:
          - ("mwan3.device_" ~ rule ~ ".src_ip='" ~ dhcp_hosts[item.key].ip ~ "'") in mwan3_config.stdout
          - ("mwan3.device_" ~ rule ~ ".use_policy='prefer_" ~ item.value ~ "'") in mwan3_config.stdout
          - ("mwan3.prefer_" ~ item.value ~ ".use_member='wan_" ~ item.value ~ "_m1'") in mwan3_config.stdout
        quiet: true
      vars:
        rule: "{{ item.key | replace('-', '_') }}"
      loop: "{{ wan_preferences | default({}) | dict2items }}"
      loop_control:
        label: "{{ item.key }}"
      no_log: true

    # OpenWrt's busybox has no su: drop to warden's uid in Python. As warden: a non-LAN address is refused, an
    # unreserved one can only be set to auto; an override for the probe reservation is written readable, then
    # cleared whatever happened.
    - name: The ISP switch is callable by warden, refuses unreserved addresses, and its overrides are readable
      ansible.builtin.command:
        argv:
          - python3
          - -c
          - |
            import json, os, subprocess, sys
            os.setgid({{ warden_uid }})
            os.setuid({{ warden_uid }})
            def call(ip, isp):
                out = subprocess.run(["ubus", "call", "wanpref", "set", json.dumps({"ip": ip, "isp": isp})],
                                     capture_output=True, text=True, check=True).stdout
                return json.loads(out)
            assert call("198.51.100.1", "auto") == {"error": "not a LAN address"}
            unreserved = "{{ (lan_address | split('.'))[:3] | join('.') }}.253"
            assert call(unreserved, "{{ wans[0].name }}") == {"error": "not a reserved address"}
            assert call(unreserved, "auto") == {"ip": unreserved, "isp": "auto"}
            probe = "{{ wanpref_probe.ip }}"
            try:
                assert call(probe, "{{ wans[0].name }}") == {"ip": probe, "isp": "{{ wans[0].name }}"}
                assert open(f"/tmp/wanpref/{probe}").read().strip() == "{{ wans[0].name }}"
                for name in os.listdir("/tmp/wanpref"):
                    open(os.path.join("/tmp/wanpref", name)).read()
            finally:
                call(probe, "auto")
      register: wanpref
      changed_when: false

    # As warden: an override to an ISP reported degraded is suspended and returns when it recovers. The router's
    # real list is restored afterwards (warden also resends it every minute).
    - name: Overrides to a degraded ISP are suspended until it recovers
      ansible.builtin.command:
        argv:
          - python3
          - -c
          - |
            import json, os, subprocess
            os.setgid({{ warden_uid }})
            os.setuid({{ warden_uid }})
            def call(method, args):
                out = subprocess.run(["ubus", "call", "wanpref", method, json.dumps(args)],
                                     capture_output=True, text=True, check=True).stdout
                return json.loads(out)
            def routed(ip):
                rules = subprocess.run(["ip", "rule", "show"], capture_output=True, text=True, check=True).stdout
                return f"from {ip} lookup" in rules
            def online(name):
                try:
                    return open(f"/var/run/mwan3track/wan_{name}/STATUS").read().strip() == "online"
                except FileNotFoundError:
                    return False
            isp = next(name for name in {{ wans | map(attribute='name') | list | to_json }} if online(name))
            probe = "{{ wanpref_probe.ip }}"
            try:
                before = open("/tmp/wanpref-degraded").read().split()
            except FileNotFoundError:
                before = []
            assert call("degraded", {"isps": ["nosuchisp"]}) == {"error": "unknown isp"}
            try:
                call("degraded", {"isps": [i for i in before if i != isp]})
                assert call("set", {"ip": probe, "isp": isp}) == {"ip": probe, "isp": isp}
                assert routed(probe), "override not applied"
                assert call("degraded", {"isps": [isp]}) == {"isps": [isp]}
                assert not routed(probe), "override kept while degraded"
                call("degraded", {"isps": []})
                assert routed(probe), "override not restored after recovery"
            finally:
                call("set", {"ip": probe, "isp": "auto"})
                call("degraded", {"isps": before})
      changed_when: false

    - name: The ISP sync deletes overrides for unreserved addresses and keeps reserved ones
      ansible.builtin.shell: |
        set -e
        unreserved=/tmp/wanpref/{{ (lan_address | split('.'))[:3] | join('.') }}.253
        probe=/tmp/wanpref/{{ wanpref_probe.ip }}
        mkdir -p /tmp/wanpref
        echo {{ wans[0].name }} > "$unreserved"
        echo {{ wans[0].name }} > "$probe"
        /usr/libexec/wanpref-sync
        status=0
        [ ! -e "$unreserved" ] || { echo "kept $unreserved"; status=1; }
        [ -e "$probe" ] || { echo "deleted $probe"; status=1; }
        rm -f "$unreserved" "$probe"
        /usr/libexec/wanpref-sync
        exit $status
      register: wanpref_sync
      changed_when: false

    # sqm follows the interface, not mwan3 tracking: a WAN whose link is down has no shaper, and is reported below.
    - name: Every shaped WAN that is up has cake both ways
      ansible.builtin.shell: |
        set -o pipefail
        {% for wan in wans if wan.sqm is defined %}
        if [ "$(ifstatus wan_{{ wan.name }} | jsonfilter -e '@.up')" = true ]; then
          tc qdisc show dev {{ wan.device }} | grep -q '^qdisc cake ' || echo {{ wan.device }}
          tc qdisc show dev ifb4{{ wan.device }} | grep -q '^qdisc cake ' || echo ifb4{{ wan.device }}
        fi
        {% endfor %}
      register: sqm
      changed_when: false
      failed_when: sqm.rc != 0 or sqm.stdout | trim | length > 0
      when: wans | selectattr('sqm', 'defined') | list | length > 0

    - name: No IPv6 router advertisements
      ansible.builtin.command: pgrep odhcpd
      register: odhcpd
      changed_when: false
      failed_when: odhcpd.rc == 0

    - name: Report WANs that are down
      ansible.builtin.debug:
        msg: "{{ down | map('trim') | list }}"
      changed_when: down | length > 0
      vars:
        down: "{{ mwan3.stdout_lines | select('search', 'interface wan_') | reject('search', ' is online') | list }}"

- name: Verify OpenWrt upgrades
  hosts: routers:access_points
  gather_facts: false
  tasks:
    - name: List what sysupgrade keeps
      ansible.builtin.raw: sysupgrade -l
      register: kept
      changed_when: false

    - name: An upgrade keeps the first-boot script and the keep lists
      ansible.builtin.assert:
        that:
          - "'/etc/owut.d/homelab-init.sh' in kept.stdout_lines"
          - kept.stdout_lines | select('match', '/lib/upgrade/keep.d/homelab-') | list | length == 1
        quiet: true

    - name: Check for firmware updates
      ansible.builtin.raw: owut check && owut versions
      register: owut
      changed_when: false

    # Reported, not failed: upgrade.yml applies them when convenient.
    - name: Report firmware updates
      ansible.builtin.debug:
        msg: "{{ pending }}"
      changed_when: pending | length > 0
      vars:
        pending: >-
          {{ (owut.stdout_lines | map('trim') | map('regex_search', '[0-9]+ packages are out-of-date') | select | list)
             + (owut.stdout_lines | map('trim') | select('search', '[(,]installed[,)]')
                | reject('search', 'latest') | list) }}
````

## `CLAUDE.md`

````markdown
# homelab

Hub of a three-repo system (homelab, warden, console, all in `~/Projects`; imp is archived). Read these before changing anything; update them in the same PR when a change affects them:

@docs/architecture.md
@docs/decisions.md
@docs/roadmap.md

## Working with the user

- Senior engineer: no AI slop. Only the files that are needed, no comments that restate the code, tests that cover the edge cases.
- Every change goes through a branch and PR. Never merge, force-push, push to `main` or change repo settings; the user merges and resolves review conversations.
- Show `ansible-playbook site.yml --check --diff` and get approval before applying to a remote host. Run `verify.yml` after applying.
- Never print, echo or ask for secrets. The user pastes tokens into `sops edit` or `gh secret set` themselves.
- Firewall changes are made through `site.yml`; anything Claude Code's sandbox blocks, give the user the exact command. The user's shell is fish.
- Explain hardware in plain terms; prefer clean builds over breadboards.

## Gotchas

- Prefix Ansible with `LANG=en_IN.UTF-8` if Python complains about the locale (Plasma's `plasma-localerc` once set a non-UTF-8 `LANG`).
- Manual `sops` needs `SOPS_AGE_SSH_PRIVATE_KEY_FILE=~/.ssh/homelab`; Ansible gets it from `ansible.cfg`.
- Quadlet service tasks always use `daemon_reload: true`; build units need `RemainAfterExit=yes` or they rebuild every run.
- Handler names must be unique across roles.
- Caddy config is validated with the real env file (a dummy Cloudflare token fails validation).
- gitleaks flags well-known sample secrets (e.g. the RFC 6455 WebSocket key); generate test values at runtime.
- The Claude review action skips PRs that change `.github/workflows/code-review.yml`.
- eap225 has no room for Python: `raw` only. `raw` is skipped in check mode unless `check_mode: false`, and its stdout has CRLF line endings (use `stdout_lines`).
- A Python module on er605 costs ~9 s (`site.yml` once took 8m41s): files go through the `mirror` role (one `raw` read, rendered on the controller, one `raw` write) and other steady-state tasks are `raw`. BusyBox there has no `base64` or `stat` (use `python3 -m base64`, `find -perm -user -group`).
- er605 runs Ansible modules with the full `python3` package (`python3-light` lacks `decimal` and `encodings.idna`) and `ansible_ssh_transfer_method: piped` (dropbear has no sftp).
- Copying a directory with `ansible.builtin.copy` to er605 hangs before connecting; single files work, so deploy trees as one archive.
- rpcd runs exec plugins with umask 077: anything a plugin writes for an unprivileged reader needs an explicit umask/chmod.
- Dropbear kills an SSH session's background jobs on logout, `nohup` included: detach with `async`/`poll: 0`.
- Dropbear on er605 drops the session when a command exceeds 9000 bytes; the mirror role sends files in 8000-byte chunks.
- Stock TP-Link SSH (dropbear 2018) drops OpenSSH 10's long host-key list: use `-o HostKeyAlgorithms=ssh-rsa` (no `+`).
- `-v` prints each loop result's `item` whatever the `label`: never loop over a registered `no_log` result, index into it from a non-secret list.
- er605 has no curl: `mwan3 use wan_<isp> uclient-fetch -q -O - https://ipinfo.io/org` shows the ISP behind each WAN.
- Backslash escapes in Jinja strings inside folded YAML (`>-`) broke rendering in `verify.yml`; use a character class (`[(]`).
- Force pushes are denied, so bring a PR branch up to date by merging `main` into it, not rebasing.
- Podman's published ports bypass firewalld zones: services that must stay off the public interface use `Network=host` and bind to the tailnet address.
- lego v5 has no `renew`: `run` gets a missing certificate and renews only when due. Reviewers (the Claude bot included) often reason from older versions: check a claim on the host against the pinned version before changing code.
- `install` labels new files for their path (`etc_t` under `/etc`), which containers cannot read: copy the directory's label (`chcon --reference`) onto files a container reads.
- The Postgres image has no CA bundle, so `verify-full` cannot be tested from inside it: `verify.yml` uses the host's `psql`. Its entrypoint sets the socket directory to 3775 on every start.
- `openssl x509` prints nothing for `-checkhost` when `-checkend` is given: run them separately.
- CI's `ansible-galaxy collection install` sometimes fails with "Missing expected 'results' in ansible-galaxy cache" (Galaxy, not the code): re-run the job.
````

## `.claude/settings.json`

````json
{
  "permissions": {
    "deny": [
      "Bash(git push --force*)",
      "Bash(git push -f*)",
      "Bash(git push * --force*)",
      "Bash(git push * -f*)",
      "Bash(git push * main*)",
      "Bash(git push * HEAD:main*)",
      "Bash(git push * :main*)",
      "Bash(git push --no-verify*)",
      "Bash(git push * --no-verify*)",
      "Bash(git commit --no-verify*)",
      "Bash(git commit * --no-verify*)",
      "Bash(git commit -n*)",
      "Bash(git config core.hooksPath*)",
      "Bash(gh pr merge*)",
      "Bash(gh repo edit*)",
      "Bash(gh api * protection*)"
    ]
  }
}
````

## `.github/workflows/ci.yml`

````yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: actions/setup-python@v6
        with:
          python-version: "3.13"
      - run: pip install pytest==9.2.0 ruff==0.17.5 yamllint==1.38.0 ansible-lint==26.11.0
      - run: ansible-galaxy collection install -r requirements.yml
      - run: pytest
      - run: ruff check . && ruff format --check .
      - run: yamllint .
      - run: ansible-lint

  secrets:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: read
    steps:
      - uses: actions/checkout@v6
        with:
          fetch-depth: 0
      - uses: gitleaks/gitleaks-action@v2
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
````

