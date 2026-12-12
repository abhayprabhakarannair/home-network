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

