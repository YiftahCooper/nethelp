NH_ID=33
NH_NAME='client-path'
NH_SUMMARY='Router-side routing and neighbour evidence for one explicit client.'
NH_WHEN='The router has Internet but a particular LAN client does not.'
NH_LOOK='Client neighbour/device, bridge/VLAN membership, lease and forwarding route/rules.'
NH_LIMIT='This does not observe the client DNS setting or prove its packets crossed the router.'
nh_run() {
    if [ -z "$NH_CLIENT" ]; then nh_note '[provide --client IP; this check does not scan the LAN]'; return; fi
    nh_cmd ip neigh show to "$NH_CLIENT"
    nh_bridges
    nh_cmd ip "-$NH_FAMILY" rule show
    # Without the arriving device, the router treats the address as its own and finds no route.
    NH_LAN_DEV='<lan-device>'; [ "$NH_PLAN" = 1 ] || nh_lan
    [ -z "$NH_LAN_DEV" ] || nh_cmd ip "-$NH_FAMILY" route get "$NH_TARGET" from "$NH_CLIENT" iif "$NH_LAN_DEV"
    nh_cmd nft -nn list ruleset
    if [ "$NH_PLAN" = 1 ] || [ -f /tmp/dhcp.leases ]; then
      nh_cmd awk -v "client=$NH_CLIENT" '$3==client {print}' /tmp/dhcp.leases
    fi
    nh_note 'For a client on another network of this router, choose it with --lan NAME.'
}
