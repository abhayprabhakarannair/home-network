#!/bin/sh
# Self-check for build.sh: stubs for podman (records its arguments), ssh (a fake backup) and sops (dummy secrets). Runs in a temporary copy, so out/ is untouched.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cp -R "$repo/build.sh" "$repo/packages" "$repo/files" "$tmp/"
mkdir "$tmp/bin"
cat > "$tmp/bin/podman" <<'STUB'
#!/bin/sh
[ -z "${FAIL:-}" ] || exit 3
for a; do case $a in BIN_DIR=/out/*) d=out/${a#BIN_DIR=/out/}; mkdir -p "$d"; touch "$d/x-squashfs-sysupgrade.bin" ;; esac; done
echo "$@"
STUB
cat > "$tmp/bin/ssh" <<'STUB'
#!/bin/sh
echo "$@" > "$BASE.cmd"
cat "$BASE"
STUB
cat > "$tmp/bin/sops" <<'STUB'
#!/bin/sh
if [ -n "${NOKEY:-}" ]; then echo '{}'; else echo '{"WIFI_KEY": "dum'"'"'my-key"}'; fi
STUB
chmod +x "$tmp/bin/podman" "$tmp/bin/ssh" "$tmp/bin/sops"
cd "$tmp"
export PATH="$tmp/bin:$PATH"

for host in er605 eap225; do
  profile=$(case $host in er605) echo tplink_er605-v2 ;; eap225) echo tplink_eap225-v4 ;; esac)
  ./build.sh "$host" manifest >/dev/null
  args=$(cat "out/$host.manifest")
  case $args in *"run --rm docker.io/openwrt/imagebuilder@sha256:"*) ;; *) echo "FAIL $host: no pinned image: $args"; exit 1 ;; esac
  case $args in *"make manifest PROFILE=$profile "*) ;; *) echo "FAIL $host: wrong profile: $args"; exit 1 ;; esac
  want="PACKAGES=$(grep -v '^#' "packages/$host.txt" | xargs)"
  case $args in *"$want") ;; *) echo "FAIL $host: wrong packages: $args"; exit 1 ;; esac
  case $args in *"#"*) echo "FAIL $host: a comment reached PACKAGES"; exit 1 ;; esac
done
# From another directory, through a link: the same packages.
rm out/er605.manifest
(cd "$tmp/bin" && ln -s ../build.sh link && ./link er605 manifest >/dev/null)
case $(cat out/er605.manifest) in *"PACKAGES=$(grep -v '^#' packages/er605.txt | xargs)") ;; *) echo "FAIL: wrong packages when run from another directory"; exit 1 ;; esac
if FAIL=1 ./build.sh er605 manifest >/dev/null 2>&1; then echo "FAIL: a failing container did not fail the build"; exit 1; fi
if ./build.sh nosuchhost manifest >/dev/null 2>&1; then echo "FAIL: an unknown host was accepted"; exit 1; fi
if ./build.sh er605 nosuchaction >/dev/null 2>&1; then echo "FAIL: an unknown action was accepted"; exit 1; fi

# image: FILES is files/eap225 without the rendered wireless, with dropbear's modes set.
args=$(./build.sh eap225 image)
case $args in *"make image PROFILE=tplink_eap225-v4 "*"FILES=/out/files-eap225 BIN_DIR=/out/eap225-bin"*) ;; *) echo "FAIL image: $args"; exit 1 ;; esac
[ ! -e out/files-eap225/etc/config/wireless ] || { echo "FAIL: wireless (a secret) staged for the image"; exit 1; }
[ -f out/files-eap225/etc/config/network ] || { echo "FAIL: network not staged"; exit 1; }
[ "$(stat -c %a out/files-eap225/etc/dropbear) $(stat -c %a out/files-eap225/etc/dropbear/authorized_keys)" = "700 600" ] || { echo "FAIL: dropbear modes"; exit 1; }
[ -f out/eap225-bin/x-squashfs-sysupgrade.bin.sha256 ] || { echo "FAIL: no sha256 beside the image"; exit 1; }
args=$(./build.sh er605 image)
case $args in *"make image PROFILE=tplink_er605-v2 "*"FILES=/out/files-er605 BIN_DIR=/out/er605-bin"*) ;; *) echo "FAIL er605 image: $args"; exit 1 ;; esac
[ "$(stat -c %a out/files-er605/etc/crontabs/root)" = 600 ] || { echo "FAIL: er605 crontab mode"; exit 1; }

# archive: the device's shadow and host key, the rendered wireless, the stamp; the template gains an unlisted $OTHER.
export BASE="$tmp/base.tar.gz"
python3 -I - "$BASE" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w:gz") as t:
    for name, mode, data in [("etc/shadow", 0o600, b"root:x\n"), ("etc/dropbear/dropbear_ed25519_host_key", 0o600, b"hk\n")]:
        ti = tarfile.TarInfo(name); ti.mode, ti.size = mode, len(data); t.addfile(ti, io.BytesIO(data))
PY
# shellcheck disable=SC2016 # a literal $OTHER, which rendering must keep
printf "\toption note '%s'\n" '$OTHER' >> files/eap225/etc/config/wireless
./build.sh eap225 archive >/dev/null
[ "$(stat -c %a out/eap225-archive.tar.gz)" = 600 ] || { echo "FAIL: archive is not 0600"; exit 1; }
python3 -I - out/eap225-archive.tar.gz <<'PY'
import sys, tarfile
t = tarfile.open(sys.argv[1]); m = {i.name: i for i in t.getmembers()}
read = lambda n: t.extractfile(n).read().decode()
w = read("etc/config/wireless")
want = open("files/eap225/etc/config/wireless").read().replace("$WIFI_KEY", "dum'\\''my-key")
assert w == want, "wireless is not the repository's file with WIFI_KEY substituted (UCI-escaped)"
assert w.count("'dum'\\''my-key'") == 2 and "'$OTHER'" in w, "key not escaped, or an unlisted $name was touched"
assert sorted(m) == ["etc/config/wireless", "etc/dropbear/dropbear_ed25519_host_key", "etc/home-network.stamp", "etc/shadow"], sorted(m)
assert m["etc/config/wireless"].mode == 0o600, "wireless (the Wi-Fi key) is not 0600"
assert m["etc/shadow"].mode == 0o600 and read("etc/shadow") == "root:x\n", "a device file changed"
assert int(read("etc/home-network.stamp")) == m["etc/home-network.stamp"].mtime, "stamp wrong"
PY
# er605 renders nothing: the archive is the device's files and the stamp.
./build.sh er605 archive >/dev/null
grep -q 'etc/tailscale/tailscaled.state 2>/dev/null' "$BASE.cmd" || { echo "FAIL: the archive does not copy tailscaled's state when present"; exit 1; }
python3 -I -c 'import sys, tarfile; n = sorted(tarfile.open(sys.argv[1]).getnames()); assert n == ["etc/dropbear/dropbear_ed25519_host_key", "etc/home-network.stamp", "etc/shadow"], n' out/er605-archive.tar.gz
if NOKEY=1 ./build.sh eap225 archive >/dev/null 2>&1; then echo "FAIL: a missing secret did not fail the archive"; exit 1; fi
# shellcheck disable=SC2016 # matches the literal $WIFI_KEY
sed -i 's/\$WIFI_KEY/plain/' files/eap225/etc/config/wireless
if ./build.sh eap225 archive >/dev/null 2>&1; then echo "FAIL: a template without \$WIFI_KEY was accepted"; exit 1; fi
echo "ok build.sh"
