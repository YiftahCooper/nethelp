NH_ID=21
NH_NAME='counter-delta'
NH_SUMMARY='Changes in the counters of the WAN and every LAN port over a few seconds.'
NH_WHEN='Find whether errors, drops or stalls increase during a reproducible problem.'
NH_LOOK='One line per port. Traffic that stops, or errors, drops or transmit stalls that grow, on the WAN or on the LAN port that the Wi-Fi hangs on.'
NH_LIMIT='Other traffic contributes. Recreating a device or rebooting invalidates a simple delta. With --interface, only that device is measured.'
nh_run() {
    nh_wan || return
    if [ "$NH_PLAN" = 1 ]; then
      nh_cmd cat '/sys/class/net/<device>/statistics/<counter>'
      nh_cmd sleep "$NH_INTERVAL"
      nh_note 'Repeat sample, retain both samples, calculate deltas unless counters/identity reset.'
      return
    fi
    devices=$NH_DEV
    if [ -z "$NH_INTERFACE" ] && nh_lan; then devices="$devices $(nh_ports)"; fi
    for device in $devices; do nh_sample_counters "$device" "$NH_TMP/before.$device"; done
    NH_TIMEOUT=$((NH_INTERVAL + 2)); nh_cmd sleep "$NH_INTERVAL"
    for device in $devices; do
        nh_sample_counters "$device" "$NH_TMP/after.$device" || continue
        printf 'device=%s' "$device"
        awk '
        FNR==NR {before[$1]=$2; next}
        $1=="boot" || $1=="ifindex" {if(before[$1]!=$2) reset=1; next}
        {after[$1]=$2; order[++n]=$1}
        END {
         if(reset) {print " delta=unavailable (boot/interface identity changed)"; exit}
         printf " elapsed_seconds=%d", after["time"]-before["time"]
         for(i=1;i<=n;i++) {k=order[i]; if(k!="time") {
          if(!(k in before) || after[k]<before[k]) printf " %s_delta=unavailable (counter reset)",k
          else printf " %s_delta=%.0f",k,after[k]-before[k]
         }}
         print ""
        }' "$NH_TMP/before.$device" "$NH_TMP/after.$device"
    done
}
