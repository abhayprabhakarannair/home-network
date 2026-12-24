#!/bin/sh
# Builds for one device in OpenWrt's Image Builder container (docs/plan.md, steps 6-9).
#   ./build.sh <er605|eap225> manifest   the packages an image would hold, into out/<host>.manifest
#   ./build.sh <er605|eap225> image      the sysupgrade image from files/<host>/ minus the rendered files, into out/<host>-bin/
#   ./build.sh <er605|eap225> archive    the sysupgrade -f archive, into out/<host>-archive.tar.gz (0600: holds secrets):
#                                        the rendered files, the device's shadow and host keys, and the stamp
set -eu

usage="usage: ./build.sh <er605|eap225> <manifest|image|archive>"
host=${1:?$usage}
action=${2:?$usage}
cd "$(dirname "$(readlink -f "$0")")"

case $host in
  er605)
    image=docker.io/openwrt/imagebuilder@sha256:7afdc8f01936fcc36a64dc57039e04872e4d143e0490fa6aa400bc106c54623d
    profile=tplink_er605-v2
    ip=192.168.0.1
    render= ;;
  eap225)
    image=docker.io/openwrt/imagebuilder@sha256:9c70f59aa3863658d506b9ac49e48f5a1f9f2a2bb961df6fa2e4a0094a9e4fc3
    profile=tplink_eap225-v4
    ip=192.168.0.2
    # file under files/<host>/=the secrets.sops.yaml names substituted into it
    render="etc/config/wireless=WIFI_KEY" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac

# The ai toolbox has no podman; the host's is reached through host-spawn.
command -v podman >/dev/null 2>&1 || podman() { host-spawn podman "$@"; }

# Writes base (the device's own files) + the listed files/<host>/ files rendered + the stamp.
# Named secrets are substituted with string.Template; other $names are kept.
# shellcheck disable=SC2016 # Python source: its $ are literal
archive_py='
import io, json, os, re, string, sys, tarfile, time
secrets = json.load(sys.stdin)
base, files, out, *render = sys.argv[1:]
names = dict((p, n.split(",")) for p, n in (r.split("=") for r in render))
over = {}
for rel, ns in names.items():
    text = open(os.path.join(files, rel)).read()
    vals = {}
    for n in ns:
        if not secrets.get(n): sys.exit(f"{rel}: {n} is unset in secrets.sops.yaml")
        if not re.search(rf"\$({n}\b|\{{{n}\}})", text): sys.exit(f"{rel}: no ${n} to substitute")
        vals[n] = secrets[n].replace("\x27", "\x27\\\x27\x27")  # shortcut: escapes for a UCI single-quoted value, the only kind of template so far
    text = string.Template(text).safe_substitute(vals)
    for n in vals:
        if re.search(rf"\$({n}\b|\{{{n}\}})", text): sys.exit(f"{rel}: ${n} left after rendering")
    over[rel] = text.encode()
now = int(time.time())
over["etc/home-network.stamp"] = f"{now}\n".encode()  # risk 9: sysfixtime sets the clock from the newest file in /etc
def add(dst, ti, data):
    ti.size, ti.mtime = len(data), now
    dst.addfile(ti, io.BytesIO(data))
tmp = out + ".tmp"
with tarfile.open(base) as src, tarfile.open(fileobj=os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "wb"), mode="w:gz") as dst:
    for m in src.getmembers():
        if m.name.lstrip("./") in over: sys.exit(f"{m.name}: both rendered and taken from the device")
        dst.addfile(m, src.extractfile(m) if m.isfile() else None)
    for rel, data in over.items():
        ti = tarfile.TarInfo(rel); ti.mode = 0o600
        add(dst, ti, data)
os.replace(tmp, out)
'

packages=$(grep -v '^#' "packages/$host.txt" | xargs)
mkdir -p out

case $action in
  manifest)
    podman run --rm "$image" make manifest PROFILE="$profile" PACKAGES="$packages" > "out/$host.manifest"
    echo "out/$host.manifest" ;;
  image)
    # git keeps no modes, and rendered files hold secrets: they go in the archive, never the image.
    rm -rf "out/files-$host" "out/$host-bin"
    cp -R "files/$host" "out/files-$host"
    for r in $render; do rm "out/files-$host/${r%%=*}"; done
    [ ! -d "out/files-$host/etc/dropbear" ] || chmod 700 "out/files-$host/etc/dropbear"
    [ ! -f "out/files-$host/etc/dropbear/authorized_keys" ] || chmod 600 "out/files-$host/etc/dropbear/authorized_keys"
    [ ! -f "out/files-$host/etc/crontabs/root" ] || chmod 600 "out/files-$host/etc/crontabs/root"
    # Root in a rootless container is this user, so it can write out/.
    podman run --rm --user root -v "$PWD/out:/out:z" "$image" \
      make image PROFILE="$profile" PACKAGES="$packages" FILES="/out/files-$host" BIN_DIR="/out/$host-bin"
    bin=$(ls "out/$host-bin/"*-squashfs-sysupgrade.bin)
    (cd "out/$host-bin" && sha256sum "${bin##*/}" > "${bin##*/}.sha256")
    echo "$bin" ;;
  archive)
    : "${SOPS_AGE_SSH_PRIVATE_KEY_FILE:=$HOME/.ssh/homelab}"
    export SOPS_AGE_SSH_PRIVATE_KEY_FILE
    umask 077
    base=$(mktemp)
    trap 'rm -f "$base"' EXIT
    # The device's own: root's password hash, its SSH host keys (known_hosts stays valid) and tailscaled's state if any.
    # shellcheck disable=SC2016 # $(ls …) runs on the device
    ssh -i ~/.ssh/homelab -o BatchMode=yes "root@$ip" 'cd / && tar czf - etc/shadow etc/dropbear/dropbear_*_host_key $(ls etc/tailscale/tailscaled.state 2>/dev/null)' > "$base"
    # Secrets reach Python on stdin, never in argv or the environment.
    # shellcheck disable=SC2086 # $render is a list of words
    sops -d --output-type json secrets.sops.yaml | python3 -I -c "$archive_py" "$base" "files/$host" "out/$host-archive.tar.gz" $render
    echo "out/$host-archive.tar.gz" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
