# 8: tcp443. Help is local metadata; sourcing this file runs no checks.
NH_ID=8
NH_NAME='tcp443'
NH_SUMMARY='A TCP connection without DNS, TLS or HTTP.'
NH_WHEN='Ping fails or you need to isolate TCP reachability from DNS and certificates.'
NH_LOOK='TCP connect success, refusal or timeout for a numeric --target and --port.'
NH_LIMIT='An open TCP port does not prove TLS, DNS, HTTP or other sites work.'
nh_run() {
    case "$NH_TARGET" in *[!0-9a-fA-F:.]*) nh_note '[tcp443 requires a numeric --target, not a hostname]'; NH_BROKEN=1; return;; esac
    case "$NH_TARGET" in
        *:*) ;; # Colon-containing input cannot be a DNS hostname.
        *)
            if ! printf '%s\n' "$NH_TARGET" | awk -F. 'NF!=4{exit 1} {for(i=1;i<=NF;i++)if($i!~/^[0-9]+$/ || $i>255)exit 1}'; then
                nh_note '[tcp443 requires a numeric IPv4 or IPv6 target]'; NH_BROKEN=1; return
            fi;;
    esac
    host=$NH_TARGET
    case "$host" in *:*) host="[$host]";; esac
    # BusyBox nc cannot test a port without holding the connection open. curl can:
    # a TCP connection happened if it recorded a connect time, whatever came next.
    nh_cmd curl -q --noproxy '*' -k --connect-timeout 4 --max-time 5 --silent --output /dev/null --write-out 'connect_seconds=%{time_connect}\n' "https://$host:$NH_PORT/"
    [ "$NH_PLAN" = 0 ] || return
    case "$NH_RC" in 126|127) return;; esac
    if grep -q '^connect_seconds=.*[1-9]' "$NH_TMP/command"; then nh_note "tcp=connected to $NH_TARGET port $NH_PORT"
    else nh_note "tcp=no connection to $NH_TARGET port $NH_PORT"; fi
}
