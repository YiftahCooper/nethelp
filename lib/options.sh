# Defaults, command-line options and /etc/nethelp.conf.
nh_defaults() {
    NH_HELP=0 NH_PLAN=0 NH_PARALLEL=0 NH_INTERACTIVE=0 NH_COPY=0 NH_ENTRIES=0 NH_QUIET=0
    NH_ITEMS= NH_OUTPUT= NH_CONFIG=${NETHELP_CONFIG:-/etc/nethelp.conf} NH_CONFIG_EXPLICIT=0
    NH_STATE=${NETHELP_STATE:-/etc/nethelp}
    NH_WAN=wan NH_LAN=lan NH_INTERFACE= NH_PHYSICAL= NH_FAMILY=4 NH_TARGET= NH_PROTOCOL=icmp NH_PORT=443
    NH_RESOLVER= NH_DNS_PORT=53 NH_SECONDARY= NH_SECONDARY_PORT=54 NH_DOMAIN=example.com NH_TYPE=A
    NH_COUNT=3 NH_INTERVAL=5 NH_SECONDS=30 NH_TIMEOUT=10 NH_DAYS=30
    NH_URL=https://example.com/ NH_CONNECT_IP= NH_TLS_ENDPOINT=1.1.1.1:853 NH_TLS_NAME=cloudflare-dns.com
    NH_CLIENT= NH_ACCESS_POINT=
}
# Every setting works as --name VALUE, in the configuration file and with "set".
nh_value() {
    key=$1 value=$2
    case "$value" in ''|*[!a-zA-Z0-9_./:@%+=,-]*|-*) nh_error "Invalid value for $key"; return 2;; esac
    case "$key" in
        # Names would need DNS, which is often what is broken.
        target|client|access-point|connect-ip)
            case "$value" in
                *[!0-9a-fA-F.:]*) ;;
                *[0-9].*[0-9].*[0-9].*[0-9]|*:*:*) false;;
            esac && { nh_error "$key must be an IP address, for example 192.0.2.2, not: $value"; return 2; };;
    esac
    case "$key" in
        wan) NH_WAN=$value;; lan) NH_LAN=$value;; interface) NH_INTERFACE=$value;; physical) NH_PHYSICAL=$value;;
        family) NH_FAMILY=$value;; target) NH_TARGET=$value;; protocol) NH_PROTOCOL=$value;; port) NH_PORT=$value;;
        resolver) NH_RESOLVER=$value;; dns-port) NH_DNS_PORT=$value;;
        secondary) NH_SECONDARY=$value;; secondary-port) NH_SECONDARY_PORT=$value;;
        domain) NH_DOMAIN=$value;; type) NH_TYPE=$value;;
        count) NH_COUNT=$value;; interval) NH_INTERVAL=$value;; seconds) NH_SECONDS=$value;;
        timeout) NH_TIMEOUT=$value;; days) NH_DAYS=$value;;
        url) NH_URL=$value;; connect-ip) NH_CONNECT_IP=$value;;
        tls-endpoint) NH_TLS_ENDPOINT=$value;; tls-name) NH_TLS_NAME=$value;;
        client) NH_CLIENT=$value;; access-point) NH_ACCESS_POINT=$value;;
        *) nh_error "Unknown option: $key"; return 2;;
    esac
}
nh_load_config() {
    if [ ! -f "$NH_CONFIG" ]; then
        [ "$NH_CONFIG_EXPLICIT" = 0 ] && return 0
        nh_error "Configuration not found: $NH_CONFIG"; return 2
    fi
    while IFS= read -r line || [ -n "$line" ]; do
        line=$(printf '%s' "$line" | tr -d '\r')
        case "$line" in ''|\#*|"${NH_REPLACING:-#}="*) continue;; esac
        case "$line" in
            *=*) nh_value "${line%%=*}" "${line#*=}";;
            *) nh_error "Expected key=value in configuration, not: $line"; false;;
        esac && continue
        # A bad saved line must not block every check during an outage.
        [ "$NH_CONFIG_EXPLICIT" = 0 ] || return 2
        nh_error "Skipped that line of $NH_CONFIG. Fix it with: nethelp set OPTION VALUE"
    done < "$NH_CONFIG"
}
nh_range() {
    case "$2" in ''|*[!0-9]*) nh_error "$1 must be numeric"; return 2;; esac
    [ "${#2}" -le 5 ] && [ "$2" -ge "$3" ] && [ "$2" -le "$4" ] && return 0
    nh_error "$1 must be $3..$4"; return 2
}
nh_validate_options() {
    case "$NH_FAMILY" in
        4) : "${NH_TARGET:=1.1.1.1}" "${NH_RESOLVER:=127.0.0.1}";;
        6) : "${NH_TARGET:=2606:4700:4700::1111}" "${NH_RESOLVER:=::1}";;
        *) nh_error 'family must be 4 or 6'; return 2;;
    esac
    case "$NH_PROTOCOL" in icmp|tcp|udp) ;; *) nh_error 'protocol must be icmp, tcp or udp'; return 2;; esac
    nh_range count "$NH_COUNT" 1 20 && nh_range interval "$NH_INTERVAL" 1 60 &&
    nh_range seconds "$NH_SECONDS" 1 300 && nh_range timeout "$NH_TIMEOUT" 1 60 &&
    nh_range port "$NH_PORT" 1 65535 && nh_range dns-port "$NH_DNS_PORT" 1 65535 &&
    nh_range secondary-port "$NH_SECONDARY_PORT" 1 65535 && nh_range days "$NH_DAYS" 1 3650 || return 2
    case "$NH_URL" in https://*) ;; *) nh_error 'url must use https://'; return 2;; esac
    authority=${NH_URL#https://}; authority=${authority%%/*}
    case "$authority" in *@*) nh_error 'Credential-bearing URLs are not supported'; return 2;; esac
    case "$NH_INTERFACE$NH_PHYSICAL$NH_WAN$NH_LAN" in *[!a-zA-Z0-9_.:-]*) nh_error 'Invalid interface name'; return 2;; esac
}
# nethelp set KEY VALUE: remember an option in the configuration file.
nh_set() {
    [ "$#" = 2 ] || { nh_error 'Use: nethelp set OPTION VALUE, for example: nethelp set access-point 192.0.2.2'; return 2; }
    NH_REPLACING=${1#--}
    nh_load_config && nh_value "${1#--}" "$2" && nh_validate_options || return 2
    { [ ! -f "$NH_CONFIG" ] || grep -v "^${1#--}=" "$NH_CONFIG"; printf '%s=%s\n' "${1#--}" "$2"; } > "$NH_CONFIG.new" &&
        mv "$NH_CONFIG.new" "$NH_CONFIG" || { nh_error "Could not write $NH_CONFIG"; return 3; }
    nh_note "Saved in $NH_CONFIG: ${1#--}=$2"
}
