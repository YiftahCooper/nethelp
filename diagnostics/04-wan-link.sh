NH_ID=4
NH_NAME='wan-link'
NH_SUMMARY='WAN driver, negotiated Ethernet link and USB topology.'
NH_WHEN='Investigate dongle resets, wrong USB speed or a slow Ethernet link.'
NH_LOOK='Driver identity, speed, duplex, carrier and USB bus speed.'
NH_LIMIT='A healthy link does not prove the ISP is forwarding traffic.'
nh_run() {
    nh_wan || return
    nh_cmd ethtool -i "$NH_PHY"
    nh_cmd ethtool "$NH_PHY"
    nh_optional ethtool --show-eee "$NH_PHY"
    nh_optional lsusb -t
}
