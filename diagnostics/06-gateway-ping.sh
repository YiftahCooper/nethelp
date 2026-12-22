NH_ID=6
NH_NAME='gateway-ping'
NH_SUMMARY='Selected next-hop neighbour state and a bounded ping.'
NH_WHEN='Separate a local/upstream first-hop problem from a wider outage.'
NH_LOOK='The selected device and gateway, neighbour resolution and ping replies.'
NH_LIMIT='A gateway may ignore ping; PPP or on-link routes may have no gateway address.'
nh_run() {
    nh_wan || return
    nh_capture ip "-$NH_FAMILY" route get "$NH_TARGET"
    [ "$NH_PLAN" = 0 ] || { nh_cmd ping "-$NH_FAMILY" -n -c "$NH_COUNT" -W 2 '<selected-next-hop>'; return; }
    [ -n "$NH_DATA" ] || { nh_note "[no route to $NH_TARGET: the router has no gateway to ping. Check 29 shows why.]"; return; }
    nh_next_hop "$NH_DATA"
    [ -n "$NH_GATEWAY" ] && [ -n "$NH_ROUTE_DEV" ] || { nh_note '[no numeric gateway on this route, which is normal for PPPoE; use check 7 instead]'; return; }
    nh_cmd ip neigh show dev "$NH_ROUTE_DEV"
    nh_cmd_for $((NH_COUNT + 5)) ping "-$NH_FAMILY" -n -I "$NH_ROUTE_DEV" -c "$NH_COUNT" -W 2 "$NH_GATEWAY"
}
