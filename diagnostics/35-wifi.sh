NH_ID=35
NH_NAME='wifi'
NH_SUMMARY="The access point, and this router's own Wi-Fi if it has any."
NH_WHEN='Wi-Fi devices fail, or you need to tell a Wi-Fi problem from an Internet problem.'
NH_LOOK='Whether the access point replies, and the LAN port it hangs on. A transmit stall freezes that port, and all Wi-Fi behind it, for seconds; run 21 while the problem lasts to see whether it is happening now. For own radios: channel, signal and clients.'
NH_LIMIT='A separate access point keeps its signal, channel and password to itself; look in its own page or app.'
nh_run() {
    if [ -n "$NH_ACCESS_POINT" ]; then
        nh_cmd ping -n -c "$NH_COUNT" -W 2 "$NH_ACCESS_POINT"
        nh_cmd ip neigh show to "$NH_ACCESS_POINT"
    else nh_note '[no access point set: use --access-point IP, or once: nethelp set access-point IP]'; fi
    if [ "$NH_PLAN" = 1 ]; then nh_cmd iwinfo; nh_cmd iwinfo '<radio>' assoclist; nh_cmd ethtool -S '<lan-port>'; nh_cmd tc -s qdisc show dev '<lan-port>'
    else
        radios=; for radio in /sys/class/net/*/phy80211; do [ ! -e "$radio" ] || { radio=${radio%/phy80211}; radios="$radios ${radio##*/}"; }; done
        if [ -n "$radios" ]; then
            nh_cmd iwinfo
            for radio in $radios; do nh_cmd iwinfo "$radio" assoclist; done
            nh_log_match logread 'hostapd|wpa_supplicant|AP-STA|deauth|DFS'
        else nh_note "[this router's own Wi-Fi is off or absent]"; fi
        if nh_lan; then for port in $(nh_ports); do
            printf 'lan_port=%s %s' "$port" "$(nh_link "$port")"
            for counter in rx_errors tx_errors rx_dropped tx_dropped; do nh_sys "/sys/class/net/$port/statistics/$counter"; printf ' %s=%s' "$counter" "$NH_DATA"; done
            nh_stalls "$port"; printf ' transmit_stalls=%s\n' "$NH_DATA"
            if command -v ethtool >/dev/null 2>&1 && nh_quiet ethtool -S "$port"; then
                printf 'driver counters above zero that suggest trouble (all of them: ethtool -S %s):%s\n' "$port" "$(printf '%s\n' "$NH_DATA" | awk -F ': *' '
                    $2+0>0 && tolower($1) ~ /err|drop|discard|pause|fail|timeout|miss|bad|crc|collision|run|jabber|frag/ {gsub(/^ +/,"",$1); printf " %s=%s",$1,$2; n=1}
                    END {if(!n) printf " none"}')"
            fi
            nh_optional tc -s qdisc show dev "$port"
        done; fi
        nh_log_match logread 'NETDEV WATCHDOG|: link is (up|down)|link (becomes ready|is not ready)'
    fi
}
