# Choosing, running, saving and copying checks.
nh_find() {
    for f in "$NH_ROOT"/diagnostics/*.sh; do
        . "$f"
        if [ "${1#0}" = "$NH_ID" ] || [ "$1" = "$NH_NAME" ]; then printf '%s\n' "$f"; return 0; fi
    done
    return 1
}
# Named groups, so nobody has to remember numbers. Quick checks come first.
nh_group() {
    case "$1" in
        down) echo 29 4 6 7 8 13;;
        dns) echo 12 13 14 16 40 38;;
        slow) echo 5 10 19 20 21 32;;
        wifi) echo 35 36;;
        restart) echo 1 25 37 39;;
        *) return 1;;
    esac
}
nh_select() {
    NH_SELECTED=
    set -f
    set -- $(printf '%s\n' "$*" | tr ',' ' ')
    set +f
    for token do
        for item in $(nh_group "$token" || printf '%s\n' "$token"); do
            f=$(nh_find "$item") || { nh_error "Unknown check: $item (use nethelp help)"; return 2; }
            . "$f"
            case " $NH_SELECTED " in *" $NH_ID "*) ;; *) NH_SELECTED="$NH_SELECTED $NH_ID";; esac
        done
    done
    [ -n "$NH_SELECTED" ] || { nh_error 'No checks selected'; return 2; }
}
nh_menu() {
    printf 'Nethelp %s: read-only network checks for this router\n\nGroups\n' "$NH_VERSION"
    for group in 'down     No Internet at all' 'dns      Connected, but names do not resolve' \
        'slow     Slow or unreliable (takes about a minute)' 'wifi     Wi-Fi, access point and devices at home' \
        'restart  After a restart, crash or change'; do
        printf '  %-55s %s\n' "$group" "$(nh_group "${group%% *}")"
    done
    printf '\nChecks\n'
    for f in "$NH_ROOT"/diagnostics/*.sh; do . "$f"; printf '%3s %-19s %s\n' "$NH_ID" "$NH_NAME" "$NH_SUMMARY"; done
    cat <<'END'

Use
  nethelp down              run a group
  nethelp 29 6 7            run checks by number or name
  nethelp copy 29 6 7       run them and copy the output to your computer
  nethelp copy help         copy this list, for an AI agent that does not know Nethelp
  nethelp help 7            explain a check without running it
  nethelp save              on a good day: remember how things look (see check 34)
  nethelp set OPTION VALUE  remember an option, for example: set access-point 192.0.2.2
  nethelp update            install the newest version (needs Internet)
Options
  --target IP  --port PORT  --family 4|6  --protocol icmp|tcp|udp  --count 1..20
  --timeout 1..60  --interval 1..60  --seconds 1..300  --days 1..3650
  --domain NAME  --type TYPE  --resolver IP  --dns-port PORT
  --secondary IP  --secondary-port PORT  --url https://HOST/  --connect-ip IP
  --tls-endpoint HOST:PORT  --tls-name NAME  --client IP  --access-point IP
  --wan NAME  --lan NAME  --interface DEV  --physical DEV
  --output FILE  --config FILE  --commands (show, do not run)  --parallel  --entries

For an AI agent helping with this router: these checks are read-only. Ask the user
to run "nethelp copy" with numbers or a group, for example nethelp copy down, and to
paste the output. Guide: https://github.com/YiftahCooper/nethelp
END
}
nh_help_item() {
    . "$(nh_find "$1")"
    printf '\n%s %s\nWhat it checks: %s\nWhen to use: %s\nLook for: %s\nDoes not prove: %s\n' "$NH_ID" "$NH_NAME" "$NH_SUMMARY" "$NH_WHEN" "$NH_LOOK" "$NH_LIMIT"
}
# Call this in its own subshell: "nh_execute ID &" receives a cancellation directly.
nh_execute() {
    . "$(nh_find "$1")"
    printf '\n=== %s %s ===\n' "$NH_ID" "$NH_NAME"
    NH_BROKEN=0 NH_QUIET=0 NH_CHILD= NH_GUARD= NH_DEV= NH_PHY= NH_DEADLINE=
    if [ "$NH_PLAN" = 0 ]; then
        NH_TMP=$(mktemp -d "${TMPDIR:-/tmp}/nethelp.XXXXXX") || exit 3
        trap 'rm -rf "$NH_TMP"' EXIT
        trap nh_cancel INT TERM HUP
    fi
    nh_run
    [ "$NH_BROKEN" = 0 ] || { nh_note '[check incomplete: something above could not be collected]'; exit 3; }
}
nh_batch() {
    result=0
    if [ "$NH_PARALLEL" = 1 ]; then
        case " $NH_SELECTED " in *" 21 "*|*" 32 "*) nh_note '[21 and 32 measure over time, so checks run one after another]'; NH_PARALLEL=0;; esac
    fi
    if [ "$NH_PARALLEL" = 0 ] || [ "$NH_PLAN" = 1 ]; then
        for id in $NH_SELECTED; do
            # Set first, so a signal at any moment stops the check that is starting.
            trap 'kill -TERM "$!" 2>/dev/null; wait; exit 130' INT TERM HUP
            nh_execute "$id" &
            worker=$!
            wait "$worker"; worker_result=$?
            trap - INT TERM HUP
            [ "$worker_result" != 130 ] || return 130
            [ "$worker_result" = 0 ] || result=3
        done
    else
        batchdir=$(mktemp -d "${TMPDIR:-/tmp}/nethelp-batch.XXXXXX") || return 3
        pids= ids=
        trap 'for p in $pids $!; do kill -TERM "$p" 2>/dev/null; done; wait; rm -rf "$batchdir"; exit 130' INT TERM HUP
        for id in $NH_SELECTED; do
            nh_execute "$id" > "$batchdir/$id" 2>&1 &
            pids="$pids $!" ids="$ids $id"
            set -- $pids
            if [ "$#" = 2 ]; then
                for p in $pids; do wait "$p" || result=3; done
                for n in $ids; do cat "$batchdir/$n"; done
                pids= ids=
            fi
        done
        for p in $pids; do wait "$p" || result=3; done
        for n in $ids; do cat "$batchdir/$n"; done
        rm -rf "$batchdir"; trap - INT TERM HUP
    fi
    return "$result"
}
nh_heading() {
    printf 'Nethelp %s, %s\n' "$NH_VERSION" "$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    [ ! -r /etc/openwrt_release ] || (. /etc/openwrt_release; printf '%s, %s\n' "$DISTRIB_DESCRIPTION" "$DISTRIB_TARGET")
}
# Write the output to a private file, then show it.
nh_report() {
    NH_PARALLEL=0
    [ -n "$NH_OUTPUT" ] || NH_OUTPUT=$(mktemp -d "${TMPDIR:-/tmp}/nethelp-report.XXXXXX")/report.txt || return 3
    # noclobber: never replace an existing report.
    (set -C; nh_heading > "$NH_OUTPUT") 2>/dev/null || { nh_error "Cannot create $NH_OUTPUT; if it exists, choose another name"; return 2; }
    nh_note "Running checks:$NH_SELECTED"
    nh_batch >> "$NH_OUTPUT"; report_result=$?
    printf '\n[end of report]\n' >> "$NH_OUTPUT" || { nh_error "Could not finish writing $NH_OUTPUT"; return 3; }
    cat "$NH_OUTPUT"
    return "$report_result"
}
nh_base64() {
    if command -v base64 >/dev/null 2>&1; then base64
    elif command -v openssl >/dev/null 2>&1; then openssl base64
    else ucode -e 'print(b64enc(require("fs").stdin.read("all")))'; fi | tr -d '\n'
}
# Terminals that support it put text sent this way (OSC 52) on the clipboard of
# the computer you are sitting at, even through SSH.
nh_send_clipboard() {
    encoded=$(nh_base64 < "$1") && [ -n "$encoded" ] || { nh_error 'Could not prepare the copy; select the text above instead'; return 3; }
    { printf '\033]52;c;%s\a' "$encoded" > /dev/tty; } 2>/dev/null ||
        { nh_error 'No terminal to copy through: log in with ssh first, then run nethelp'; return 3; }
    printf '\n[Copied %s characters. Paste them to your agent. If nothing pastes, your terminal does not allow it: select the text above.]\n' "$(wc -c < "$1" | tr -d ' ')"
}
nh_copy() {
    copydir=$(mktemp -d "${TMPDIR:-/tmp}/nethelp-copy.XXXXXX") || return 3
    NH_COPY=0 copy_result=0
    if [ "$NH_HELP" = 1 ]; then
        nh_dispatch > "$copydir/report.txt" || { rm -rf "$copydir"; return 2; }
        cat "$copydir/report.txt"
    else
        [ -z "$NH_OUTPUT" ] || nh_note '[--output is ignored with copy]'
        NH_OUTPUT=$copydir/report.txt; nh_report; copy_result=$?
    fi
    [ "$copy_result" = 130 ] || nh_send_clipboard "$copydir/report.txt" || copy_result=3
    rm -rf "$copydir"
    return "$copy_result"
}
nh_save() {
    NH_TMP=$(mktemp -d "${TMPDIR:-/tmp}/nethelp.XXXXXX") || return 3
    NH_BROKEN=0 NH_CHILD= NH_GUARD= NH_DEADLINE= NH_DEV= NH_PHY=
    trap 'rm -rf "$NH_TMP"' EXIT; trap nh_cancel INT TERM HUP
    nh_note 'Looking at the network (up to half a minute) ...'
    nh_facts "$NH_TMP/facts"
    tr '\t' ' ' < "$NH_TMP/facts" | sed 's/^~//'
    if ! grep -Eq '^~(ping_internet_ms|https_seconds).[0-9]' "$NH_TMP/facts"; then
        nh_error 'Not saved: the Internet does not seem to work now. Save on a good day.'; return 3
    fi
    mkdir -p "$NH_STATE" && cp "$NH_TMP/facts" "$NH_STATE/good-day.new" && mv "$NH_STATE/good-day.new" "$NH_STATE/good-day" ||
        { nh_error "Could not write to $NH_STATE"; return 3; }
    ! grep -q '^access_point.no reply' "$NH_TMP/facts" ||
        nh_note "[the access point, $NH_ACCESS_POINT, did not reply. If the address is wrong: nethelp set access-point IP, then save again]"
    nh_note 'Saved. In an outage, nethelp 34 shows what is different. Save again after you change your setup.'
}
nh_update() {
    updatedir=$(mktemp -d "${TMPDIR:-/tmp}/nethelp-update.XXXXXX") || return 3
    source_url=https://github.com/YiftahCooper/nethelp/archive/refs/heads/main.tar.gz
    if command -v curl >/dev/null 2>&1; then curl -fsSL -o "$updatedir/n.tgz" "$source_url"
    else wget -q -O "$updatedir/n.tgz" "$source_url"; fi &&
        tar -xzf "$updatedir/n.tgz" -C "$updatedir" && sh "$updatedir/nethelp-main/install.sh"
    update_result=$?
    rm -rf "$updatedir"
    [ "$update_result" = 0 ] || nh_error 'Not updated. The installed version is unchanged.'
    return "$update_result"
}
nh_dispatch() {
    if [ "$NH_COPY" = 1 ] && [ "$NH_HELP" = 1 ]; then nh_copy; return; fi
    if [ "$NH_HELP" = 1 ] && [ -z "$NH_ITEMS" ]; then nh_menu; return; fi
    nh_select "$NH_ITEMS" || return 2
    if [ "$NH_HELP" = 1 ]; then
        for id in $NH_SELECTED; do nh_help_item "$id"; done
        return
    fi
    [ "$NH_SELECTED" != ' 27' ] || NH_PLAN=1
    # 26 means "save a report of the others"; alone, it saves a broad selection.
    report=0
    case " $NH_SELECTED " in *' 26 '*)
        report=1
        NH_SELECTED=$(printf '%s \n' "$NH_SELECTED" | sed 's/ 26 / /; s/ *$//')
        [ -n "$NH_SELECTED" ] || NH_SELECTED=' 1 2 3 4 5 6 7 8 9 12 13 14 16 20 22 23 25 29 34 35 36 37 38 39 40';;
    esac
    if [ "$NH_COPY" = 1 ]; then nh_copy
    elif [ "$report" = 1 ] || [ -n "$NH_OUTPUT" ]; then
        nh_report; report_code=$?
        [ "$report_code" = 2 ] || nh_note "Saved in $NH_OUTPUT (files in /tmp are lost on restart)"
        return "$report_code"
    else nh_batch; fi
}
# One line typed at the menu prompt. Words mean the same as on the command line.
nh_choose() {
    set -f; set -- $1; set +f
    NH_HELP=0 NH_COPY=0 NH_ITEMS=
    for word do
        case "$word" in
            help|-h|--help) NH_HELP=1;; copy) NH_COPY=1;;
            -*) nh_error 'Options go on the command line, for example: nethelp 7 --count 10'; return 2;;
            *) NH_ITEMS="$NH_ITEMS $word";;
        esac
    done
    nh_dispatch
}
nh_main() {
    umask 077
    nh_defaults
    nh_choose_ip
    prev=
    for arg in "$@"; do
        case "$arg" in help|-h|--help) NH_HELP=1;; esac
        [ "$prev" != --config ] || { NH_CONFIG=$arg; NH_CONFIG_EXPLICIT=1; }
        prev=$arg
    done
    if [ "$NH_HELP" = 0 ]; then
        case "${1:-}" in
            version|--version) printf 'Nethelp %s\n' "$NH_VERSION"; return;;
            set) shift; nh_set "$@"; return;;
            update) nh_update; return;;
        esac
        nh_load_config || return 2
    fi
    save=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            help|-h|--help) NH_HELP=1;; copy|--copy) NH_COPY=1;; save) save=1;; menu) ;;
            --commands) NH_PLAN=1;; --parallel) NH_PARALLEL=1;;
            --interactive) NH_INTERACTIVE=1;; --entries) NH_ENTRIES=1;;
            --*)
                [ "$#" -ge 2 ] || { nh_error "Unknown option, or missing value: $1"; return 2; }
                case "$1" in
                    --config) ;; --output) NH_OUTPUT=$2;;
                    *) nh_value "${1#--}" "$2" || return 2;;
                esac
                shift;;
            *) NH_ITEMS="$NH_ITEMS $1";;
        esac
        shift
    done
    nh_validate_options || return 2
    if [ "$save" = 1 ] && [ "$NH_HELP" = 0 ]; then nh_save; return; fi
    if [ -n "$NH_ITEMS" ] || [ "$NH_HELP" = 1 ]; then nh_dispatch; return; fi
    [ "$NH_COPY" = 0 ] || { nh_error 'Copy what? For example: nethelp copy down'; return 2; }
    nh_menu
    if [ "$NH_INTERACTIVE" = 1 ] || [ -t 0 ]; then
        while printf '\nNext (a group, numbers, copy ..., help ..., menu, or q): '; IFS= read -r choice; do
            case "$choice" in q|quit|exit|0) break;; menu|help|-h|--help) nh_menu; continue;; '') continue;; esac
            # Ctrl+C stops the running check and returns to this prompt.
            # One pressed before the check has started counts too.
            stopped=0; trap 'stopped=1' INT
            ([ "$stopped" = 1 ] || nh_choose "$choice")
            trap - INT
        done
    fi
    return 0
}
