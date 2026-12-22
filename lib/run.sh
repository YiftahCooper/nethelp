# Running commands: time limits, quiet lookups, secret filtering, logs.
# Shared execution and selection. Diagnostic recipes live in diagnostics/.
nh_error() { printf 'nethelp: %s\n' "$*" >&2; }
nh_note() { printf '%s\n' "$*"; }
nh_quote() {
    case "$1" in
        *"'"*) printf "'"; printf '%s' "$1" | sed "s/'/'\\\\''/g"; printf "'";;
        *) printf "'%s'" "$1";;
    esac
}
nh_print_command() {
    printf '$'
    for arg in "$@"; do
        printf ' '
        case "$arg" in ''|*[!a-zA-Z0-9_./:@%+=,-]*) nh_quote "$arg";; *) printf '%s' "$arg";; esac
    done
    printf '\n'
}
nh_filter() {
    awk '
      /-----BEGIN .*PRIVATE KEY-----/ {key=1; print "[private key removed]"; next}
      key {if (/-----END .*PRIVATE KEY-----/) key=0; next}
      { low=tolower($0) }
      low ~ /(password|passwd|passphrase|psk|authorization|cookie|token|api.key|private.key|secret)[[:space:]_":=]/ {
        print "[credential-bearing line removed]"; next
      }
      # OpenWrt settings such as wireless.default_radio0.key=...
      low ~ /[._](key[0-9]*|sae_password|private_key|preshared_key)=/ {print "[credential-bearing line removed]"; next}
      {print}
    ' | sed -E 's#(https?://)[^ /:@]+:[^ /@]+@#\1[credentials]@#g'
}
# Run a command for at most SECONDS. Stock OpenWrt has no timeout command, and an
# upgrade can remove an added one, so the limit must not depend on it.
nh_bounded() {
    limit=$1 out=$2; shift 2
    rm -f "$NH_TMP/expired" "$NH_TMP/guarded"
    "$@" > "$out" 2>&1 < /dev/null &
    NH_CHILD=$!
    (
        trap 'kill "$!"; exit 0' TERM
        : > "$NH_TMP/guarded"
        sleep "$limit" & wait "$!"
        : > "$NH_TMP/expired"
        kill -TERM "$NH_CHILD"
        sleep 2 & wait "$!"
        kill -KILL "$NH_CHILD"
    ) > /dev/null 2>&1 &
    NH_GUARD=$!
    wait "$NH_CHILD" 2>/dev/null; NH_RC=$?
    NH_CHILD=
    [ ! -f "$NH_TMP/expired" ] || NH_RC=124
    # A fast command can finish before the guard listens. A signal sent then is
    # lost, and the guard would hold everything up for the whole time limit.
    while [ ! -f "$NH_TMP/guarded" ] && kill -0 "$NH_GUARD" 2>/dev/null; do :; done
    kill -TERM "$NH_GUARD" 2>/dev/null; wait "$NH_GUARD" 2>/dev/null
    NH_GUARD=
    return "$NH_RC"
}
nh_cancel() {
    trap '' INT TERM HUP
    # A signal can arrive before NH_CHILD is set; $! already names the new process.
    for pid in $! $NH_CHILD; do kill -TERM "$pid" 2>/dev/null; done
    wait 2>/dev/null
    nh_note '[cancelled; any saved report is partial]'
    exit 130
}
nh_cmd() {
    if [ -n "$NH_DEADLINE" ] && [ "$NH_PLAN" = 0 ]; then
        read -r elapsed ignored < /proc/uptime
        remaining=$((NH_DEADLINE - ${elapsed%%.*}))
        [ "$remaining" -gt 0 ] || { nh_note '[observation window ended]'; return 124; }
        [ "$remaining" -ge "$NH_TIMEOUT" ] || NH_TIMEOUT=$remaining
    fi
    # Lookups that only feed a check run quietly; 29 shows the full WAN status.
    [ "$NH_QUIET" = 1 ] && [ "$NH_PLAN" = 0 ] || nh_print_command "$@"
    [ "$NH_PLAN" = 0 ] || return 0
    if ! command -v "$1" >/dev/null 2>&1; then
        nh_note "[command unavailable: $1]"; NH_BROKEN=1; return 127
    fi
    nh_bounded "$NH_TIMEOUT" "$NH_TMP/command" "$@"
    [ "$NH_QUIET" = 1 ] || nh_filter < "$NH_TMP/command"
    [ "$NH_RC" -ne 0 ] || return 0
    # A network that does not answer is a finding. Only a check that could not
    # collect its evidence is incomplete.
    case "$*" in
        ping\ *|drill\ *|nslookup\ *|nc\ *|curl\ *|openssl\ *|mtr\ *) outcome=network;;
        pidof\ *|jsonfilter\ *|uci\ *|'ip -'[46]' route get '*) outcome=finding;;
        *) outcome=broken;;
    esac
    # Stopped or not startable is never "nothing found".
    case "$outcome:$NH_RC" in finding:124|finding:126|finding:127) outcome=broken;; esac
    if [ "$NH_QUIET" = 1 ]; then
        [ "$outcome" = broken ] || return "$NH_RC"
        nh_print_command "$@"; nh_filter < "$NH_TMP/command"
    fi
    case "$outcome:$NH_RC" in
        network:124) nh_note "[no answer: stopped after ${NH_TIMEOUT}s]";;
        *:124) nh_note "[stopped after ${NH_TIMEOUT}s; output above may be cut short]"; NH_BROKEN=1;;
        broken:*|*:126|*:127) nh_note "[command exit=$NH_RC]"; NH_BROKEN=1;;
        *) nh_note "[command exit=$NH_RC]";;
    esac
    return "$NH_RC"
}
# Give a command longer than --timeout when its own arguments need it.
nh_cmd_for() {
    need=$1 usual=$NH_TIMEOUT; shift
    [ -n "$NH_DEADLINE" ] || [ "$need" -le "$NH_TIMEOUT" ] || NH_TIMEOUT=$need
    nh_cmd "$@"; need=$?
    NH_TIMEOUT=$usual
    return "$need"
}
nh_capture() {
    nh_cmd "$@"; NH_CAPTURE_RC=$?
    if [ "$NH_PLAN" = 0 ] && [ "$NH_CAPTURE_RC" = 0 ]; then NH_DATA=$(cat "$NH_TMP/command"); else NH_DATA=; fi
    return "$NH_CAPTURE_RC"
}
nh_quiet() { NH_QUIET=1; nh_capture "$@"; NH_QUIET=0; return "$NH_CAPTURE_RC"; }
nh_optional() {
    if [ "$NH_PLAN" = 1 ] || command -v "$1" >/dev/null 2>&1; then nh_cmd "$@"; else nh_note "[optional command unavailable: $1]"; fi
}
nh_log_match() {
    source=$1 pattern=$2
    nh_print_command "$source"
    [ "$NH_PLAN" = 0 ] || { nh_note "Filter retained output using extended regex: $pattern"; return; }
    if ! command -v "$source" >/dev/null 2>&1; then nh_note "[command unavailable: $source]"; NH_BROKEN=1; return; fi
    nh_bounded "$NH_TIMEOUT" "$NH_TMP/log" "$source"; rc=$?
    if [ "$rc" != 0 ]; then nh_filter < "$NH_TMP/log"; nh_note "[log read failed: exit=$rc; history unknown]"; NH_BROKEN=1; return; fi
    printf '$ grep -Ei '; nh_quote "$pattern"; printf ' < retained-log\n'
    grep -Ei "$pattern" "$NH_TMP/log" > "$NH_TMP/matches"; rc=$?
    case "$rc" in
        0) nh_filter < "$NH_TMP/matches";;
        1) nh_note 'No matching event found in the retained log; this does not prove it never happened.';;
        *) nh_note "[log filter failed: exit=$rc]"; NH_BROKEN=1;;
    esac
}
