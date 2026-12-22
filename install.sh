#!/bin/sh
# Install a complete local copy; never fetch packages or touch network services.
set -eu
umask 077
SOURCE=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
PREFIX=/usr
UNDO=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --undo) UNDO=1;;
        --prefix) [ "$#" -ge 2 ] || { echo 'Missing value: --prefix' >&2; exit 2; }; shift; PREFIX=$1;;
        *) echo 'Usage: sh install.sh [--undo] [--prefix DIRECTORY]' >&2; exit 2;;
    esac
    shift
done
if [ "$PREFIX" = /usr ] && [ "$(id -u)" != 0 ]; then
    echo 'Run as root to install in /usr, or use --prefix for a local install.' >&2
    exit 1
fi
mkdir -p "$PREFIX/bin" "$PREFIX/lib"
PREFIX=$(CDPATH='' cd -- "$PREFIX" && pwd)
# The path becomes a single-quoted literal in the launcher.
case "$PREFIX" in *"'"*|*'
'*) echo 'Installation prefix must not contain quotes or newlines.' >&2; exit 2;; esac
BIN=$PREFIX/bin/nethelp
LIVE=$PREFIX/lib/nethelp
OLD=$PREFIX/lib/nethelp.previous
# OpenWrt upgrades erase everything not on a keep list. This one also keeps itself.
KEEP=${PREFIX%/usr}/lib/upgrade/keep.d/nethelp
[ ! -d "$BIN" ] || { echo 'Refusing to replace a directory at the command path.' >&2; exit 1; }

# Put back the copy saved by the last installation.
restore() {
    [ -d "$OLD" ] || { echo 'No previous version is saved.' >&2; return 1; }
    rm -rf "$LIVE"
    if [ -e "$OLD/launcher" ]; then cp -p "$OLD/launcher" "$BIN"; else rm -f "$BIN"; fi
    if [ -d "$OLD/files" ]; then mv "$OLD/files" "$LIVE"; fi
    [ -f "$LIVE/bin/nethelp" ] || rm -f "$KEEP"
    rm -rf "$OLD"
}
if [ "$UNDO" = 1 ]; then
    restore
    echo 'Previous version restored. Configuration and reports were not changed.'
    exit 0
fi

STAGE=
SWITCHED=0
finish() {
    result=$?
    trap - 0 HUP INT TERM
    if [ "$result" != 0 ]; then
        [ "$SWITCHED" = 0 ] || { restore && echo 'Previous command restored.' >&2; }
        echo 'Installation did not complete.' >&2
    fi
    [ -z "$STAGE" ] || rm -rf "$STAGE"
    exit "$result"
}
trap finish 0
trap 'exit 130' HUP INT TERM

# A release archive supplies a manifest; a Git checkout is the chosen source.
if [ -f "$SOURCE/SHA256SUMS" ]; then
    (cd "$SOURCE" && sha256sum -c SHA256SUMS) >/dev/null
fi
STAGE=$(mktemp -d "$PREFIX/lib/nethelp.new.XXXXXX")
mkdir "$STAGE/bin" "$STAGE/lib" "$STAGE/diagnostics" "$STAGE/config" "$STAGE/docs"
copy_file() {
    [ -f "$SOURCE/$1" ] && [ ! -L "$SOURCE/$1" ] || {
        echo "Missing or symlinked source file: $1" >&2; exit 1;
    }
    cp "$SOURCE/$1" "$STAGE/$1"
    chmod 644 "$STAGE/$1"
}
for file in bin/nethelp lib/common.sh install.sh README.md LICENSE config/nethelp.conf.example docs/SOURCES.md; do copy_file "$file"; done
id=1
while [ "$id" -le 33 ]; do
    number=$(printf '%02d' "$id")
    set -- "$SOURCE/diagnostics/$number-"*.sh
    [ "$#" = 1 ] || { echo "Ambiguous diagnostic $id" >&2; exit 1; }
    copy_file "diagnostics/${1##*/}"
    id=$((id + 1))
done
for file in "$STAGE/bin/nethelp" "$STAGE/lib/common.sh" "$STAGE"/diagnostics/*.sh; do sh -n "$file"; done

# Run one harmless command through the real runner before switching to it.
mkdir "$STAGE/check"
sh -c '
    NH_ROOT=$1
    . "$NH_ROOT/lib/common.sh"
    nh_defaults
    NH_TMP=$NH_ROOT/check NH_BROKEN=0 NH_DEADLINE= NH_CHILD= NH_GUARD=
    nh_cmd echo NETHELP_INSTALL_OK
    [ "$NH_BROKEN" = 0 ]
' sh "$STAGE" > "$STAGE/check/out" 2>&1 && grep -qx NETHELP_INSTALL_OK "$STAGE/check/out" || {
    cat "$STAGE/check/out" >&2
    echo 'The new version could not run a local command.' >&2
    exit 1
}
rm -rf "$STAGE/check"
printf '#!/bin/sh\nexec sh '\''%s/bin/nethelp'\'' "$@"\n' "$LIVE" > "$STAGE/launcher"
chmod 755 "$STAGE/launcher"

rm -rf "$OLD"
mkdir "$OLD"
if [ -e "$BIN" ] || [ -L "$BIN" ]; then cp -a "$BIN" "$OLD/launcher"; fi
SWITCHED=1
if [ -d "$LIVE" ]; then mv "$LIVE" "$OLD/files"; fi
mv "$STAGE" "$LIVE"
STAGE=
mv -f "$LIVE/launcher" "$BIN"
if [ -d "${KEEP%/*}" ]; then
    printf '%s\n' /usr/bin/nethelp /usr/lib/nethelp/ /etc/nethelp.conf /lib/upgrade/keep.d/nethelp > "$KEEP"
    chmod 644 "$KEEP"
fi
sh "$BIN" help 7 >/dev/null
SWITCHED=0
printf 'installed=%s\nchecks=passed (help and a local command)\n' "$BIN"
if [ -f "$KEEP" ]; then echo 'upgrades=nethelp is kept when OpenWrt is upgraded with settings kept'; fi
if [ "$PREFIX" = /usr ]; then printf "undo=sh '%s/install.sh' --undo\n" "$LIVE"
else printf "undo=sh '%s/install.sh' --undo --prefix '%s'\n" "$LIVE" "$PREFIX"; fi
echo 'Network services, private configuration and reports: unchanged. No reboot needed.'
