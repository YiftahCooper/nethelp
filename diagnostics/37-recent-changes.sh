NH_ID=37
NH_NAME='recent-changes'
NH_SUMMARY='Settings and packages changed lately, and changes not yet applied.'
NH_WHEN='It worked before. Find out what was changed since, by a person, an update or a tool.'
NH_LOOK='Files changed shortly before the trouble began; --days sets how far back to look.'
NH_LIMIT='Shows which files changed, not what changed in them. A system upgrade can reset dates.'
nh_run() {
    nh_cmd date -u
    nh_cmd uptime
    nh_cmd cat /etc/openwrt_release
    nh_cmd find /etc -type f ! -path '/etc/ssl/certs/*' -mtime "-$NH_DAYS" -exec ls -l '{}' +
    packages=/lib/apk/packages; [ -d "$packages" ] || packages=/usr/lib/opkg/info
    nh_cmd find "$packages" -name '*.list' -mtime "-$NH_DAYS"
    # The package log says from which version to which. It is lost on restart.
    if [ "$NH_PLAN" = 1 ] || [ -f /var/log/apk.log ]; then
        nh_cmd ls -l /var/log/apk.log
        nh_cmd grep -E '^Running|^\([0-9]+/[0-9]+\)|^ERROR' /var/log/apk.log
    fi
    [ "$NH_PLAN" = 0 ] || { nh_cmd uci changes; return; }
    # Values can be passwords, so show only the names of pending settings.
    nh_quiet uci changes
    if [ -n "$NH_DATA" ]; then nh_note 'Settings changed but not applied:'; printf '%s\n' "$NH_DATA" | sed 's/=.*//'
    else nh_note 'No settings are waiting to be applied.'; fi
}
