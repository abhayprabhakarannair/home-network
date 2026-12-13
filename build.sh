#!/bin/sh
# Builds for one device in OpenWrt's Image Builder container (docs/plan.md, steps 6-9).
#   ./build.sh <er605|eap225> manifest   the packages an image would hold, into out/<host>.manifest
#   ./build.sh <er605|eap225> archive    the sysupgrade -f archive, into out/<host>-archive.tar.gz (0600: holds secrets)
set -eu

usage="usage: ./build.sh <er605|eap225> <manifest|archive>"
host=${1:?$usage}
action=${2:?$usage}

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

# Writes base + files/<host>/ (named secrets substituted with string.Template, other $names kept) + the stamp.
# shellcheck disable=SC2016 # Python source: its $ are literal
archive_py='
import io, json, os, re, string, sys, tarfile, time
secrets = json.load(sys.stdin)
base, files, out, *render = sys.argv[1:]
names = dict((p, n.split(",")) for p, n in (r.split("=") for r in render))
over = {}
for root, _, fs in os.walk(files):
    for f in fs:
        rel = os.path.relpath(os.path.join(root, f), files)
        text = open(os.path.join(root, f)).read()
        vals = {}
        for n in names.get(rel, []):
            if not secrets.get(n): sys.exit(f"{rel}: {n} is unset in secrets.sops.yaml")
            if not re.search(rf"\$({n}\b|\{{{n}\}})", text): sys.exit(f"{rel}: no ${n} to substitute")
            vals[n] = secrets[n].replace("\x27", "\x27\\\x27\x27")  # shortcut: escapes for a UCI single-quoted value, the only kind of template so far
        if vals: text = string.Template(text).safe_substitute(vals)  # only listed files: Template turns $$ into $
        for n in vals:
            if re.search(rf"\$({n}\b|\{{{n}\}})", text): sys.exit(f"{rel}: ${n} left after rendering")
        over[rel] = text.encode()
for p in names:
    if p not in over: sys.exit(f"{p}: listed for rendering but not in {files}")
now = int(time.time())
over["etc/home-network.stamp"] = f"{now}\n".encode()  # risk 9: sysfixtime sets the clock from the newest file in /etc
def add(dst, ti, data):
    ti.size, ti.mtime = len(data), now
    dst.addfile(ti, io.BytesIO(data))
tmp = out + ".tmp"
with tarfile.open(base) as src, tarfile.open(fileobj=os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "wb"), mode="w:gz") as dst:
    for m in src.getmembers():
        rel = m.name.lstrip("./")
        if rel in over: add(dst, m, over.pop(rel))
        else: dst.addfile(m, src.extractfile(m) if m.isfile() else None)
    for rel, data in over.items():
        ti = tarfile.TarInfo(rel); ti.mode = 0o644
        add(dst, ti, data)
os.replace(tmp, out)
'

packages=$(grep -v '^#' "packages/$host.txt" | xargs)
mkdir -p out

case $action in
  manifest)
    podman run --rm "$image" make manifest PROFILE="$profile" PACKAGES="$packages" > "out/$host.manifest"
    echo "out/$host.manifest" ;;
  archive)
    : "${SOPS_AGE_SSH_PRIVATE_KEY_FILE:=$HOME/.ssh/homelab}"
    export SOPS_AGE_SSH_PRIVATE_KEY_FILE
    umask 077
    base=$(mktemp)
    trap 'rm -f "$base"' EXIT
    # shortcut: the live backup is the base (step 7's rehearsal); step 8 builds from files/ alone.
    ssh -i ~/.ssh/homelab -o BatchMode=yes "root@$ip" 'sysupgrade -b -' > "$base"
    # Secrets reach Python on stdin, never in argv or the environment.
    # shellcheck disable=SC2086 # $render is a list of words
    sops -d --output-type json secrets.sops.yaml | python3 -I -c "$archive_py" "$base" "files/$host" "out/$host-archive.tar.gz" $render
    echo "out/$host-archive.tar.gz" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
