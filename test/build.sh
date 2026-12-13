#!/bin/sh
# Self-check for build.sh: stubs for podman (records its arguments), ssh (a fake backup) and sops (dummy secrets). Runs in a temporary copy, so out/ is untouched.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cp -r "$repo/build.sh" "$repo/packages" "$repo/files" "$tmp/"
mkdir "$tmp/bin"
cat > "$tmp/bin/podman" <<'STUB'
#!/bin/sh
[ -z "${FAIL:-}" ] || exit 3
echo "$@"
STUB
cat > "$tmp/bin/ssh" <<'STUB'
#!/bin/sh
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
if FAIL=1 ./build.sh er605 manifest >/dev/null 2>&1; then echo "FAIL: a failing container did not fail the build"; exit 1; fi
if ./build.sh nosuchhost manifest >/dev/null 2>&1; then echo "FAIL: an unknown host was accepted"; exit 1; fi
if ./build.sh er605 nosuchaction >/dev/null 2>&1; then echo "FAIL: an unknown action was accepted"; exit 1; fi

# archive: a fake backup with a secret file and the live wireless; the template gains an unlisted $OTHER.
export BASE="$tmp/base.tar.gz"
python3 -I - "$BASE" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w:gz") as t:
    for name, mode, data in [("etc/shadow", 0o600, b"root:x\n"), ("etc/config/wireless", 0o644, b"live\n")]:
        ti = tarfile.TarInfo(name); ti.mode, ti.size = mode, len(data); t.addfile(ti, io.BytesIO(data))
PY
# shellcheck disable=SC2016 # a literal $OTHER, which rendering must keep
printf "\toption note '%s'\n" '$OTHER' >> files/eap225/etc/config/wireless
printf 'echo $$\n' > files/eap225/etc/pid.sh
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
assert m["etc/shadow"].mode == 0o600 and read("etc/shadow") == "root:x\n", "a backup file changed"
assert "etc/pid.sh" in m, "files/eap225 not added"
assert read("etc/pid.sh") == "echo $$\n", "an unlisted file was rendered"
assert int(read("etc/home-network.stamp")) == m["etc/home-network.stamp"].mtime, "stamp wrong"
PY
if NOKEY=1 ./build.sh eap225 archive >/dev/null 2>&1; then echo "FAIL: a missing secret did not fail the archive"; exit 1; fi
# shellcheck disable=SC2016 # matches the literal $WIFI_KEY
sed -i 's/\$WIFI_KEY/plain/' files/eap225/etc/config/wireless
if ./build.sh eap225 archive >/dev/null 2>&1; then echo "FAIL: a template without \$WIFI_KEY was accepted"; exit 1; fi
echo "ok build.sh"
