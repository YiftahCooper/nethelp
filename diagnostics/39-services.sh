NH_ID=39
NH_NAME='services'
NH_SUMMARY='Which router services are enabled and which are running.'
NH_WHEN='Something that should run, such as DNS, DHCP or SQM, may have stopped or never started.'
NH_LOOK='A service you rely on that is stopped or disabled, and repeated crashes in the log.'
NH_LIMIT='Many services do one job at start-up and are then correctly shown as stopped.'
nh_run() {
    nh_cmd_for 30 service
    nh_log_match logread 'procd.*(crash|respawn|failed)|segfault|killed process|out of memory'
}
