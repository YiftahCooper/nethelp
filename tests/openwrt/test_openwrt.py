"""Run the installed program on real OpenWrt while a pretend provider fails.

Linux with bubblewrap only. Prepare once with: sh tests/openwrt/box.sh prepare
"""
import base64
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import pty
import re
import select
import signal
import subprocess
import tempfile
import time
import unittest

BOX = Path(__file__).with_name('box.sh')
READY = BOX.parents[2] / '.backup-scratch/openwrt/ready'
RUN = Path(tempfile.mkdtemp(prefix='run-', dir=READY.parent)) if READY.exists() else None  # new copies every time
# case: commands. Each case runs in its own copy of OpenWrt, all at once: they mostly wait.
CASES = {
    'healthy': ['34', '29', '4', '6', '7', '8', '13', '14', '17', '35', '36', '38', '40', '21 --interval 1'],
    'healthy-more': ['1', '2', '3', '5', '9', '11 --target 198.51.100.130', '12', '15', '16', '18', '19', '20'],
    'healthy-slow': ['10', '32 --seconds 4 --interval 2'],
    'healthy-rest': ['22', '23', '24', '25', '28', '30', '31', '33 --client 192.0.2.7', '37', '39', '27', '26 7'],
    'small-ip': ['2', '5', '7', '33 --client 192.0.2.7', '34'],
    'no-address': ['down', 'save', '34'],
    'unplugged': ['down', '34', '22'],
    'dead-dns': ['13', '34', '40'],
    'no-forwarding': ['7 8', '34'],
    'blocked-443': ['7 8 9', '34'],
    'vlan-lan': ['34', '35', '36', '21 --interval 1'],
    'single-lan': ['34', '35', '36', '21 --interval 1'],
    'no-access-point': ['wifi', '34'],
}

def run_case(case):
    script = f'. /src/tests/openwrt/lab.sh {case}\n' + ''.join(
        f'echo "@@@ {c}"; nethelp {c}; echo "@@@exit $?"\n' for c in CASES[case])
    r = subprocess.run(['sh', str(BOX), 'run', f'{RUN.name}/{case}', 'sh', '-c', script], text=True, errors='replace',
                       stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=100)
    (RUN / f'{case}.log').write_text(r.stdout)
    found = re.findall(r'^@@@ (.*?)\n(.*?)^@@@exit (\d+)$', r.stdout, re.S | re.M)
    return {name: (int(code), text) for name, text, code in found}

@unittest.skipUnless(READY.exists(), 'run "sh tests/openwrt/box.sh prepare" first')
class NetworkTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with ThreadPoolExecutor(len(CASES)) as pool:
            cls.out = dict(zip(CASES, pool.map(run_case, CASES)))

    def check(self, case, command, *expected, code=0, absent=()):
        actual, text = self.out[case][command]
        for item in expected:
            self.assertRegex(text, item, f'{case}: {command}')
        for item in absent:
            self.assertNotRegex(text, item, f'{case}: {command}')
        if code is not None:
            self.assertEqual(actual, code, text)

    def test_healthy_network(self):
        self.check('healthy', '34', r'wan_up +true +true *\n', r'access_point +answers', r'dns_answer +NOERROR', absent=['DIFFERENT', 'unknown'])
        self.check('healthy', '6', r'0% packet loss')
        self.check('healthy', '8', r'tcp=connected to 1\.1\.1\.1 port 443')
        self.check('healthy', '13', 'rcode: NOERROR')
        self.check('healthy', '14', 'found dnsmasq on port 54')
        self.check('healthy', '17', 'Verification: OK')
        self.check('healthy', '21 --interval 1', r'device=eth1 elapsed_seconds=[12] rx_bytes_delta=\d', r'device=lan1 .*transmit_stalls_delta=0')
        self.check('healthy', '35', '0% packet loss', r'lan_port=lan1 up.* tx_errors=0 .*transmit_stalls=0', r'driver counters above zero.*: ', 'qdisc noqueue')
        self.check('healthy', '36', r'192\.0\.2\.7 +kettle', r'192\.0\.2\.2 +\(access point\) +(REACHABLE|DELAY|STALE|PROBE) +lan1', code=None)
        self.check('healthy-rest', '33 --client 192.0.2.7', r'route get 1\.1\.1\.1 from 192\.0\.2\.7 iif br-lan\n1\.1\.1\.1 from 192\.0\.2\.7 via', absent=['unreachable'])
        self.check('healthy', '38', r'router_clock_minus_server_seconds=-?[01]\n')
        self.check('healthy', '40', r'tcp=connected to 1\.1\.1\.1 port 853', r'tcp=connected to example\.com port 443',
                   r'tcp=no connection to 9\.9\.9\.9 port 8853', absent=['synthetic', 'hidden', 'someone'])

    def test_every_check_runs_on_openwrt(self):
        run = ' '.join(c for case in CASES if case.startswith('healthy') for c in CASES[case])
        self.assertEqual({n for n in range(1, 41)} - {int(n) for n in re.findall(r'\b\d+\b', run)}, set())
        # vnstat is not installed; the box has no procd, which 1 and 39 ask about.
        for case in ('healthy-more', 'healthy-slow', 'healthy-rest'):
            for command in CASES[case]:
                self.check(case, command, '===', code=3 if command in ('1', '28') else None if command == '39' else 0)

    def test_busybox_ip_command_is_enough(self):
        self.check('small-ip', '2', 'from /proc/net/dev', r'eth1: +\d', 'bridge name', absent=['Usage:', 'incomplete'])
        self.check('small-ip', '5', 'from /proc/net/dev', absent=['Usage:'], code=None)
        self.check('small-ip', '34', absent=['DIFFERENT', 'unknown'])
        # With the full command still installed, it is used although ip now means BusyBox.
        self.check('healthy-more', '2', 'RX:', absent=['Usage:', '/proc/net/dev'])

    def test_narrow_path_is_reported(self):
        self.check('healthy-more', '11 --target 198.51.100.130', 'mtu 1400')

    def test_wan_without_address(self):
        self.check('no-address', 'down', "WAN 'wan' is not up", 'Settings for eth1', 'no route to', 'no connection', code=None)
        self.check('no-address', 'save', 'Not saved', code=3)
        self.check('no-address', '34', 'nothing saved to compare with')

    def test_unplugged(self):
        self.check('unplugged', '34', r'wan_up +false +true +DIFFERENT', r'wan_link +down +up .*DIFFERENT', r'ping_internet_ms +no reply +[\d.]+ +DIFFERENT')
        self.check('unplugged', '22', 'link connectivity loss|link is down|carrier')

    def test_dead_dns(self):
        self.check('dead-dns', '13', r'\[no answer: stopped after 10s\]')
        self.check('dead-dns', '34', r'dns_answer +no reply +NOERROR +DIFFERENT', r'wan_up +true +true *\n')
        self.check('dead-dns', '40', r'tcp=connected to 1\.1\.1\.1 port 853', 'example.com could not be resolved|no connection to example.com')

    def test_provider_forwards_nothing(self):
        self.check('no-forwarding', '7 8', '100% packet loss', 'tcp=no connection')
        self.check('no-forwarding', '34', r'ping_gateway_ms +[\d.]+ +[\d.]+ *\n', r'ping_internet_ms +no reply')

    def test_blocked_port(self):
        self.check('blocked-443', '7 8 9', '0% packet loss', 'tcp=no connection')
        self.check('blocked-443', '34', r'https_seconds +failed \(curl exit \d+\) .*DIFFERENT')

    def test_lan_ports_are_found_with_vlans_or_without_a_bridge(self):
        for case in ('vlan-lan', 'single-lan'):
            self.check(case, '34', r'lan_port_lan1 +up', absent=['DIFFERENT'])
            self.check(case, '35', r'lan_port=lan1 up', '0% packet loss')
            self.check(case, '21 --interval 1', r'device=lan1 elapsed_seconds')
        self.check('vlan-lan', '36', r'192\.0\.2\.2 +\(access point\) +\w+ +lan1', code=None)

    def test_access_point_gone(self):
        self.check('no-access-point', 'wifi', '100% packet loss', 'lan_port=lan1 down', code=None)
        self.check('no-access-point', '34', r'access_point +no reply +answers +DIFFERENT', r'ping_internet_ms +[\d.]+ +[\d.]+ *\n')

@unittest.skipUnless(READY.exists(), 'run "sh tests/openwrt/box.sh prepare" first')
class ProgramTests(unittest.TestCase):
    """Each test has its own copy; run this class beside NetworkTests to save time."""
    def test_real_upgrade_keeps_the_program_settings_and_saved_facts(self):
        subprocess.run(['sh', str(BOX), 'run', f'{RUN.name}/before', 'sh', '-c',
                        'mkdir -p /tmp/run /tmp/lock; sh /src/install.sh && nethelp set days 7 && mkdir -p /etc/nethelp && '
                        'echo x > /etc/nethelp/good-day && : > /etc/sysupgrade.conf && sysupgrade -b /mnt/b.tgz'],
                       check=True, capture_output=True, timeout=30)
        r = subprocess.run(['sh', str(BOX), 'run', f'{RUN.name}/upgraded', 'sh', '-c',
                            f'tar -xzf /src/.backup-scratch/openwrt/{RUN.name}/before/mnt/b.tgz -C / && nethelp help 7 && cat /etc/nethelp.conf /etc/nethelp/good-day'],
                           text=True, capture_output=True, timeout=30)
        self.assertIn('What it checks', r.stdout, r.stderr)
        self.assertTrue(r.stdout.endswith('days=7\nx\n'), r.stdout)

    def test_log_lines_with_false_dates_are_marked(self):
        script = """mkdir -p /tmp/bin /tmp/run /tmp/lock; now=$(date '+%a %b %e %H:%M:%S %Y'); sh /src/install.sh >/dev/null
            log() { printf '#!/bin/sh\\necho "%s daemon.notice netifd: Interface wan is now up"\\n' "$1" > /tmp/bin/logread; chmod +x /tmp/bin/logread; }
            export PATH=/tmp/bin:$PATH
            log 'Sun Nov  3 22:13:21 2024'; nethelp 22; echo =====; log "$now"; nethelp 22"""
        r = subprocess.run(['sh', str(BOX), 'run', f'{RUN.name}/dates', 'sh', '-c', script], text=True, capture_output=True, timeout=60)
        false, true = r.stdout.split('=====')
        self.assertIn('Nov  3 22:13:21 2024', false)
        self.assertRegex(false, r'the router started at \w{3} \w{3} \d\d \d\d:\d\d \d{4}')
        self.assertIn('is now up', true)
        self.assertNotIn('the router started', true)

    def test_fast_commands_never_lose_their_answer(self):
        # Once, about one answer in nine was dropped as "timed out" on a busy machine.
        script = """echo '{"a":"yes"}' > /tmp/a.json; . ${RUNNER:-/src/lib/run.sh}
            work() { NH_TMP=/tmp/$1; mkdir $NH_TMP; NH_TIMEOUT=2 NH_PLAN=0 NH_QUIET=0 NH_DEADLINE= n=0 good=0
                trap nh_cancel INT TERM HUP
                while [ $n -lt 250 ]; do n=$((n+1)); nh_quiet jsonfilter -i /tmp/a.json -e @.a; [ "$NH_DATA" != yes ] || good=$((good+1)); done
                echo "good=$good"; }
            for w in 1 2 3 4 5 6 7 8; do work $w & done; wait; echo "timers=$(pgrep sleep | wc -l)" """
        r = subprocess.run(['sh', str(BOX), 'run', f'{RUN.name}/fast', 'sh', '-c', script], text=True, capture_output=True, timeout=60)
        self.assertEqual(r.stdout.split(), ['good=250'] * 8 + ['timers=0'], r.stderr)

    def test_copy_and_ctrl_c_in_a_login_shell(self):
        pid, fd = pty.fork()
        if pid == 0:
            # A test started in the background by a script inherits a disabled Ctrl+C.
            signal.signal(signal.SIGINT, signal.SIG_DFL)
            os.execvp('sh', ['sh', str(BOX), 'run', f'{RUN.name}/terminal', 'sh', '-c',
                             'sh /src/install.sh >/dev/null; export PS1="ROUTER# "; exec sh -i'])
        seen, done = b'', 0  # everything read, and how much of it is dealt with
        def until(text, limit=15):
            nonlocal seen, done
            end = time.monotonic() + limit
            while text not in seen[done:]:
                self.assertLess(time.monotonic(), end, f'no {text} in: ' + seen[-3000:].decode(errors='replace'))
                if select.select([fd], [], [], 0.2)[0]:
                    seen += os.read(fd, 65536)
            start, done = done, seen.index(text, done) + len(text)
            return seen[start:done]
        try:
            until(b'ROUTER# ')
            for command, inside in [(b'nethelp copy 12\n', b'=== 12 dns-listeners'), (b'nethelp copy help\n', b'For an AI agent')]:
                os.write(fd, command)
                sent = base64.b64decode(re.search(rb'\x1b\]52;c;([A-Za-z0-9+/=]+)\x07', until(b'ROUTER# '))[1])
                self.assertIn(inside, sent)
            os.write(fd, b'nethelp\n'); until(b'or q): ')
            os.write(fd, b'21\n'); time.sleep(0.5); os.write(fd, b'32\n'); until(b'or q): '); time.sleep(2)
            os.write(fd, b'\x03'); until(b'cancelled'); until(b'or q): ')
            os.write(fd, b'q\n'); until(b'ROUTER# ')
            os.write(fd, b'echo "left $(pgrep sleep | wc -l)"\n'); until(b'left 0')
            os.write(fd, b'exit\n')
        finally:
            os.close(fd)
            os.waitpid(pid, 0)

if __name__ == '__main__':
    unittest.main()
