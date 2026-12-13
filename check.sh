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
wanpref-probe 02:00:00:00:00:fe 192.168.0.254
R

check jio_stb_rule sh -c '[ "$(uci -q get mwan3.device_jio_stb.src_ip)" = 192.168.0.7 ] && [ "$(uci -q get mwan3.device_jio_stb.use_policy)" = prefer_jio ]'
check prefer_jio_first sh -c '[ "$(uci -q get mwan3.prefer_jio.use_member | cut -d" " -f1)" = wan_jio_m1 ]'
check no_odhcpd sh -c '! pgrep odhcpd'
check warden_running /etc/init.d/warden running

# ISP switching (homelab's verify.yml, ported). They change router state and put it back. BusyBox has no su:
# as_warden runs Python on stdin with warden's uid (200), after helpers for wanpref's ubus calls.
as_warden() { { cat <<'PY'
import json, os, subprocess
os.setgid(200)
os.setuid(200)
def call(method, args):
    out = subprocess.run(["ubus", "call", "wanpref", method, json.dumps(args)],
                         capture_output=True, text=True, check=True).stdout
    return json.loads(out)
probe = "192.168.0.254"
PY
  cat; } | python3 -; }

# Callable by warden; refuses a non-LAN address and an unreserved one (except "auto"); overrides readable.
wanpref_set() { as_warden <<'PY'
assert call("set", {"ip": "198.51.100.1", "isp": "auto"}) == {"error": "not a LAN address"}, "non-LAN accepted"
unreserved = "192.168.0.253"
assert call("set", {"ip": unreserved, "isp": "bsnl"}) == {"error": "not a reserved address"}, "unreserved accepted"
assert call("set", {"ip": unreserved, "isp": "auto"}) == {"ip": unreserved, "isp": "auto"}, "auto refused"
try:
    assert call("set", {"ip": probe, "isp": "bsnl"}) == {"ip": probe, "isp": "bsnl"}, "probe override refused"
    assert open(f"/tmp/wanpref/{probe}").read().strip() == "bsnl", "override file wrong"
    for name in os.listdir("/tmp/wanpref"):
        open(os.path.join("/tmp/wanpref", name)).read()
finally:
    call("set", {"ip": probe, "isp": "auto"})
PY
}

# An override to an ISP reported degraded is suspended, and returns when it recovers.
wanpref_degraded() { as_warden <<'PY'
def routed(ip):
    rules = subprocess.run(["ip", "rule", "show"], capture_output=True, text=True, check=True).stdout
    return f"from {ip} lookup" in rules
def online(name):
    try:
        return open(f"/var/run/mwan3track/wan_{name}/STATUS").read().strip() == "online"
    except FileNotFoundError:
        return False
isp = next(name for name in ["bsnl", "railwire", "jio"] if online(name))
try:
    before = open("/tmp/wanpref-degraded").read().split()
except FileNotFoundError:
    before = []
assert call("degraded", {"isps": ["nosuchisp"]}) == {"error": "unknown isp"}, "unknown ISP accepted"
try:
    call("degraded", {"isps": [i for i in before if i != isp]})
    assert call("set", {"ip": probe, "isp": isp}) == {"ip": probe, "isp": isp}, "probe override refused"
    assert routed(probe), "override not applied"
    assert call("degraded", {"isps": [isp]}) == {"isps": [isp]}, "degraded list refused"
    assert not routed(probe), "override kept while degraded"
    call("degraded", {"isps": []})
    assert routed(probe), "override not restored after recovery"
finally:
    call("set", {"ip": probe, "isp": "auto"})
    call("degraded", {"isps": before})
PY
}

# wanpref-sync (as root) deletes an override for an unreserved address and keeps a reserved one.
wanpref_sync() {
  unreserved=/tmp/wanpref/192.168.0.253 probe=/tmp/wanpref/192.168.0.254 status=0
  mkdir -p /tmp/wanpref && echo bsnl > "$unreserved" && echo bsnl > "$probe" ||
    { echo "could not write test overrides"; status=1; }
  /usr/libexec/wanpref-sync || { echo "wanpref-sync failed"; status=1; }
  [ ! -e "$unreserved" ] || { echo "kept $unreserved"; status=1; }
  [ -e "$probe" ] || { echo "deleted $probe"; status=1; }
  rm -f "$unreserved" "$probe"
  /usr/libexec/wanpref-sync || { echo "cleanup wanpref-sync failed"; status=1; }
  return $status
}

check wanpref_set wanpref_set
check wanpref_degraded wanpref_degraded
check wanpref_sync wanpref_sync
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
check clock clock
EOF
b=$?

[ $a -eq 0 ] && [ $b -eq 0 ]
