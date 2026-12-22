NH_ID=35
NH_NAME='wifi'
NH_SUMMARY="The access point, and this router's own Wi-Fi if it has any."
NH_WHEN='Wi-Fi devices fail, or you need to tell a Wi-Fi problem from an Internet problem.'
NH_LOOK='Whether the access point replies, and the LAN port it hangs on. For own radios: channel, signal and clients.'
NH_LIMIT='A separate access point keeps its signal, channel and password to itself; look in its own page or app.'
nh_run() {
    if [ -n "$NH_ACCESS_POINT" ]; then
        nh_cmd ping -n -c "$NH_COUNT" -W 2 "$NH_ACCESS_POINT"
        nh_cmd ip neigh show to "$NH_ACCESS_POINT"
    else nh_note '[no access point set: use --access-point IP, or once: nethelp set access-point IP]'; fi
    if [ "$NH_PLAN" = 1 ]; then nh_cmd iwinfo; nh_cmd iwinfo '<radio>' assoclist
    else
        radios=; for radio in /sys/class/net/*/phy80211; do [ ! -e "$radio" ] || { radio=${radio%/phy80211}; radios="$radios ${radio##*/}"; }; done
        if [ -n "$radios" ]; then
            nh_cmd iwinfo
            for radio in $radios; do nh_cmd iwinfo "$radio" assoclist; done
            nh_log_match logread 'hostapd|wpa_supplicant|AP-STA|deauth|DFS'
        else nh_note "[this router's own Wi-Fi is off or absent]"; fi
        if nh_lan; then for port in $(nh_ports "$NH_LAN_DEV"); do printf 'lan_port=%s %s\n' "$port" "$(nh_link "$port")"; done; fi
    fi
}
