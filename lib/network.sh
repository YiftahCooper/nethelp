# Finding the WAN, and probes shared by several checks.
nh_wan() {
    if [ "$NH_PLAN" = 1 ]; then
        nh_cmd ubus call "network.interface.$NH_WAN" status
        NH_DEV=${NH_INTERFACE:-'<discovered-l3-device>'}
        NH_PHY=${NH_PHYSICAL:-'<discovered-physical-device>'}
        return 0
    fi
    NH_DEV=$NH_INTERFACE NH_PHY=$NH_PHYSICAL
    nh_quiet ubus call "network.interface.$NH_WAN" status
    if [ "$NH_CAPTURE_RC" = 0 ]; then
        printf '%s\n' "$NH_DATA" > "$NH_TMP/wan.json"
        if [ -z "$NH_DEV" ]; then
            nh_quiet jsonfilter -i "$NH_TMP/wan.json" -e '@.l3_device'
            NH_DEV=$NH_DATA
        fi
        if [ -z "$NH_PHY" ]; then
            nh_quiet jsonfilter -i "$NH_TMP/wan.json" -e '@.device'
            NH_PHY=$NH_DATA
        fi
    fi
    [ -n "$NH_PHY" ] || NH_PHY=$NH_DEV
    # OpenWrt reports l3_device only while the WAN is up. During an outage the
    # hardware device is still known, and is what needs checking.
    if [ -z "$NH_DEV" ] && [ -n "$NH_PHY" ]; then
        NH_DEV=$NH_PHY
        nh_note "[WAN '$NH_WAN' is not up: it has no connection or address yet. Checking its device, $NH_PHY.]"
    fi
    case "$NH_DEV$NH_PHY" in *[!a-zA-Z0-9_.:-]*) nh_note '[ambiguous or invalid WAN devices; use explicit overrides]'; return 1;; esac
    [ -n "$NH_DEV" ] || { nh_note "[WAN '$NH_WAN' reports no device. Its adapter may be missing; if your WAN has another name, use --wan NAME.]"; NH_BROKEN=1; return 1; }
    printf 'logical_wan=%s l3_device=%s physical_device=%s\n' "$NH_WAN" "$NH_DEV" "$NH_PHY"
    [ -z "$NH_INTERFACE" ] || nh_note 'L3 device source: explicit override'
}
nh_ping() {
    if [ -n "$NH_INTERFACE" ]; then nh_cmd_for $((NH_COUNT + 5)) ping "-$NH_FAMILY" -n -I "$NH_INTERFACE" -c "$NH_COUNT" -W 2 "$1"
    else nh_cmd_for $((NH_COUNT + 5)) ping "-$NH_FAMILY" -n -c "$NH_COUNT" -W 2 "$1"; fi
}
nh_dns() {
    server=$1 port=$2 transport=${3:-udp} domain=${4:-$NH_DOMAIN}
    printf 'resolver=%s port=%s transport=%s question=%s %s\n' "$server" "$port" "$transport" "$domain" "$NH_TYPE"
    if [ "$NH_PLAN" = 1 ] || command -v drill >/dev/null 2>&1; then
        if [ "$transport" = tcp ]; then nh_cmd drill -t "-$NH_FAMILY" -p "$port" "@$server" "$domain" "$NH_TYPE"
        else nh_cmd drill "-$NH_FAMILY" -p "$port" "@$server" "$domain" "$NH_TYPE"; fi
    elif [ "$port" = 53 ] && [ "$transport" = udp ]; then
        nh_note 'Fallback: nslookup; record type/flags/transport control may be limited.'
        nh_cmd nslookup "$domain" "$server"
    else nh_note '[drill required for this DNS port/transport]'; NH_BROKEN=1; fi
}
# With AdGuard Home on port 53, OpenWrt's own dnsmasq usually moves to another port.
nh_find_secondary() {
    [ -z "$NH_SECONDARY" ] && [ "$NH_PLAN" = 0 ] || return 0
    nh_quiet uci -q get 'dhcp.@dnsmasq[0].port'
    case "$NH_DATA" in ''|0|53|*[!0-9]*) return 0;; esac
    NH_SECONDARY=127.0.0.1 NH_SECONDARY_PORT=$NH_DATA
    nh_note "[found dnsmasq on port $NH_DATA in the router's settings]"
}
nh_sample_counters() {
    dev=$1 destination=$2
    printf 'time %s\n' "$(date +%s)" > "$destination"
    nh_sys /proc/sys/kernel/random/boot_id; printf 'boot %s\n' "$NH_DATA" >> "$destination"
    nh_sys "/sys/class/net/$dev/ifindex"; printf 'ifindex %s\n' "$NH_DATA" >> "$destination"
    for metric in rx_bytes tx_bytes rx_packets tx_packets rx_errors tx_errors rx_dropped tx_dropped; do
        nh_sys "/sys/class/net/$dev/statistics/$metric"
        case "$NH_DATA" in ''|*[!0-9]*) nh_note "[no $metric counter for $dev]"; NH_BROKEN=1; return 1;; esac
        printf '%s %s\n' "$metric" "$NH_DATA" >> "$destination"
    done
    nh_stalls "$dev"; printf 'transmit_stalls %s\n' "$NH_DATA" >> "$destination"
}
# How often the kernel found this port's sending side stuck, since it was created.
nh_stalls() {
    stalls=0
    for queue in "/sys/class/net/$1/queues/"tx-*/tx_timeout; do nh_sys "$queue"; stalls=$((stalls + ${NH_DATA:-0})); done
    NH_DATA=$stalls
}
# Sets NH_GATEWAY and NH_ROUTE_DEV for the route to the target.
nh_next_hop() {
    NH_GATEWAY=$(printf '%s\n' "$1" | awk '{for(i=1;i<NF;i++)if($i=="via"){print $(i+1);exit}}')
    NH_ROUTE_DEV=$(printf '%s\n' "$1" | awk '{for(i=1;i<NF;i++)if($i=="dev"){print $(i+1);exit}}')
    case "$NH_GATEWAY" in *[!0-9a-fA-F:.%]*) NH_GATEWAY=;; esac
    case "$NH_ROUTE_DEV" in *[!a-zA-Z0-9_.:-]*) NH_ROUTE_DEV=;; esac
}
# Test a TCP port. BusyBox nc cannot do this without holding the connection open.
# curl can: a connection happened if it recorded a connect time, whatever came next.
nh_tcp() {
    tcp_host=$1 tcp_port=$2
    case "$tcp_host" in *:*) tcp_host="[$tcp_host]" tcp_family=6;; *[!0-9.]*) tcp_family=$NH_FAMILY;; *) tcp_family=4;; esac
    # Plain http, whatever the port: a TLS server then answers or hangs up at once
    # instead of waiting. Only the connection matters here.
    nh_cmd curl -q "-$tcp_family" --noproxy '*' --connect-timeout 4 --max-time 5 --silent --output /dev/null --write-out 'connect_seconds=%{time_connect}\n' "http://$tcp_host:$tcp_port/"
    [ "$NH_PLAN" = 0 ] || return 0
    case "$NH_RC" in
        126|127) return;;
        6) nh_note "tcp=the name $1 could not be resolved";;
        *) if grep -q '^connect_seconds=.*[1-9]' "$NH_TMP/command"; then nh_note "tcp=connected to $1 port $2$([ "$NH_RC" = 0 ] || echo ' (it hung up on the plain request, which is normal)')"
           else nh_note "tcp=no connection to $1 port $2"; fi;;
    esac
}
# Sets NH_LAN_DEV, and NH_BRIDGE when the LAN is a bridge of several ports.
nh_lan() {
    NH_BRIDGE=
    nh_quiet ubus call "network.interface.$NH_LAN" status
    printf '%s\n' "$NH_DATA" > "$NH_TMP/lan.json"
    nh_quiet jsonfilter -i "$NH_TMP/lan.json" -e '@.l3_device'
    NH_LAN_DEV=$NH_DATA
    case "$NH_LAN_DEV" in ''|*[!a-zA-Z0-9_.:-]*) NH_LAN_DEV=; nh_note "[LAN '$NH_LAN' is not up; if yours has another name, use --lan NAME]"; return 1;; esac
    # With VLANs the LAN is br-lan.1, for example, and its ports belong to br-lan.
    for bridge in "$NH_LAN_DEV" "${NH_LAN_DEV%.*}"; do
        [ ! -d "/sys/class/net/$bridge/brif" ] || { NH_BRIDGE=$bridge; break; }
    done
}
# The shell's own read takes one byte at a time, and /proc/sys then gives only the first digit.
nh_sys() { NH_DATA=; [ ! -r "$1" ] || NH_DATA=$(head -n 1 "$1" 2>/dev/null); }
# A package update can switch "ip" to the small BusyBox one while a fuller one is
# still installed. Then use that: it also shows counters and a reported mtu.
nh_choose_ip() {
    case "$(readlink -f "$(command -v ip)" 2>/dev/null)" in */busybox) ;; *) return 0;; esac
    if [ -x /usr/libexec/ip-full ]; then ip() { /usr/libexec/ip-full "$@"; }
    elif [ -x /usr/libexec/ip-tiny ]; then ip() { /usr/libexec/ip-tiny "$@"; }
    fi
}
# Addresses and counters of all network devices, or of one.
nh_ip_counters() {
    if [ "$NH_PLAN" = 1 ] || ip -s link show dev lo > /dev/null 2>&1; then
        if [ "$#" = 0 ]; then nh_cmd ip -d -s link show; else nh_cmd ip -s link show dev "$1"; fi
        return
    fi
    nh_note '[the small BusyBox ip command has no counters, so they come from /proc/net/dev]'
    if [ "$#" = 0 ]; then nh_cmd ip link show; else nh_cmd ip link show dev "$1"; fi
    nh_cmd cat /proc/net/dev
}
nh_bridges() {
    if [ "$NH_PLAN" = 1 ] || command -v bridge > /dev/null 2>&1; then
        nh_cmd bridge link show; nh_cmd bridge vlan show
    else nh_optional brctl show; fi
}
# One phrase for a network port, for example: up 1000Mb/s full
nh_link() {
    [ -d "/sys/class/net/$1" ] || { echo missing; return; }
    nh_sys "/sys/class/net/$1/carrier"
    [ "$NH_DATA" = 1 ] || { echo down; return; }
    nh_sys "/sys/class/net/$1/speed"; link=$NH_DATA
    nh_sys "/sys/class/net/$1/duplex"
    case "$link" in ''|-*) echo up;; *) echo "up ${link}Mb/s $NH_DATA";; esac
}
# The ports behind the LAN; call nh_lan first.
nh_ports() {
    [ -n "$NH_BRIDGE" ] || { printf '%s\n' "$NH_LAN_DEV"; return; }
    for port in "/sys/class/net/$NH_BRIDGE/brif/"*; do [ ! -e "$port" ] || printf '%s\n' "${port##*/}"; done
}
nh_fact() { printf '%s\t%s\n' "$1" "${2:-unknown}" >> "$NH_FACTS"; }
nh_ping_fact() {
    [ -n "$2" ] || { nh_fact "$1" 'nothing to ping'; return; }
    nh_quiet ping "-$NH_FAMILY" -n -c 3 -W 2 "$2"
    average=$(sed -n 's,.*min/avg/max[^=]*= *[^/]*/\([0-9.]*\)/.*,\1,p' "$NH_TMP/command")
    nh_fact "$1" "${average:-no reply}"
}
# Short facts for comparing a good day with a bad one. Names starting with ~
# vary all the time, so only a change between "a number" and "no number" counts.
nh_facts() {
    NH_FACTS=$1; : > "$NH_FACTS"
    [ ! -r /etc/openwrt_release ] || nh_fact openwrt "$(. /etc/openwrt_release; printf '%s' "$DISTRIB_RELEASE")"
    NH_DEV= NH_PHY=
    nh_wan > /dev/null 2>&1
    nh_wan_json() { NH_DATA=; [ ! -f "$NH_TMP/wan.json" ] || nh_quiet jsonfilter -i "$NH_TMP/wan.json" -e "$1"; }
    nh_wan_json '@.up'; nh_fact wan_up "$NH_DATA"
    nh_wan_json '@.proto'; nh_fact wan_protocol "$NH_DATA"
    nh_fact wan_device "$NH_PHY"
    [ -z "$NH_PHY" ] || {
        nh_fact wan_link "$(nh_link "$NH_PHY")"
        nh_sys "/sys/class/net/$NH_PHY/mtu"; nh_fact wan_mtu "$NH_DATA"
        driver=$(readlink "/sys/class/net/$NH_PHY/device/driver" 2>/dev/null); [ -z "$driver" ] || nh_fact wan_driver "${driver##*/}"
    }
    nh_wan_json '@["ipv4-address"][0].address'
    case "$NH_DATA" in
        '') kind=none;;
        10.*|192.168.*|172.1[6-9].*|172.2?.*|172.3[01].*) kind='private (another router is in front)';;
        100.6[4-9].*|100.[7-9]?.*|100.1[01]?.*|100.12[0-7].*) kind='shared by the provider (CGNAT)';;
        *) kind=public;;
    esac
    nh_fact wan_address "$kind"
    nh_quiet ip "-$NH_FAMILY" route get "$NH_TARGET"; nh_next_hop "$NH_DATA"
    nh_fact way_out "${NH_ROUTE_DEV:-none}"
    nh_fact gateway "${NH_GATEWAY:-none}"
    nh_wan_json '@["dns-server"][*]'; nh_fact provider_dns "$(printf '%s\n' "${NH_DATA:-none}" | tr '\n' ' ' | sed 's/ $//')"
    if nh_lan > /dev/null 2>&1; then
        for port in $(nh_ports); do nh_fact "lan_port_$port" "$(nh_link "$port")"; done
    fi
    [ -z "$NH_ACCESS_POINT" ] || {
        if nh_quiet ping -n -c 2 -W 2 "$NH_ACCESS_POINT"; then nh_fact access_point answers; else nh_fact access_point 'no reply'; fi
    }
    running=; for program in AdGuardHome dnsmasq unbound odhcpd; do ! pidof "$program" >/dev/null 2>&1 || running="$running $program"; done
    nh_fact dns_dhcp_programs "${running# }"
    if command -v uci >/dev/null 2>&1; then
        shaper=$(uci -q get 'sqm.@queue[0].enabled')
        [ "$shaper" != 1 ] || nh_fact sqm_kbits "$(uci -q get 'sqm.@queue[0].download') down $(uci -q get 'sqm.@queue[0].upload') up"
    fi
    missing=; for tool in curl drill ethtool ip mtr openssl conntrack tc; do command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"; done
    missing=${missing# }; nh_fact missing_tools "${missing:-none}"
    nh_ping_fact '~ping_gateway_ms' "$NH_GATEWAY"
    nh_ping_fact '~ping_internet_ms' "$NH_TARGET"
    usual_timeout=$NH_TIMEOUT NH_TIMEOUT=5
    if command -v drill >/dev/null 2>&1; then
        nh_quiet drill "-$NH_FAMILY" -p "$NH_DNS_PORT" "@$NH_RESOLVER" "$NH_DOMAIN" "$NH_TYPE"
        nh_fact dns_answer "$(awk '{for(i=1;i<NF;i++)if($i=="rcode:"){sub(",","",$(i+1));print $(i+1);f=1;exit}} END{if(!f)print "no reply"}' "$NH_TMP/command")"
    elif nh_quiet nslookup "$NH_DOMAIN" "$NH_RESOLVER"; then nh_fact dns_answer NOERROR; else nh_fact dns_answer 'no reply'; fi
    nh_quiet curl -q --noproxy '*' "-$NH_FAMILY" --connect-timeout 4 --max-time 5 --silent --output /dev/null --write-out '%{time_total}' "$NH_URL"
    [ "$NH_CAPTURE_RC" = 0 ] || NH_DATA="failed (curl exit $NH_CAPTURE_RC)"
    nh_fact '~https_seconds' "$NH_DATA"
    NH_TIMEOUT=$usual_timeout
    nh_fact '~memory_free_mb' "$(awk '$1=="MemAvailable:"{print int($2/1024)}' /proc/meminfo)"
    nh_sys /proc/loadavg; nh_fact '~load' "${NH_DATA%% *}"
    nh_sys /proc/uptime; nh_fact '~uptime_hours' "$((${NH_DATA%%.*} / 3600))"
    nh_sys /proc/sys/net/netfilter/nf_conntrack_count; [ -z "$NH_DATA" ] || nh_fact '~connections' "$NH_DATA"
    nh_sys /sys/class/thermal/thermal_zone0/temp; [ -z "$NH_DATA" ] || nh_fact '~temperature_c' "$((NH_DATA / 1000))"
}
