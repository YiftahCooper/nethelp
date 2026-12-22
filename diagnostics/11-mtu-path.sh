NH_ID=11
NH_NAME='mtu-path'
NH_SUMMARY='Whether full-size packets get through, or only small ones.'
NH_WHEN='Small requests work but larger transfers or some sites stall.'
NH_LOOK='Small packets answered while full-size ones are not, or a route with an mtu below 1500 afterwards.'
NH_LIMIT='A target that ignores large pings looks the same as a blocked path; compare another --target.'
nh_run() {
    # Linux marks these packets "do not fragment", so a narrower path must report itself.
    full=1472; [ "$NH_FAMILY" = 4 ] || full=1452
    for size in 56 "$full"; do nh_cmd_for $((NH_COUNT + 5)) ping "-$NH_FAMILY" -n -c "$NH_COUNT" -W 2 -s "$size" "$NH_TARGET"; done
    nh_note 'The route as the router now knows it (an mtu value appears if the path reported one):'
    nh_cmd ip "-$NH_FAMILY" route get "$NH_TARGET"
}
