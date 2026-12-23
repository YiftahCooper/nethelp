# Runs inside the box. Starts real OpenWrt services, a pretend provider ("isp"),
# a server behind a narrow link ("far") and a home access point ("home").
# All addresses are from the documentation ranges.
exec 2>&1
CASE=$1
mkdir -p /sys /tmp/run/netns /tmp/lock /tmp/log /tmp/resolv.conf.d /tmp/state /var/run/ubus /tmp/dnsmasq.d
mount -t sysfs sys /sys; mount -t tmpfs none /tmp/run/netns
: > /tmp/resolv.conf.d/resolv.conf.auto; echo 'nameserver 127.0.0.1' > /tmp/resolv.conf
sed -i 's,^logd:x:[0-9]*:[0-9]*:,logd:x:0:0:,' /etc/passwd
ip link set lo up
for n in isp far home; do ip netns add $n; ip netns exec $n ip link set lo up; done
I='ip netns exec isp'
ip link add eth1 type veth peer name isp0; ip link set isp0 netns isp
ip link add lan1 type veth peer name ap0; ip link set ap0 netns home
$I ip link add isp1 type veth peer name far0; $I ip link set far0 netns far
$I ip link set isp0 up; $I ip addr add 203.0.113.1/24 dev isp0
for a in 1.1.1.1 9.9.9.9 198.51.100.80; do $I ip addr add $a/32 dev lo; done
$I ip link set isp1 mtu 1400 up; $I ip addr add 198.51.100.129/30 dev isp1
ip netns exec far ip link set far0 mtu 1400 up; ip netns exec far ip addr add 198.51.100.130/30 dev far0; ip netns exec far ip route add default via 198.51.100.129
$I sh -c 'echo 1 > /proc/sys/net/ipv4/ip_forward'
ip netns exec home ip link set ap0 up; ip netns exec home ip addr add 192.0.2.2/24 dev ap0
cat > /tmp/isp.conf <<C
no-resolv
no-hosts
address=/example.com/198.51.100.80
interface=isp0
interface=lo
bind-dynamic
dhcp-range=203.0.113.50,203.0.113.99,255.255.255.0,2m
dhcp-option=3,203.0.113.1
dhcp-option=6,9.9.9.9
dhcp-leasefile=/tmp/isp.leases
C
cd /tmp || exit 1; openssl req -x509 -newkey rsa:2048 -nodes -keyout k.pem -out c.pem -days 30 -subj /CN=example.com -addext 'subjectAltName=DNS:example.com,DNS:cloudflare-dns.com' 2>/dev/null
cat c.pem > /etc/ssl/certs/ca-certificates.crt
for p in 443 853; do $I openssl s_server -accept $p -cert c.pem -key k.pem -www >/dev/null 2>&1 & done
mkdir -p /tmp/www; echo ok > /tmp/www/index.html; $I uhttpd -f -p 80 -h /tmp/www >/dev/null 2>&1 &
cat > /etc/config/network <<C
config interface 'loopback'
	option device 'lo'
	option proto 'static'
	list ipaddr '127.0.0.1/8'
config device
	option name 'br-lan'
	option type 'bridge'
	list ports 'lan1'
config interface 'lan'
	option device 'br-lan'
	option proto 'static'
	list ipaddr '192.0.2.1/24'
config interface 'wan'
	option device 'eth1'
	option proto 'dhcp'
C
case $CASE in
    # The LAN as VLAN 1 of the bridge, as OpenWrt sets it up on many routers, or as one plain port.
    vlan-lan) uci set network.lan.device=br-lan.1; uci add network bridge-vlan >/dev/null; uci set network.@bridge-vlan[0].device=br-lan
        uci set network.@bridge-vlan[0].vlan=1; uci add_list network.@bridge-vlan[0].ports=lan1:u\*; uci commit network;;
    single-lan) uci delete network.@device[0]; uci set network.lan.device=lan1; uci commit network;;
esac
uci set dhcp.@dnsmasq[0].port=54; uci commit dhcp
mkdir -p /etc/adguardhome; cat > /etc/adguardhome/adguardhome.yaml <<C
users:
  - name: someone
    password: synthetic-password-hash
dns:
  bind_hosts:
    - 127.0.0.1
  upstream_dns:
    - tls://1.1.1.1
    - https://example.com/dns-query
    - tls://9.9.9.9:8853
  bootstrap_dns:
    - 9.9.9.9
  upstream_mode: parallel
filtering:
  secret_list: hidden
C
ubusd & sleep 1; logd -S 64 & sleep 1
netifd >/dev/null 2>&1 &
dnsmasq -d --port=53 --listen-address=127.0.0.1 --bind-interfaces --resolv-file=/tmp/resolv.conf.d/resolv.conf.auto --cache-size=0 2>&1 | logger -t dnsmasq &
[ "$CASE" = no-address ] || $I dnsmasq -d -C /tmp/isp.conf >/dev/null 2>&1 &
wan_up() { ubus call network.interface.wan status 2>/dev/null | jsonfilter -e '@.up' 2>/dev/null | grep -qx true; }
if [ "$CASE" = no-address ]; then sleep 4; else n=0; until wan_up || [ $n = 12 ]; do sleep 1; n=$((n+1)); done; sleep 2; fi
echo "9999999999 02:00:00:00:00:07 192.0.2.7 kettle *" > /tmp/dhcp.leases
echo 1 > /proc/sys/net/ipv4/ip_forward
sh /src/install.sh > /tmp/install.log || cat /tmp/install.log
nethelp set access-point 192.0.2.2 >/dev/null
[ "$CASE" = no-address ] || nethelp save > /tmp/save.log
case $CASE in
    unplugged) $I ip link set isp0 down; sleep 2;;
    dead-dns) kill $($I pgrep -f isp.conf);;
    no-forwarding) for a in 1.1.1.1 9.9.9.9 198.51.100.80; do $I ip addr del $a/32 dev lo; $I ip route add blackhole $a/32; done;;
    blocked-443) $I nft 'add table inet t; add chain inet t i { type filter hook input priority 0; }; add rule inet t i tcp dport 443 drop';;
    # A package update can switch ip to the small BusyBox one, with the full one still there or not.
    healthy-more|small-ip) ln -sf ../bin/busybox /sbin/ip; [ "$CASE" = healthy-more ] || rm /usr/libexec/ip-full;;
    no-access-point) ip netns exec home ip link set ap0 down; sleep 1;;
esac
