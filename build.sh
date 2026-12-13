#!/bin/sh
# Builds for one device in OpenWrt's Image Builder container (docs/plan.md, steps 6-9).
#   ./build.sh <er605|eap225> manifest   the packages an image would hold, into out/<host>.manifest
set -eu

usage="usage: ./build.sh <er605|eap225> manifest"
host=${1:?$usage}
action=${2:?$usage}

case $host in
  er605)
    image=docker.io/openwrt/imagebuilder@sha256:7afdc8f01936fcc36a64dc57039e04872e4d143e0490fa6aa400bc106c54623d
    profile=tplink_er605-v2 ;;
  eap225)
    image=docker.io/openwrt/imagebuilder@sha256:9c70f59aa3863658d506b9ac49e48f5a1f9f2a2bb961df6fa2e4a0094a9e4fc3
    profile=tplink_eap225-v4 ;;
  *) echo "$usage" >&2; exit 2 ;;
esac

# The ai toolbox has no podman; the host's is reached through host-spawn.
podman=podman
command -v podman >/dev/null 2>&1 || podman="host-spawn podman"

packages=$(grep -v '^#' "packages/$host.txt" | xargs)
mkdir -p out

case $action in
  manifest)
    $podman run --rm "$image" make manifest PROFILE="$profile" PACKAGES="$packages" > "out/$host.manifest" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
echo "out/$host.$action"
