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
      # The file name /etc/passwd is not a password.
      { low=tolower($0); gsub(/\/etc\/passwd/, "", low) }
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
# A fast command can finish before the guard listens and has its timer. A signal
# sent then is lost, or leaves the timer behind.
nh_stop_guard() {
    while [ ! -f "$NH_TMP/guarded" ] && kill -0 "$NH_GUARD" 2>/dev/null; do :; done
    kill -TERM "$NH_GUARD" 2>/dev/null
}
nh_bounded() {
    limit=$1 out=$2; shift 2
    rm -f "$NH_TMP/expired" "$NH_TMP/guarded"
    "$@" > "$out" 2>&1 < /dev/null &
    NH_CHILD=$!
    (
        # Timer before trap: a process started under a trap can lose a signal.
        sleep "$limit" &
        trap 'kill "$!"; exit 0' TERM
        : > "$NH_TMP/guarded"
        wait "$!"
        : > "$NH_TMP/expired"
        kill -TERM "$NH_CHILD"
        sleep 2 & wait "$!"
        kill -KILL "$NH_CHILD"
    ) > /dev/null 2>&1 &
    NH_GUARD=$!
    wait "$NH_CHILD" 2>/dev/null; NH_RC=$?
    NH_CHILD=
    [ ! -f "$NH_TMP/expired" ] || NH_RC=124
    nh_stop_guard; wait "$NH_GUARD" 2>/dev/null
    NH_GUARD=
    return "$NH_RC"
}
nh_cancel() {
    trap '' INT TERM HUP
    [ -z "$NH_GUARD" ] || nh_stop_guard
    # A signal can arrive before NH_CHILD is set; $! already names the new process.
    # KILL, because a command that is just starting can lose a TERM. All only read.
    # The guard stops its own timer, so it must not be killed.
    for pid in $! $NH_CHILD; do [ "$pid" = "$NH_GUARD" ] || kill -KILL "$pid" 2>/dev/null; done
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
# Show a log line that keeps returning once, with how often it came on each day.
# Only times, process numbers and local port numbers may differ between them.
nh_group_lines() {
    if [ "$NH_ENTRIES" = 1 ]; then cat "$1"; return; fi
    awk '
        function same(line) {
            sub(/^[A-Z][a-z][a-z] [A-Z][a-z][a-z] [ 0-9][0-9] [0-9:]+ [0-9]+ /,"",line)
            gsub(/[0-9]+\/[0-9]+\/[0-9]+ [0-9]+:[0-9]+:[0-9.]+/,"",line)
            gsub(/\[ *[0-9.]+\]/,"",line); gsub(/:[0-9]+->/,"->",line)
            return line
        }
        {k=same($0)}
        FNR==NR {count[k]++; last[k]=substr($0,1,24); day=substr($0,5,6)
            if(day!=now[k]) {if(today[k]) days[k]=days[k] now[k] ": " today[k] ", "; now[k]=day; today[k]=0}
            today[k]++; next}
        count[k]<=3 {print; next}
        !(k in shown) {shown[k]=1; print; grouped=1
            printf "    [and %d more like it, last %s. By day: %s%s: %d]\n", count[k]-1, last[k], days[k], now[k], today[k]}
        END {if(grouped) print "[repeated lines are counted, not shown; --entries shows every line]"}
    ' "$1" "$1"
}
# Without a clock battery, a router logs false dates until it reaches a time server.
nh_false_dates() {
    read -r up ignored < /proc/uptime
    boot=$(($(date +%s) - ${up%%.*}))
    first=$(head -n 1 "$NH_TMP/matches" | cut -c 1-24)
    first=$(date -D '%a %b %d %H:%M:%S %Y' -d "$first" +%s 2>/dev/null) || return 0
    [ "$first" -ge $((boot - 60)) ] ||
        nh_note "[the router started at $(date -d "@$boot" '+%a %b %d %H:%M %Y'). Lines above dated earlier have a wrong date, written before its clock was set, unless this router keeps old logs in a file]"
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
        0) nh_group_lines "$NH_TMP/matches" | nh_filter; [ "$source" != logread ] || nh_false_dates;;
        1) nh_note 'No matching event found in the retained log; this does not prove it never happened.';;
        *) nh_note "[log filter failed: exit=$rc]"; NH_BROKEN=1;;
    esac
}
