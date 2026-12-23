# Nethelp

**Internet broken, but you can still SSH into your OpenWrt router? Start here.**

Nethelp is a numbered set of read-only network checks for an OpenWrt router. It is made for one situation: the Internet is down or slow, an AI agent is helping, and the person at the router should not have to type long commands. The agent names the numbers, the person runs them, and the agent reads the pasted output.

**Nethelp collects evidence. It does not diagnose, and it is not meant to replace the agent.** Each check prints the commands it ran and their real output, so the agent can judge for itself.

It does **not** repair your network, restart services, renew leases, change firewall rules, upgrade packages or upload reports. It is not a speed-test service or a background monitor.

Version: **3.1.3.** Every check is tested on OpenWrt 25.12.6 in an isolated copy, with a pretend provider that fails in different ways. Parts that need real hardware (USB adapter, temperature, power) can only be proven on a real router.

License: [GNU GPLv3](LICENSE).

## For AI agents

The person you are helping has SSH access to the router and may only have a phone connection.

- Ask for one command, for example **nethelp copy down** or **nethelp copy 29 6 7**. It runs the checks and puts the output on their computer's clipboard, so they only paste it to you. Without **copy** it is just printed.
- Pick from the [groups](#groups) or the [full list](#diagnostic-reference). Prefer a numbered check to dictating shell commands. The [options](#options) change targets, interfaces, resolvers and counts.
- **Check 34** is a good first look if the person ran **nethelp save** on a good day: it shows key facts now beside the saved ones.
- **nethelp --commands 7 13** shows what a check would run, without running it. The linked source files are exact.
- Checks never change the router's network. If a repair is needed, propose it to the person separately.
- Read [Understanding the output](#understanding-the-output) first: some lines describe the collection, not the network.
- Do not assume the router provides the Wi-Fi. If a separate access point does, check 35 shows whether it is reachable, but not its radio.

If the agent cannot open this page, run **nethelp copy help** and paste. That list is stored on the router and works without Internet.

## On a good day

~~~sh
nethelp save
nethelp set access-point 192.0.2.2
~~~

**save** remembers how things look when they work: link speed, gateway, DNS servers, response times and more. Run it again after you change your setup. It refuses to save while the Internet is down. **set** remembers any option from the list below, here the address of a separate Wi-Fi access point. Both are kept through OpenWrt upgrades, in **/etc/nethelp/** and **/etc/nethelp.conf**.

## Groups

| Group | Checks | Use it when |
|---|---|---|
| **down** | 29 4 6 7 8 13 | There is no Internet at all. |
| **dns** | 12 13 14 16 40 38 | IP addresses work but names do not. |
| **slow** | 5 10 19 20 21 32 | It is slow or drops out. Takes about a minute. |
| **wifi** | 35 36 | Wi-Fi or devices at home have trouble. |
| **restart** | 1 25 37 39 | After a restart, a crash or a change. |

Other useful selections: **9 30** compares HTTPS with and without DNS, **33 18** follows one device through the router, **11** tests large packets, and **2 3** list interfaces and routes.

A failed ping does not prove a fault at the provider: some networks ignore ping. Check 8 or 9 working while 7 fails points to that. An address from the provider does not prove that the provider forwards traffic.

## Using it

~~~sh
nethelp                      # list everything, then ask what to run
nethelp down                 # a group
nethelp 29 6 7               # numbers, names or both; commas are fine
nethelp copy 29 6 7          # run and copy the output to your computer
nethelp help 7               # explain without running (also: -h 7, 7 -h)
nethelp 26 29 6 7            # save a report in a private file
nethelp 7 --output /tmp/a.txt
nethelp update               # install the newest version from this repository
nethelp version
~~~

- A typo rejects the whole selection before anything runs. Repeated numbers run once.
- At the prompt, type the same words, for example **copy 6 7** or **help 7**. Ctrl+C stops a running check and returns to the prompt.
- **copy** needs a terminal that accepts OSC 52, such as Windows Terminal, iTerm2 or kitty, and a normal SSH login. If nothing pastes, select the text by hand.
- **--parallel** runs two checks at a time. Checks 21 and 32 measure over time and always run alone.

## Diagnostic reference

Each file holds one check: its explanation and its exact commands.

| # | Check and source | What it checks |
|---|---|---|
| 1 | [router-status](diagnostics/01-router-status.sh) | System time, uptime, resources, power and temperature. |
| 2 | [interfaces](diagnostics/02-interfaces.sh) | Logical interfaces, link state, addresses, bridges and VLANs. |
| 3 | [routes-neighbours](diagnostics/03-routes-neighbours.sh) | IPv4/IPv6 routes, policy rules and neighbours. |
| 4 | [wan-link](diagnostics/04-wan-link.sh) | WAN driver, negotiated Ethernet link and USB topology. |
| 5 | [wan-errors](diagnostics/05-wan-errors.sh) | WAN counters, receive processing and CPU steering state. |
| 6 | [gateway-ping](diagnostics/06-gateway-ping.sh) | Selected next-hop neighbour state and a bounded ping. |
| 7 | [public-ping](diagnostics/07-public-ping.sh) | Bounded ICMP reachability to a chosen target. |
| 8 | [tcp443](diagnostics/08-tcp443.sh) | A TCP connection without DNS or TLS. |
| 9 | [https-timing](diagnostics/09-https-timing.sh) | Verified HTTPS with DNS, TCP, TLS and response timings. |
| 10 | [mtr](diagnostics/10-mtr.sh) | A finite hop-by-hop path report. |
| 11 | [mtu-path](diagnostics/11-mtu-path.sh) | Whether full-size packets get through, or only small ones. |
| 12 | [dns-listeners](diagnostics/12-dns-listeners.sh) | TCP and UDP listeners plus local DNS processes. |
| 13 | [local-dns](diagnostics/13-local-dns.sh) | A question to the configured primary DNS resolver. |
| 14 | [second-dns](diagnostics/14-second-dns.sh) | The same question to an explicitly selected secondary resolver. |
| 15 | [dnssec](diagnostics/15-dnssec.sh) | Valid and deliberately bogus signed DNS responses. |
| 16 | [dns-compare](diagnostics/16-dns-compare.sh) | The same DNS question through system, local, ISP and public paths. |
| 17 | [upstream-tls](diagnostics/17-upstream-tls.sh) | Strict certificate-verified TLS to a DNS-over-TLS endpoint. |
| 18 | [firewall-nat](diagnostics/18-firewall-nat.sh) | Active firewall/NAT rules and selected routing context. |
| 19 | [conntrack](diagnostics/19-conntrack.sh) | Connection-tracking occupancy and error statistics. |
| 20 | [sqm](diagnostics/20-sqm.sh) | Configured SQM instances and all active queueing disciplines. |
| 21 | [counter-delta](diagnostics/21-counter-delta.sh) | Changes in the counters of the WAN and every LAN port over a few seconds. |
| 22 | [wan-log](diagnostics/22-wan-log.sh) | Retained WAN, driver, DHCP and PPP events. |
| 23 | [dns-log](diagnostics/23-dns-log.sh) | Retained DNS service errors, not browsing query history. |
| 24 | [firewall-log](diagnostics/24-firewall-log.sh) | Already-recorded firewall drops and firewall service errors. |
| 25 | [reboot-log](diagnostics/25-reboot-log.sh) | Current boot identity and retained crash/power evidence. |
| 26 | [report](diagnostics/26-report.sh) | Save selected diagnostics with version, time and command output. |
| 27 | [commands](diagnostics/27-commands.sh) | Offline command recipes from the diagnostic implementations. |
| 28 | [traffic-history](diagnostics/28-traffic-history.sh) | vnStat historical totals with timestamp and storage context. |
| 29 | [wan-status](diagnostics/29-wan-status.sh) | WAN protocol, acquisition state, addresses, routes and advertised DNS. |
| 30 | [https-no-dns](diagnostics/30-https-no-dns.sh) | Verified HTTPS using a supplied host-to-IP mapping. |
| 31 | [dns-transport](diagnostics/31-dns-transport.sh) | The identical DNS question over UDP and TCP. |
| 32 | [connectivity-watch](diagnostics/32-connectivity-watch.sh) | A short, finite timestamped reachability watch. |
| 33 | [client-path](diagnostics/33-client-path.sh) | Router-side routing and neighbour evidence for one explicit client. |
| 34 | [compare](diagnostics/34-compare.sh) | Key facts now, beside those saved on a good day. |
| 35 | [wifi](diagnostics/35-wifi.sh) | The access point, and this router's own Wi-Fi if it has any. |
| 36 | [lan-devices](diagnostics/36-lan-devices.sh) | Devices the router knows, their state, and recent address (DHCP) events. |
| 37 | [recent-changes](diagnostics/37-recent-changes.sh) | Settings and packages changed lately, and changes not yet applied. |
| 38 | [clock](diagnostics/38-clock.sh) | The router's clock against an Internet server, without DNS. |
| 39 | [services](diagnostics/39-services.sh) | Which router services are enabled and which are running. |
| 40 | [dns-upstreams](diagnostics/40-dns-upstreams.sh) | The DNS servers this router forwards to, and whether each can be reached. |

## Options

~~~sh
# Logical WAN renamed, or hardware device different from its L3 interface:
nethelp 2 4 29 --wan wan --interface pppoe-wan --physical eth2

# Compare another numeric Internet destination:
nethelp 7 8 --target 9.9.9.9

# IPv6 has IPv6 defaults; record type is independent of transport family:
nethelp 7 --family 6
nethelp 13 --family 6 --resolver ::1 --type AAAA

# A second local DNS server that is not in the dnsmasq settings:
nethelp 14 16 --secondary 127.0.0.1 --secondary-port 54

# DNS query and protocol comparison:
nethelp 13 31 --domain example.com --type AAAA --resolver 127.0.0.1
nethelp 10 --protocol tcp --port 443 --target 1.1.1.1

# Observe briefly; this is not a daemon:
nethelp 32 --seconds 60 --interval 5
nethelp 21 --interface eth2 --interval 10

# Router-side investigation for one client; documentation-only sample address:
nethelp 33 --client 192.0.2.25
nethelp 19 --entries --client 192.0.2.25

# Changes made in the last week:
nethelp 37 --days 7
~~~

For check 30, supply **--url https://HOST/** and **--connect-ip IP** using a mapping known to be current. Nethelp preserves the HTTPS hostname, SNI and certificate verification using curl --resolve. A guessed/stale IP gives misleading failures, so no permanent service-IP mapping is bundled.

Check 17 uses a configurable DNS-over-TLS endpoint and certificate name:
~~~sh
nethelp 17 --tls-endpoint 1.1.1.1:853 --tls-name cloudflare-dns.com
~~~
It verifies a TLS handshake, not a DNS transaction. It is not a DoH test.

### Local configuration

**nethelp set OPTION VALUE** writes to **/etc/nethelp.conf**. You can also edit that file; see [the example](config/nethelp.conf.example). Or select another file with **--config FILE**. Configuration is plain key=value data, **not executable shell**. Do not put credentials in it. No configuration is loaded from the current directory. An unusable line in **/etc/nethelp.conf** is reported and skipped, so it cannot block a check; a file named with **--config** must be correct.

Precedence: **CLI override → local config → runtime device discovery → documented default**.

Defaults: logical WAN **wan**; L3/physical devices discovered from its ubus status; public target **1.1.1.1** (IPv6: **2606:4700:4700::1111**); primary resolver **127.0.0.1:53** (IPv6: **[::1]:53**); question **example.com A**; HTTPS **https://example.com/**; DoT **1.1.1.1:853**, certificate name **cloudflare-dns.com**. These public control endpoints are not your private topology.

Checks 14 and 16 look for a second resolver in the router's own dnsmasq settings: if dnsmasq uses a port other than 53, they ask it there. **--secondary** and **--secondary-port** override that. The selected WAN is not inferred from every VPN/default route: choose --wan for another logical uplink. Gateway ping shows the route actually selected for the target; that may be a VPN rather than the named WAN. Device overrides do not rewrite routing. --interface binds ping and selects device-oriented checks; other protocols use existing system routing unless their displayed command says otherwise.

**--count** 1–20 (default 3), **--timeout** 1–60 seconds per command (default 10; ping, mtr and curl get longer when their own settings need it), **--interval** 1–60 seconds (default 5), **--seconds** 1–300 seconds for the watch (default 30). A multi-command diagnostic can take longer than one timeout. The watch bounds its own observation window using monotonic uptime; process cleanup may add up to two seconds.

## Understanding the output

Each section starts with its number/name, then dollar-prefixed commands and native output. Nonzero command exits remain visible.

- **[check incomplete: ...]** means some evidence could not be collected: a tool is missing, or a local command failed or was stopped early. No such line means the check ran in full, not that the network is healthy.
- **[no answer: stopped after 10s]** means the network or server did not reply in time. That is a finding, not a fault in Nethelp.
- **WAN 'wan' is not up** means OpenWrt has no connection or address on that interface. Checks 2, 4, 5, 6, 21 and 22 then examine its network adapter instead.
- **DIFFERENT** in check 34 marks a changed fact, not a cause. Times and loads vary, so they are marked only when a number became "no reply" or the other way round.
- Quick lookups, such as finding the WAN device, are not shown unless they fail. Check 29 shows the full WAN status.
- **[and 359 more like it ...]** in a log check stands for repeated lines that differ only in time. **--entries** shows every one.
- **[the router started at ...]** under a log means the lines dated earlier have a wrong date. Many routers have no clock battery, so they log false dates until they reach a time server.
- Empty or unavailable logs are labelled as such. Nethelp searches the **whole retained log**, not an arbitrary last 100/500 lines, but cannot recover overwritten records.
- Some old ip/ethtool implementations lack an option. Their errors stay visible; do not interpret them as an empty table.
- AQM drops/HTB overlimits can be intentional. Driver receive errors, kernel drops and SQM drops are different counters.
- Router-originated probes do not prove that LAN-client forwarding works. Check 33 provides router-side context but cannot see the client DNS configuration.
- DNS responses may be cached, filtered or intercepted. An external server address is not proof the request reached that server.
- DNSSEC DO asks for DNSSEC records; it is not a claim of local cryptographic validation. Compare valid/bogus/CD results and the AD flag cautiously.
- vnStat totals remain visible when stale or the daemon is stopped. Freshness uses twice the configured SaveInterval plus 60 seconds; it is a heuristic, not a guarantee. The backing filesystem is shown rather than assumed persistent.

Exit codes: **0** the checks ran (read their results), **2** wrong request or configuration, or the report file already exists, **3** something could not be collected or saved, **130** cancelled.

## Reports and privacy

Reports from check 26 are private files under **/tmp**, lost when the router restarts, and never replace an existing file. With **--output FILE** you choose the place. A finished report ends with **[end of report]**.

**Output includes your IP and hardware addresses and device names**, because an agent needs them. Lines that look like passwords, tokens, Wi-Fi keys or private keys are removed, but no filter is perfect: look through the text before you post it publicly. Check 36 lists the devices in your home. Check 23 shows DNS errors, not browsing history, and connection lists need a chosen **--client**.

This repository holds source, documentation and invented test data only. Never commit real output or configuration.

## Installation and updates

Runtime: **POSIX sh/BusyBox ash** and standard OpenWrt utilities. No Python, Node, web UI or background daemon is needed on the router.

Optional tools are used by individual checks: **ubus/jsonfilter**, **ip**, **ethtool**, **lsusb**, **drill**, **curl**, **openssl**, **mtr**, **iwinfo**, **nft**, **conntrack**, **tc**, and **vnstat**. Thermal and Raspberry Pi power tools are optional. Missing optional tools do not prevent help or unrelated checks.

Do not install a huge bundle blindly. Use the check you need, inspect its missing-tool message, then install the corresponding package for your exact OpenWrt release. Package names/availability differ across versions; Nethelp does not install packages.

**First installation.** In the router's SSH shell, as root:
~~~sh
cd /tmp && curl -fsSL -o nethelp.tgz https://github.com/YiftahCooper/nethelp/archive/refs/heads/main.tar.gz && tar -xzf nethelp.tgz && sh nethelp-main/install.sh
~~~
From a Git clone or a downloaded ZIP, copy the folder to the router and run **sh install.sh** inside it. No packages or prompts are involved.

**Later versions:** run **nethelp update**. It downloads the current version from this repository and runs its installer. Nethelp never updates by itself.

The installer prints the installed command, the check result and an exact undo command. It runs no Internet probes. If it reports a failure, the previous command is still in place.

The installer copies everything to a new directory, checks the shell syntax and runs one harmless local command through the real runner. Only then does it move the copy to **/usr/lib/nethelp/** and replace the launcher, **/usr/bin/nethelp**. If the new command does not start, the previous one is put back automatically.

**/etc/nethelp.conf**, reports, router settings, packages and network services are not changed. No reboot is needed. Runtime files are copied out of the checkout, so a later **git pull** does not alter the active command.

To return to the version you had before, run **sh /usr/lib/nethelp/install.sh --undo**. One previous version is kept, in **/usr/lib/nethelp.previous/**.

### OpenWrt upgrades

An OpenWrt upgrade replaces the whole system and keeps only the files on its keep lists. The installer adds **/lib/upgrade/keep.d/nethelp**, which keeps the command, its files, your settings, the saved good day and that list itself. This works when you upgrade with settings kept. To see it on the router, run:
~~~sh
sysupgrade -l | grep nethelp
~~~
The optional tools listed above are separate packages: Attended Sysupgrade includes them in the new system, but a plain firmware image does not.

For a non-system installation, use **sh install.sh --prefix /an/existing/writable/directory** and run its **bin/nethelp**. Keep this directory private and owned by the account that will execute Nethelp. The normal router installation is root-owned and intended for root's diagnostic sessions.

To look without installing, run **sh bin/nethelp help 7** in the downloaded folder.

## Source and tests

- [bin/nethelp](bin/nethelp): entry point.
- [diagnostics/](diagnostics/): one file per check.
- [lib/main.sh](lib/main.sh): groups, menu, reports, copy, save and update.
- [lib/run.sh](lib/run.sh): running commands with time limits, and filtering secrets.
- [lib/network.sh](lib/network.sh): finding the WAN and LAN, shared probes, good-day facts.
- [lib/options.sh](lib/options.sh): options and configuration.
- [install.sh](install.sh): install, undo and upgrade protection.
- [docs/SOURCES.md](docs/SOURCES.md): references and design decisions.

Tests need Python 3 on a development computer, not on the router:
~~~sh
python3 -m unittest discover -s tests          # no network, stand-in tools
sh tests/openwrt/box.sh prepare                # once: download OpenWrt (Linux, bubblewrap)
python3 tests/openwrt/test_openwrt.py NetworkTests &   # every check on real OpenWrt
python3 tests/openwrt/test_openwrt.py ProgramTests; wait   # upgrades, copy, cancelling
~~~
The second suite installs Nethelp in isolated copies of OpenWrt and breaks a pretend provider: no address, unplugged, dead DNS, nothing forwarded, a blocked port, a narrow path and a missing access point. It also replays an OpenWrt upgrade. Its copies stay in **.backup-scratch/openwrt**, about 300 MB per run; delete that folder when you are done. One test keeps private addresses and paths out of this repository.
