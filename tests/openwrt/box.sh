#!/bin/sh
# Isolated copies of the official OpenWrt system, for tests on a Linux PC.
#   box.sh prepare              download and unpack OpenWrt with its network tools
#   box.sh run NAME COMMAND...  run a command, offline, in a fresh copy called NAME
# Needs bubblewrap (bwrap) and curl. Everything stays in .backup-scratch/openwrt.
# Nothing there is deleted automatically (about 300 MB per test run): delete that folder when done.
set -eu
SRC=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
WORK=$SRC/.backup-scratch/openwrt
RELEASE=25.12.6
SUM=55e52bb34de582a1ebe56bd50f94ff54ac7c77f5bca9cae807656d1930456da4
FILE=openwrt-$RELEASE-x86-64-rootfs.tar.gz
box() {
    root=$1 network=$2; shift 2
    exec bwrap --unshare-user --uid 0 --gid 0 --unshare-pid --unshare-uts --hostname OpenWrt \
        --cap-add ALL --die-with-parent $network --bind "$root" / --proc /proc --dev /dev \
        --tmpfs /tmp --ro-bind "$SRC" /src --clearenv \
        --setenv PATH /usr/sbin:/usr/bin:/sbin:/bin --setenv HOME /root --setenv TERM xterm "$@"
}
case "${1:-}" in
    prepare)
        [ ! -f "$WORK/ready" ] || exit 0
        [ ! -e "$WORK" ] || { echo "Unfinished download. Delete $WORK and try again." >&2; exit 1; }
        mkdir -p "$WORK/base"
        curl -fsS -o "$WORK/$FILE" "https://downloads.openwrt.org/releases/$RELEASE/targets/x86/64/$FILE"
        echo "$SUM  $WORK/$FILE" | sha256sum -c - >/dev/null
        tar -xzf "$WORK/$FILE" -C "$WORK/base" --exclude='./dev/*'
        (box "$WORK/base" '' sh -c 'mkdir -p /tmp/lock /tmp/run; echo "nameserver 1.1.1.1" > /tmp/resolv.conf
            apk update >/dev/null && apk add drill curl openssl-util mtr-nojson ethtool conntrack ip-full tc-tiny >/dev/null')
        touch "$WORK/ready";;
    run)
        name=$2; shift 2
        [ ! -e "$WORK/$name" ] || { echo "Already used: $WORK/$name" >&2; exit 1; }
        cp -a "$WORK/base" "$WORK/$name"
        box "$WORK/$name" --unshare-net "$@";;
    *) sed -n '2,6p' "$0"; exit 2;;
esac
