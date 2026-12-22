NH_ID=40
NH_NAME='dns-upstreams'
NH_SUMMARY='The DNS servers this router forwards to, and whether each can be reached.'
NH_WHEN='Local DNS runs but does not answer, or answers with SERVFAIL or REFUSED.'
NH_LOOK='Upstreams with no connection. If every one fails while check 8 connects, their port may be blocked.'
NH_LIMIT='A connection is not a DNS answer. Plain port 53 upstreams are asked a real question.'
nh_run() {
    nh_optional uci -q get 'dhcp.@dnsmasq[0].server'
    nh_cmd cat /tmp/resolv.conf.d/resolv.conf.auto
    [ "$NH_PLAN" = 0 ] || { nh_note 'Reads the upstream, bootstrap and fallback lists from the AdGuard Home file, then tests each server.'; return; }
    file=$(uci -q get adguardhome.config.config_file)
    for file in "$file" /etc/adguardhome/adguardhome.yaml /etc/adguardhome.yaml /opt/AdGuardHome/AdGuardHome.yaml ''; do [ ! -r "$file" ] || break; done
    : > "$NH_TMP/upstreams"
    if [ -n "$file" ]; then
        nh_note "From $file:"
        # Only these lists and settings: the file also holds password hashes.
        awk '
            /^[^ ]/ {dns=($0 ~ /^dns:/); show=0; next}
            !dns {next}
            /^  [a-z_]+:/ {show=($1 ~ /^(upstream_dns|bootstrap_dns|fallback_dns):$/); if(show || $1 ~ /^(upstream_mode|upstream_timeout|upstream_dns_file):$/) print; next}
            show && /^ +- / {print}' "$file" | tee "$NH_TMP/adguard"
        awk '/^  [a-z_]+:/ {up=($1=="upstream_dns:" || $1=="fallback_dns:")} up && $1=="-" {print $2}' "$NH_TMP/adguard" | tr -d "\"'" > "$NH_TMP/upstreams"
    fi
    sed -n 's/^nameserver //p' /tmp/resolv.conf.d/resolv.conf.auto >> "$NH_TMP/upstreams" 2>/dev/null
    set -f
    for upstream in $(sort -u "$NH_TMP/upstreams"); do
        case "$upstream" in \#*|\[/*|sdns://*|quic://*|h3://*) nh_note "[not tested: $upstream]"; continue;; esac
        kind=${upstream%%://*}; [ "$kind" != "$upstream" ] || kind=plain
        server=${upstream#*://}; server=${server%%/*} port=
        case "$server" in \[*\]*) port=${server##*]}; port=${port#:}; server=${server#[}; server=${server%%]*};; *:*:*) ;; *:*) port=${server##*:}; server=${server%:*};; esac
        case "$server$port" in ''|*[!a-zA-Z0-9.:%-]*) nh_note "[not tested: $upstream]"; continue;; esac
        case "$kind" in
            tls) nh_tcp "$server" "${port:-853}";;
            https) nh_tcp "$server" "${port:-443}";;
            *) nh_dns "$server" "${port:-53}";;
        esac
    done
}
