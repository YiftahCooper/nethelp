NH_ID=34
NH_NAME='compare'
NH_SUMMARY='Key facts now, beside those saved on a good day.'
NH_WHEN='First look at any problem, after running "nethelp save" once when things worked.'
NH_LOOK='Lines marked DIFFERENT, such as a slower link, another gateway or a missing program.'
NH_LIMIT='A difference is not automatically the cause: you may have changed it on purpose.'
nh_run() {
    if [ "$NH_PLAN" = 1 ]; then nh_note 'Reads link, address, route, DNS, HTTPS and resource facts; compares them with the saved copy.'; return; fi
    nh_facts "$NH_TMP/facts"; NH_BROKEN=0
    saved=$NH_STATE/good-day
    if [ ! -r "$saved" ]; then
        tr '\t' ' ' < "$NH_TMP/facts" | sed 's/^~//'
        nh_note '[nothing saved to compare with: run "nethelp save" once when the Internet works]'
        return
    fi
    printf 'Saved on %s\n' "$(date -r "$saved" '+%Y-%m-%d %H:%M')"
    awk -F '\t' '
        function number(v) {return v ~ /^[0-9.]+$/}
        FNR==NR {old[$1]=$2; order[++n]=$1; next}
        {now[$1]=$2; if(!($1 in old)) {order[++n]=$1; old[$1]="-"}}
        END {
            printf "%-20s %-34s %-34s\n", "", "now", "good day"
            for(i=1;i<=n;i++) {
                k=order[i]; v=(k in now) ? now[k] : "-"; name=k; sub(/^~/,"",name)
                differs=(k ~ /^~/) ? number(v)!=number(old[k]) : v!=old[k]
                printf "%-20s %-34s %-34s%s\n", name, v, old[k], differs ? " DIFFERENT" : ""
            }
        }' "$saved" "$NH_TMP/facts"
}
