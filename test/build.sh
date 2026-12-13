#!/bin/sh
# Self-check for build.sh: a stub podman records its arguments. Runs in a temporary copy, so out/ is untouched.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cp -r "$repo/build.sh" "$repo/packages" "$tmp/"
mkdir "$tmp/bin"
cat > "$tmp/bin/podman" <<'STUB'
#!/bin/sh
[ -z "${FAIL:-}" ] || exit 3
echo "$@"
STUB
chmod +x "$tmp/bin/podman"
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
echo "ok build.sh"
