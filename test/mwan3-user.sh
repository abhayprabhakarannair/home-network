#!/bin/sh
# Self-check for files/er605/etc/mwan3.user's route-metric move (plan step 10b, risk 2), with a stub `ip` that
# keeps the main table's default routes in a file. Rule 1310 and table 52 are reported present, so the Tailscale
# part does nothing.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export ROUTES="$tmp/routes"
cat > "$tmp/ip" <<'STUB'
#!/bin/sh
# Lines in $ROUTES: "<dev> default via <gw> proto static [src <ip>] metric <n>".
case "$*" in
  rule) echo "1310:	from all fwmark 0x80000/0xff0000 lookup main" ;;
  "route show table 52") echo "100.100.100.100 dev tailscale0" ;;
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
echo "ok mwan3.user"
