# Command references

Consulted for the version 3 design. Runtime output remains authoritative for the installed tool version.

- [OpenWrt ubus](https://openwrt.org/docs/techref/ubus): logical interface status, l3_device, device, routes and advertised DNS.
- [OpenWrt network scripting](https://openwrt.org/docs/guide-developer/network-scripting): logical versus runtime devices.
- [curl manual](https://curl.se/docs/manpage.html): -q, --noproxy, --resolve, verification and cumulative timing fields.
- [OpenSSL 3.5 s_client](https://docs.openssl.org/3.5/man1/openssl-s_client/): -verify_return_error and -verify_hostname.
- [ldns drill source manual](https://github.com/NLnetLabs/ldns/blob/develop/drill/drill.1.in): -4/-6, -t, -D, -o CD, ports and record types.
- [MTR source](https://github.com/traviscross/mtr): finite report cycles and protocol options.
- [Linux conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): occupancy and maximum.
- [conntrack manual](https://netfilter.org/projects/conntrack-tools/conntrack-manpage.html): statistics and source filtering.
- [vnStat configuration](https://humdi.net/vnstat/man/vnstat.conf.html): SaveInterval in minutes and database location.
- [netifd source](https://github.com/openwrt/netifd/blob/master/ubus.c): l3_device is reported only while an interface is up.
- [OpenWrt sysupgrade source](https://github.com/openwrt/openwrt/blob/main/package/base-files/files/sbin/sysupgrade): which files an upgrade keeps.

This is not a claim that every target package/version has been exercised. BusyBox applet options vary. Nethelp retains unsupported-option errors and does not silently substitute a different conclusion.
- [Windows Terminal 1.22 notes](https://devblogs.microsoft.com/commandline/windows-terminal-preview-1-22-release): current terminals accept clipboard text through OSC 52.

## Design decisions

- **Nethelp collects evidence; it does not diagnose** (owner, December 2026). An AI agent reads the output. A single "what is wrong" verdict was proposed and rejected, because the tool exists to spare typing, not to replace the agent.
- **No outage diary.** It would need a program always running on the router. The owner chose the other proposals and left this one.
- **help is the only word for explanations** (owner, September 2026). There is no -why option.
- **No OpenWrt package** (owner, September 2026). Installing from GitHub is enough.
- **No speed test and no repairs.** Both change or load the network while someone is trying to understand it.
- **Commands are limited in shell**, not with the timeout command, which stock OpenWrt lacks.
