NH_ID=38
NH_NAME='clock'
NH_SUMMARY="The router's clock against an Internet server, without DNS."
NH_WHEN='DNS or HTTPS fails after a power cut. Encrypted DNS and certificates need the right time.'
NH_LOOK='An offset of more than a few minutes. No hardware clock means the time is a guess until NTP works.'
NH_LIMIT='The offset includes network delay, and needs a working connection to the target.'
nh_run() {
    nh_cmd date -u
    if [ "$NH_PLAN" = 0 ]; then [ -e /dev/rtc0 ] && nh_note 'hardware_clock=yes' || nh_note 'hardware_clock=no'; fi
    host=$NH_TARGET; case "$host" in *:*) host="[$host]";; esac
    nh_cmd curl -q --noproxy '*' --connect-timeout 4 --max-time 5 --silent --show-error --head "http://$host/"
    if [ "$NH_PLAN" = 0 ]; then
        stamp=$(tr -d '\r' < "$NH_TMP/command" | sed -n 's/^[Dd][Aa][Tt][Ee]: //p' | sed -n 1p)
        there=$(date -u -D '%a, %d %b %Y %H:%M:%S GMT' -d "$stamp" +%s 2>/dev/null || date -u -d "$stamp" +%s 2>/dev/null)
        if [ -n "$stamp" ] && [ -n "$there" ]; then nh_note "router_clock_minus_server_seconds=$(($(date +%s) - there))"
        else nh_note '[no server time received; the clock could not be compared]'; fi
    fi
    nh_optional uci -q show system.ntp
    nh_log_match logread '(^|[^a-z])(s?ntpd?|sysntpd|chronyd?|sysfixtime)([^a-z]|$)|clock.*(step|chang)|time (sync|step|set)'
}
