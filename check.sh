#!/bin/sh
# Acceptance check for er605 and eap225 (docs/plan.md step 3): one line per check, "ok <name>" or
# "FAIL <name>: <command>"; exits non-zero if anything failed. Never prints a secret.
set -u

# Runs stdin as root on device $1, after helpers shared by both devices. NOW is the laptop's clock,
# so it is expanded here, not on the device.
# shellcheck disable=SC2029
on() {
  { cat <<'LIB'
failed=0
# A failure prints the check's last line of output, or its command if it printed nothing.
check() { name=$1; shift
  if out=$("$@" 2>&1); then echo "ok $name"
  else why=$(printf '%s\n' "$out" | tail -n1); echo "FAIL $name: ${why:-$*}"; failed=$((failed + 1)); fi; }
# Every running dropbear has -s (no password logins), whatever uci says.
ssh_key_only() { d=$(pgrep -fa '^/usr/sbin/dropbear') && ! echo "$d" | grep -qvE ' -s( |$)'; }
clock() { d=$(( $(date +%s) - NOW )); [ "${d#-}" -lt 60 ]; }
LIB
    cat; echo "exit \$failed"; } |
    ssh -i "$HOME/.ssh/homelab" -o BatchMode=yes -o ConnectTimeout=5 "root@$1" "NOW=$(date +%s) sh -s"
}

echo "# er605"
on 192.168.0.1 <<'EOF'
first=$(mwan3 interfaces | awk '/ is online/ {print $2; exit}')
check wan_online [ -n "$first" ]
check failover_uses_first_online sh -c "mwan3 policies | awk '/^failover:/ {getline; print; exit}' | grep -qx ' $first (100%)'"
mwan3 interfaces | grep 'interface wan_' | grep -v ' is online' | sed 's/^ */note down: /'

check resolves nslookup one.one.one.one 127.0.0.1
check pings ping -c3 -W2 1.1.1.1  # passes on any reply: one lost packet is not an outage
# Only the two DoH proxies upstream ("/domain/" with no server is answered locally; "/domain/addr" forwards, so it
# must fail), no plain fallback from resolv.conf, and both proxies listening.
check dns_only_via_doh sh -c '[ "$(uci get dhcp.@dnsmasq[0].server | tr " " "\n" | grep -v "^/.*/\$" | sort | xargs)" = "127.0.0.1#5053 127.0.0.1#5054" ]'
check dnsmasq_noresolv sh -c '[ "$(uci -q get dhcp.@dnsmasq[0].noresolv)" = 1 ]'
check doh_5053_listens sh -c 'netstat -lnu | grep -q " 127.0.0.1:5053 "'
check doh_5054_listens sh -c 'netstat -lnu | grep -q " 127.0.0.1:5054 "'

rt=/var/run/adblock/adblock.runtime.json
check adblock_enabled sh -c "[ \"\$(jsonfilter -i $rt -e @.adblock_status)\" = enabled ]"
check adblock_over_50k sh -c "[ \"\$(jsonfilter -i $rt -e @.blocked_domains | tr -cd 0-9)\" -gt 50000 ]"
check adblock_exempts_jio_stb sh -c 'nft list set inet adblock mac_allow | grep -q 20:51:f5:bc:73:88'

# name mac ip: every DHCP reservation, each in one host section.
while read -r n mac ip; do
  sec=$(uci show dhcp | sed -n "s/^\(dhcp\.[^.]*\)\.name='$n'\$/\1/p")
  check "reservation_$n" sh -c "[ \"\$(uci -q get $sec.mac)\" = $mac ] && [ \"\$(uci -q get $sec.ip)\" = $ip ]"
done <<R
daredevil 14:b5:cd:59:32:2d 192.168.0.5
devil 04:7c:16:e5:37:06 192.168.0.4
eap225 3c:6a:d2:d2:d4:5e 192.168.0.2
jio-stb 20:51:f5:bc:73:88 192.168.0.7
old-devil 3c:52:82:b9:0d:8b 192.168.0.103
oneplus c6:11:0a:af:13:50 192.168.0.3
satan e8:47:3a:fc:2f:3f 192.168.0.8
R

check jio_stb_rule sh -c '[ "$(uci -q get mwan3.device_jio_stb.src_ip)" = 192.168.0.7 ] && [ "$(uci -q get mwan3.device_jio_stb.use_policy)" = prefer_jio ]'
check prefer_jio_first sh -c '[ "$(uci -q get mwan3.prefer_jio.use_member | cut -d" " -f1)" = wan_jio_m1 ]'
check no_odhcpd sh -c '! pgrep odhcpd'
# Tailscale (plan step 10): logged in, the LAN's route approved, its rules placed after mwan3's (risks 3, 4).
check tailscale_running sh -c 'tailscale status --json | jsonfilter -e @.BackendState | grep -qx Running'
check tailscale_routes_lan sh -c 'tailscale status --json | jsonfilter -e "@.Self.PrimaryRoutes[*]" | grep -qx 192.168.0.0/24'
check tailscale_after_mwan3 sh -c 'ip rule | grep -q "^1310:"'
check tailscale_routes_peers sh -c 'ip route show table 52 | grep -q "^100.100.100.100 dev tailscale0"'  # emptied by mwan3 restart (risk 4)
# Not pidof: the tailscale command is the same binary, so it would match a running one too.
check tailscale_oom_first sh -c '[ "$(cat /proc/$(pgrep -f "^/usr/sbin/tailscaled --port")/oom_score_adj)" = 1000 ]'
check ssh_key_only ssh_key_only
check clock clock
EOF
a=$?

echo "# eap225"
on 192.168.0.2 <<'EOF'
check two_radios_up sh -c '[ "$(ubus call network.wireless status | jsonfilter -e "@[*].up" | xargs)" = "true true" ]'
check one_ssid sh -c '[ "$(ubus call network.wireless status | jsonfilter -e "@[*].interfaces[*].config.ssid" | sort -u | wc -l)" -eq 1 ]'
check no_dnsmasq sh -c '! pgrep dnsmasq'
check no_odhcpd sh -c '! pgrep odhcpd'
# eap225 is a LAN client of er605: ads refused, other names answered.
check lan_ads_blocked sh -c 'nslookup googlesyndication.com 192.168.0.1 | grep -q NXDOMAIN'
check lan_resolves nslookup one.one.one.one 192.168.0.1
check ssh_key_only ssh_key_only
check clock clock
EOF
b=$?

[ $a -eq 0 ] && [ $b -eq 0 ]
