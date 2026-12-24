#!/bin/sh
# Self-check for files/er605/etc/mwan3.user (plan step 10b): the route-metric move (risk 2), with a stub `ip` that
# keeps the main table's default routes in a file, and the Tailscale restart (risks 3 and 4), at the end.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export ROUTES="$tmp/routes"
cat > "$tmp/ip" <<'STUB'
#!/bin/sh
# Lines in $ROUTES: "<dev> default via <gw> proto static [src <ip>] metric <n>".
case "$*" in
  rule) [ -n "${NORULE:-}" ] || echo "1310:	from all fwmark 0x80000/0xff0000 lookup main" ;;
  "route show table 52") [ -n "${NOTABLE:-}" ] || echo "100.100.100.100 dev tailscale0" ;;
  "route show default dev "*) sed -n "s/^$5 //p" "$ROUTES" ;;
  "route add default via "*)
    [ -z "${FAILADD:-}" ] || exit 2
    gw=$5 dev=$7; shift 7; echo "$dev default via $gw $*" >> "$ROUTES" ;;
  "route del default via "*) grep -v "^$7 default via $5 .* metric $9\$" "$ROUTES" > "$ROUTES.new" || true; mv "$ROUTES.new" "$ROUTES" ;;
  *) echo "ip stub: unexpected: $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$tmp/ip"
run() { env -i ACTION="$1" INTERFACE=wan_x DEVICE="$2" PATH="$tmp:/usr/bin:/bin" FAILADD="${FAILADD:-}" ROUTES="$ROUTES" \
  sh "$repo/files/er605/etc/mwan3.user"; }
want() { [ "$(cat "$ROUTES")" = "$1" ] || { printf 'FAIL %s:\n%s\nwanted:\n%s\n' "$2" "$(cat "$ROUTES")" "$1"; exit 1; }; }

printf '%s\n' "lan3 default via 192.168.31.1 proto static src 192.168.31.13 metric 30" > "$ROUTES"
run disconnected lan3
want "lan3 default via 192.168.31.1 proto static src 192.168.31.13 metric 130" "disconnected moves the route back"
run disconnected lan3
want "lan3 default via 192.168.31.1 proto static src 192.168.31.13 metric 130" "a second disconnected changes nothing"
run connected lan3
want "lan3 default via 192.168.31.1 proto static src 192.168.31.13 metric 30" "connected restores it"
run connected lan3
want "lan3 default via 192.168.31.1 proto static src 192.168.31.13 metric 30" "a second connected changes nothing"
FAILADD=1 run disconnected lan3 || true
want "lan3 default via 192.168.31.1 proto static src 192.168.31.13 metric 30" "a failed add keeps the old route"
printf '%s\n' "lan2 default via 192.168.51.1 proto static metric 20" > "$ROUTES"
run disconnected lan2
want "lan2 default via 192.168.51.1 proto static metric 120" "a route without src"
: > "$ROUTES"
run disconnected wan1
want "" "no route (link down): nothing added"

# Tailscale: a copy with its marker, clock and restart command stubbed; the restart runs in the foreground.
sed "s#/tmp/mwan3-tailscale-restarted#$tmp/marker#; s#/proc/uptime#$tmp/uptime#; s#/etc/init.d/tailscale restart &#echo x >> $tmp/restarts;#" \
  "$repo/files/er605/etc/mwan3.user" > "$tmp/user"
# shellcheck disable=SC2016 # expands in the stub
printf '#!/bin/sh\nexit "${LOGGEDOUT:-0}"\n' > "$tmp/tailscale"; chmod +x "$tmp/tailscale"
# restarts <expected total> <what> <uptime> <action> [VAR=value ...]
: > "$tmp/restarts"
restarts() { n=$1 what=$2; echo "$3.00 0" > "$tmp/uptime"; action=$4; shift 4
  env -i ACTION="$action" INTERFACE=wan_x DEVICE=wan1 PATH="$tmp:/usr/bin:/bin" ROUTES="$ROUTES" "$@" sh "$tmp/user"
  [ "$(wc -l < "$tmp/restarts")" -eq "$n" ] || { echo "FAIL tailscale, $what: $(wc -l < "$tmp/restarts") restarts, wanted $n"; exit 1; }; }
restarts 0 "rule and table present" 40 connected
restarts 0 "logged out" 40 connected NORULE=1 LOGGEDOUT=1
restarts 0 "not a connected event" 40 disconnected NORULE=1
restarts 1 "rule 1310 missing, soon after boot" 41 connected NORULE=1
restarts 1 "again within a minute" 100 connected NORULE=1
restarts 2 "table 52 empty, a minute later" 101 connected NOTABLE=1
[ -f "$tmp/marker" ] || { echo "FAIL tailscale: the marker path is not stubbed"; exit 1; }
echo "ok mwan3.user"
