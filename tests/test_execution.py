"""Execution tests use fake external DNS programs, never a real resolver."""
import os
from pathlib import Path
import subprocess
import tempfile
import time
import signal
import unittest
from test_nethelp import ROOT, SHELL, run

def shell(code, *args, input=None, env=None):
    prefix = [SHELL, 'ash'] if 'busybox' in Path(SHELL).name else [SHELL]
    return subprocess.run([*prefix, '-c', code, 'test', *args], text=True,
                          input=input, capture_output=True, timeout=15,
                          env={**os.environ, **(env or {})})

class ExecutionTests(unittest.TestCase):
    def test_stale_traffic_totals_remain_visible_with_stopped_daemon(self):
        with tempfile.TemporaryDirectory() as d:
            code = '''
for l in run options network main; do . "$1/lib/$l.sh"; done; NH_QUIET=0
. "$1/diagnostics/28-traffic-history.sh"
NH_PLAN=0 NH_TMP="$2" NH_BROKEN=0
nh_wan() { NH_DEV=test0; }
nh_optional() { printf 'daemon not running\\n'; }
nh_cmd() { :; }
nh_capture() {
 NH_CAPTURE_RC=0
 case "$1" in
  vnstat) NH_DATA='{"interfaces":[{"name":"test0","created":{"timestamp":500},"updated":{"timestamp":1000},"traffic":{"total":{"rx":10000,"tx":300}}}]}' ;;
  jsonfilter) NH_DATA=$(printf 'test0\\n500\\n1000\\n10000\\n300\\n');;
  date) NH_DATA=2000;;
  awk) NH_DATA='SaveInterval 5';;
  *) exit 99;;
 esac
}
nh_run
'''
            r = shell(code, ROOT.as_posix(), Path(d).as_posix())
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('status=STALE', r.stdout)
            self.assertIn('rx_bytes=10000', r.stdout)
            self.assertIn('tx_bytes=300', r.stdout)

    def test_counter_delta_is_calculated_and_counter_reset_not_negative(self):
        with tempfile.TemporaryDirectory() as d:
            directory = Path(d)
            (directory / 'sample-a').write_text('time 100\nboot test\nifindex 8\nrx_bytes 1000\ntx_errors 7\n', newline='\n')
            (directory / 'sample-b').write_text('time 105\nboot test\nifindex 8\nrx_bytes 1600\ntx_errors 2\n', newline='\n')
            code = '''
for l in run options network main; do . "$1/lib/$l.sh"; done; NH_QUIET=0
. "$1/diagnostics/21-counter-delta.sh"
NH_PLAN=0 NH_TMP="$2" NH_INTERVAL=5
nh_wan() { NH_DEV=test0; }
nh_sample_counters() {
 case "$2" in */before) cp "$NH_TMP/sample-a" "$2";; */after) cp "$NH_TMP/sample-b" "$2";; esac
}
nh_cmd() { :; }
nh_quiet() { NH_DATA=$("$@"); }
nh_run
'''
            r = shell(code, ROOT.as_posix(), directory.as_posix())
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('elapsed_seconds=5', r.stdout)
            self.assertIn('rx_bytes_delta=600', r.stdout)
            self.assertIn('tx_errors_delta=unavailable (counter reset)', r.stdout)

    @unittest.skipIf(os.name == 'nt', 'needs Unix signals and terminals')
    def test_cancellation_stops_the_active_command(self):
        with tempfile.TemporaryDirectory() as d:
            marker = Path(d) / 'completed'
            env = {**os.environ, **self.tools(d, drill=f'touch {d}/started; sleep 2; touch {marker}')}
            proc = subprocess.Popen([SHELL, str(ROOT / 'bin/nethelp'), '13'],
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
            self.wait_for(Path(d) / 'started')
            proc.send_signal(signal.SIGTERM)
            proc.communicate(timeout=5)
            time.sleep(2.5)
            self.assertFalse(marker.exists(), 'Cancelled probe was left running')

    @unittest.skipIf(os.name == 'nt', 'needs Unix signals and terminals')
    def test_ctrl_c_in_the_menu_stops_the_check_and_returns_to_the_prompt(self):
        import pty
        with tempfile.TemporaryDirectory() as d:
            marker = Path(d) / 'completed'
            env = {**os.environ, **self.tools(d, drill=f'touch {d}/started; sleep 2; touch {marker}')}
            pid, fd = pty.fork()
            if pid == 0:
                # A test run started in the background inherits a disabled Ctrl+C.
                signal.signal(signal.SIGINT, signal.SIG_DFL)
                os.execve(SHELL, [SHELL, str(ROOT / 'bin/nethelp')], env)
            os.write(fd, b'13\n')
            self.wait_for(Path(d) / 'started')
            os.write(fd, b'\x03')
            time.sleep(2.5)
            os.write(fd, b'help 7\nq\n')
            output = b''
            try:
                while chunk := os.read(fd, 4096):
                    output += chunk
            except OSError:
                pass
            os.waitpid(pid, 0)
            os.close(fd)
            self.assertFalse(marker.exists(), 'Cancelled probe was left running')
            self.assertIn(b'What it checks:', output)

    def wait_for(self, path):
        for _ in range(100):
            if path.exists():
                return
            time.sleep(0.05)
        self.fail(f'{path.name} never appeared')

    def test_filter_keeps_addresses_but_removes_actual_secret_fields(self):
        sample = ('address=192.0.2.7 mac=02:00:00:00:00:07\n'
                  'password=not-a-real-password\n'
                  'Authorization: Bearer synthetic-test-token\n'
                  'token=synthetic-bare-token\n'
                  "wireless.radio.key='synthetic-wifi-key'\n"
                  'https://user:synthetic@example.invalid/path\n'
                  '-----BEGIN PRIVATE KEY-----\nsynthetic-body\n-----END PRIVATE KEY-----\n'
                  'ordinary diagnostic output\n')
        r = shell('for l in run options network main; do . "$1/lib/$l.sh"; done; NH_QUIET=0; nh_filter', ROOT.as_posix(), input=sample)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn('192.0.2.7', r.stdout)
        self.assertIn('02:00:00:00:00:07', r.stdout)
        self.assertIn('ordinary diagnostic output', r.stdout)
        for secret in ['not-a-real-password', 'synthetic-test-token', 'synthetic-bare-token', 'synthetic-wifi-key', 'user:synthetic', 'synthetic-body']:
            self.assertNotIn(secret, r.stdout)

    def test_command_timeout_retains_output_and_marks_incomplete(self):
        with tempfile.TemporaryDirectory() as d:
            code = '''
for l in run options network main; do . "$1/lib/$l.sh"; done; NH_QUIET=0
NH_PLAN=0 NH_TIMEOUT=1 NH_TMP="$2" NH_BROKEN=0 NH_DEADLINE= NH_CHILD= NH_GUARD=
nh_cmd sh -c 'echo before-timeout; sleep 5'
printf 'broken=%s\\n' "$NH_BROKEN"
'''
            r = shell(code, ROOT.as_posix(), Path(d).as_posix())
            self.assertIn('before-timeout', r.stdout)
            self.assertIn('stopped after 1s', r.stdout)
            self.assertIn('broken=1', r.stdout)

    def test_all_retained_matching_logs_survive_beyond_old_caps(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / 'events'
            p.write_text(''.join(f'DNS error event-{i}\n' for i in range(1200)), newline='\n')
            code = '''
for l in run options network main; do . "$1/lib/$l.sh"; done; NH_QUIET=0
NH_PLAN=0 NH_TIMEOUT=10 NH_TMP="$2" NH_BROKEN=0 NH_DEADLINE= NH_CHILD= NH_GUARD=
nh_cmd cat "$3"
'''
            r = shell(code, ROOT.as_posix(), Path(d).as_posix(), p.as_posix())
            self.assertIn('event-0\n', r.stdout)
            self.assertIn('event-1199\n', r.stdout)
            self.assertEqual(sum(x.startswith('DNS error') for x in r.stdout.splitlines()), 1200)

    def test_parallel_dns_output_grouped_and_transport_arguments_correct(self):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / 'drill'
            p.write_text('#!/bin/sh\nprintf "fixture-drill args: %s\\n" "$*"\nprintf "fixture-answer\\n"\n', newline='\n')
            p.chmod(0o755)
            # Only items whose external program is this named fixture are executed.
            env = {'PATH': str(Path(d)) + os.pathsep + os.environ.get('PATH', '')}
            r = run('--parallel', '13', '31', env=env)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            first = r.stdout.index('=== 13 local-dns ===')
            second = r.stdout.index('=== 31 dns-transport ===')
            self.assertLess(first, second)
            self.assertEqual(r.stdout.count('fixture-answer'), 3)
            self.assertIn('fixture-drill args: -4 -p 53 @127.0.0.1 example.com A', r.stdout)
            self.assertIn('fixture-drill args: -t -4 -p 53 @127.0.0.1 example.com A', r.stdout)
            # Viewing the commands entry must not leave the menu in preview mode.
            interactive = run('--interactive', input='27\n13\nq\n', env=env)
            self.assertEqual(interactive.returncode, 0, interactive.stderr)
            self.assertEqual(interactive.stdout.count('fixture-answer'), 1)

    def tools(self, directory, **scripts):
        for name, body in scripts.items():
            p = Path(directory) / name
            p.write_text('#!/bin/sh\n' + body + '\n', newline='\n')
            p.chmod(0o755)
        return {'PATH': directory + os.pathsep + os.environ.get('PATH', '')}

    def test_link_checks_still_run_when_wan_has_no_address(self):
        # netifd omits l3_device unless the WAN is up.
        with tempfile.TemporaryDirectory() as d:
            env = self.tools(d,
                ubus='echo \'{"up": false, "pending": true, "proto": "dhcp", "device": "wan-nic"}\'',
                jsonfilter='case "$*" in *@.device) echo wan-nic;; *) exit 1;; esac',
                ethtool='echo "Link detected: no ($*)"')
            r = run('4', env=env)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertIn('Link detected: no (wan-nic)', r.stdout)
            self.assertIn("WAN 'wan' is not up", r.stdout)
            self.assertNotIn('set --wan', r.stdout)

    def test_tcp_check_reports_a_connection_even_when_tls_fails(self):
        with tempfile.TemporaryDirectory() as d:
            for seconds, code, expected in [('0.012', 35, 'tcp=connected to 192.0.2.7 port 443'),
                                            ('0.000000', 28, 'tcp=no connection to 192.0.2.7 port 443')]:
                env = self.tools(d, curl=f'echo connect_seconds={seconds}; exit {code}')
                r = run('8', '--target', '192.0.2.7', env=env)
                self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
                self.assertIn(expected, r.stdout)

    def test_second_resolver_is_found_in_router_settings(self):
        with tempfile.TemporaryDirectory() as d:
            env = self.tools(d, uci='echo 5353', drill='echo "asked $*"')
            r = run('14', env=env)
            self.assertIn('asked -4 -p 5353 @127.0.0.1', r.stdout)

    def test_background_lookups_stay_out_of_the_way_unless_they_fail(self):
        with tempfile.TemporaryDirectory() as d:
            env = self.tools(d, ubus='echo RAW-STATUS', jsonfilter='echo wan-nic', ethtool='echo ok')
            self.assertNotIn('RAW-STATUS', run('4', env=env).stdout)
            env = self.tools(d, ubus='echo ubus-problem; exit 4')
            r = run('4', env=env)
            self.assertIn('ubus-problem', r.stdout)
            self.assertEqual(r.returncode, 3)

    def test_unanswered_probe_is_a_finding_and_needs_no_timeout_command(self):
        with tempfile.TemporaryDirectory() as d:
            env = self.tools(d, drill='exec sleep 30', timeout='echo unsupported; exit 9')
            started = time.monotonic()
            r = run('13', '--timeout', '1', env=env)
            self.assertLess(time.monotonic() - started, 6)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertIn('[no answer: stopped after 1s]', r.stdout)

    def test_long_ping_is_not_cut_off_before_its_summary(self):
        with tempfile.TemporaryDirectory() as d:
            env = self.tools(d, ping='sleep 2; echo summary')
            r = run('7', '--timeout', '1', '--count', '3', env=env)
            self.assertIn('summary', r.stdout)

    def test_good_day_comparison(self):
        with tempfile.TemporaryDirectory() as d:
            # Every probe is a stand-in, so this never reaches a network.
            quiet = {name: 'exit 1' for name in ['ubus', 'jsonfilter', 'uci', 'drill', 'nslookup', 'pidof', 'ip']}
            good = {**self.tools(d, **quiet, ping='echo "round-trip min/avg/max = 1.0/2.5/3.0 ms"', curl='echo 0.2'),
                    'NETHELP_STATE': d + '/state', 'NETHELP_CONFIG': d + '/conf'}
            r = run('save', env=good)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertNotIn('DIFFERENT', run('34', env=good).stdout)
            saved = (Path(d) / 'state/good-day').read_text()
            bad = {**good, **self.tools(d, ping='exit 1', curl='exit 28')}
            r = run('34', env=bad)
            self.assertRegex(r.stdout, r'ping_internet_ms +no reply +2.5 +DIFFERENT')
            self.assertRegex(r.stdout, r'https_seconds +failed \(curl exit 28\) +0.2 +DIFFERENT')
            r = run('save', env=bad)
            self.assertEqual(r.returncode, 3)
            self.assertEqual((Path(d) / 'state/good-day').read_text(), saved, 'a bad day replaced the good one')

    def test_set_remembers_one_value_and_refuses_bad_ones(self):
        with tempfile.TemporaryDirectory() as d:
            conf = Path(d) / 'conf'
            conf.write_text('# mine\ncount=2\n')
            env = {'NETHELP_CONFIG': str(conf)}
            self.assertEqual(run('set', 'count', '4', env=env).returncode, 0)
            self.assertEqual(conf.read_text(), '# mine\ncount=4\n')
            for bad in [('count', '99'), ('nonsense', '1'), ('target', '$(id)'), ('count',)]:
                self.assertEqual(run('set', *bad, env=env).returncode, 2, bad)
            self.assertEqual(conf.read_text(), '# mine\ncount=4\n')

    def test_a_word_is_not_an_address_and_a_bad_saved_line_blocks_nothing(self):
        with tempfile.TemporaryDirectory() as d:
            conf = Path(d) / 'nethelp.conf'
            env = dict(os.environ, NETHELP_CONFIG=str(conf))
            for value in ('ADDRESS', 'decade', 'router.example', '12'):
                r = run('set', 'access-point', value, env=env)
                self.assertEqual(r.returncode, 2, value)
                self.assertIn('must be an IP address', r.stderr)
                self.assertFalse(conf.exists())
            conf.write_text('access-point=ADDRESS\ncount=2\n')
            r = run('--commands', '7', env=env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('-c 2', r.stdout)
            self.assertIn('Skipped that line', r.stderr)
            for value in ('192.0.2.2', '2001:db8::2'):
                r = run('set', 'access-point', value, env=env)
                self.assertEqual((r.returncode, r.stderr), (0, ''))
                self.assertEqual(conf.read_text(), f'count=2\naccess-point={value}\n')

    def test_update_installs_the_download_and_keeps_the_old_version_on_failure(self):
        with tempfile.TemporaryDirectory() as d:
            source = Path(d) / 'nethelp-main'
            source.mkdir()
            (source / 'install.sh').write_text('echo installer-ran\n')
            subprocess.run(['tar', '-czf', f'{d}/n.tgz', '-C', d, 'nethelp-main'], check=True)
            env = self.tools(d, curl=f'while [ "$1" != -o ]; do shift; done; cp {d}/n.tgz "$2"')
            r = run('update', env=env)
            self.assertEqual((r.returncode, r.stdout), (0, 'installer-ran\n'), r.stderr)
            r = run('update', env=self.tools(d, curl='exit 6'))
            self.assertNotEqual(r.returncode, 0)
            self.assertIn('installed version is unchanged', r.stderr)

    def test_a_stopped_lookup_is_reported_not_taken_for_nothing_found(self):
        with tempfile.TemporaryDirectory() as d:
            env = self.tools(d, jsonfilter='sleep 5')
            script = f'''. {ROOT}/lib/run.sh; NH_TMP={d} NH_TIMEOUT=1 NH_PLAN=0 NH_QUIET=0 NH_BROKEN=0 NH_DEADLINE=
                nh_quiet jsonfilter -e @.x; echo "broken=$NH_BROKEN"'''
            r = subprocess.run(['sh', '-c', script], env=env, text=True, capture_output=True, timeout=10)
            self.assertIn('[stopped after 1s', r.stdout)
            self.assertIn('broken=1', r.stdout)

if __name__ == '__main__':
    unittest.main()
