NH_ID=26
NH_NAME='report'
NH_SUMMARY='Save selected diagnostics with version, time and command output.'
NH_WHEN='Keep evidence for later comparison or share a reviewed report with a helper.'
NH_LOOK='Complete versus partial collection, actual commands and the private report path.'
NH_LIMIT='Reports contain real addresses and operational details. Secret filtering is best effort.'
nh_run() {
    nh_note 'nethelp 26 1 7 13 saves those checks; --output FILE does the same in a file you name.'
    nh_note '26 alone saves a broad selection, without the slow checks.'
}
