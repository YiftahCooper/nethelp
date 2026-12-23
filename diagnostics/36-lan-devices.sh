NH_ID=36
NH_NAME='lan-devices'
NH_SUMMARY='Devices the router knows, their state, and recent address (DHCP) events.'
NH_WHEN='Devices cannot connect, get no address, or you need to see who is still there.'
NH_LOOK='REACHABLE or STALE means seen recently; FAILED means it stopped answering. Many failures on one port point at what hangs on it.'
NH_LIMIT='A sleeping phone looks the same as a disconnected one. Names come from the devices themselves.'
nh_run() {
    if [ "$NH_PLAN" = 1 ]; then nh_cmd ip neigh show dev '<lan-device>'; nh_cmd brctl showmacs '<lan-device>'; nh_cmd cat /tmp/dhcp.leases; return; fi
    nh_lan || return
    nh_quiet ip neigh show dev "$NH_LAN_DEV"; printf '%s\n' "$NH_DATA" > "$NH_TMP/neigh"
    : > "$NH_TMP/macs"
    if [ -d "/sys/class/net/$NH_LAN_DEV/brif" ]; then
        nh_quiet brctl showmacs "$NH_LAN_DEV"; printf '%s\n' "$NH_DATA" > "$NH_TMP/macs"
        for port in $(nh_ports "$NH_LAN_DEV"); do
            nh_sys "/sys/class/net/$NH_LAN_DEV/brif/$port/port_no"; printf 'port %s %s\n' "$((NH_DATA))" "$port" >> "$NH_TMP/ports"
        done
    fi
    leases=/tmp/dhcp.leases; [ -r "$leases" ] || leases=/dev/null
    touch "$NH_TMP/ports"
    awk -v ap="$NH_ACCESS_POINT" '
        FILENAME ~ /ports$/ {port[$2]=$3; next}
        FILENAME ~ /macs$/ {if($1 ~ /^[0-9]+$/) on[$2]=port[$1]; next}
        FILENAME ~ /leases$/ {name[$3]=$4; mac[$3]=$2; if(!($3 in seen)) {seen[$3]="not seen"; list[++n]=$3}; next}
        $1 ~ /^fe80/ {next}
        NF {if(!($1 in seen)) list[++n]=$1; seen[$1]=$NF; for(i=1;i<NF;i++) if($i=="lladdr") mac[$1]=$(i+1)}
        END {
            if(ap!="" && (name[ap]=="" || name[ap]=="*")) name[ap]="(access point)"
            printf "%-26s %-24s %-11s %s\n", "address", "name", "state", "port"
            for(i=1;i<=n;i++) {a=list[i]; m=mac[a]; printf "%-26s %-24s %-11s %s\n", a, (name[a]=="" || name[a]=="*") ? "-" : name[a], seen[a], on[m]=="" ? "-" : on[m]}
        }' "$NH_TMP/ports" "$NH_TMP/macs" "$leases" "$NH_TMP/neigh"
    nh_cmd pidof dnsmasq odhcpd
    nh_log_match logread 'dnsmasq-dhcp.*(NAK|no address|not using|ignored|wrong|DECLINE)|no address range'
}
