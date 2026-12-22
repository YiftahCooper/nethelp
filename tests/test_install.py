"""Exercise the real installer only inside disposable prefixes."""
from pathlib import Path
import shutil
import tempfile
import unittest
from test_nethelp import ROOT, SHELL
from test_execution import shell


class InstallTests(unittest.TestCase):
    def setUp(self):
        scratch = ROOT / '.backup-scratch'
        scratch.mkdir(exist_ok=True)
        self.tmp = tempfile.TemporaryDirectory(dir=scratch)
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.source = self.root / 'source'
        shutil.copytree(ROOT, self.source, ignore=shutil.ignore_patterns('__pycache__', '.git', '.backup-scratch'))
        # Most cases model a Git checkout; archive manifest validation is separate.
        (self.source / 'SHA256SUMS').unlink(missing_ok=True)
        self.prefix = self.root / 'router/usr'
        self.keep = self.root / 'router/lib/upgrade/keep.d'
        self.keep.mkdir(parents=True)
        (self.prefix / 'bin').mkdir(parents=True)
        self.entry = self.prefix / 'bin/nethelp'
        self.old = '#!/bin/sh\nprintf "old-nethelp\\n"\n'
        self.entry.write_text(self.old, newline='\n')
        (self.prefix / 'lib/nethelp').mkdir(parents=True)
        (self.prefix / 'lib/nethelp/old.sh').write_text('old module\n')
        self.config = self.root / 'nethelp.conf'
        self.config.write_text('wan=private-wan\n')

    def install(self, *args):
        prefix = self.prefix.as_posix()
        if len(prefix) > 2 and prefix[1] == ':' and 'busybox' not in Path(SHELL).name:
            prefix = '/' + prefix[0].lower() + prefix[2:]
        return shell('src=$1 prefix=$2; shift 2; sh "$src/install.sh" "$@" --prefix "$prefix"',
                     self.source.as_posix(), prefix, *args)

    def test_replacement_and_undo_preserve_old_modules_and_private_config(self):
        r = self.install()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        active = shell('sh "$1" help 7', self.entry.as_posix())
        self.assertIn('What it checks:', active.stdout)
        self.assertEqual(self.config.read_text(), 'wan=private-wan\n')
        r = self.install('--undo')
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.entry.read_text(), self.old)
        self.assertEqual((self.prefix / 'lib/nethelp/old.sh').read_text(), 'old module\n')
        self.assertNotEqual(self.install('--undo').returncode, 0)

    def test_survives_an_openwrt_upgrade_twice(self):
        self.assertEqual(self.install().returncode, 0)
        router = self.root / 'router'
        for _ in range(2):
            # Same rule as list_static_conffiles in OpenWrt's sysupgrade: only
            # paths named in keep.d (or sysupgrade.conf) reach the new system.
            kept = set()
            for f in self.keep.iterdir():
                for line in f.read_text().splitlines():
                    path = router / line.strip('/')
                    kept |= {path} if path.is_file() else {p for p in path.rglob('*') if p.is_file()}
            for p in router.rglob('*'):
                if p.is_file() and p not in kept:
                    p.unlink()
            r = shell('sh "$1" --commands 7', self.entry.as_posix())
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn('$ ping', r.stdout)

    def test_missing_module_leaves_old_entry_unchanged(self):
        (self.source / 'diagnostics/07-public-ping.sh').unlink()
        r = self.install()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn('Missing or symlinked source file:', r.stderr)
        self.assertEqual(self.entry.read_text(), self.old)

    def test_archive_checksum_mismatch_leaves_old_entry_unchanged(self):
        (self.source / 'SHA256SUMS').write_text('0' * 64 + '  bin/nethelp\n', newline='\n')
        r = self.install()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn('checksum', r.stderr.lower())
        self.assertEqual(self.entry.read_text(), self.old)

    def test_broken_shared_runner_leaves_old_entry_unchanged(self):
        with (self.source / 'lib/common.sh').open('a', newline='\n') as f:
            f.write('\nnh_cmd() { NH_BROKEN=1; }\n')
        r = self.install()
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(self.entry.read_text(), self.old)
        self.assertEqual([p.name for p in (self.prefix / 'lib').iterdir()], ['nethelp'])

    def test_failed_active_help_automatically_restores_old_launcher(self):
        entry = self.source / 'bin/nethelp'
        text = entry.read_text()
        text = text.replace('nh_main "$@"', '''
exit 71
nh_main "$@"''')
        entry.write_text(text, newline='\n')
        r = self.install()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn('Previous command restored.', r.stderr)
        self.assertEqual(self.entry.read_text(), self.old)

    def test_fresh_install_undo_removes_everything_it_added(self):
        self.entry.unlink()
        shutil.rmtree(self.prefix / 'lib/nethelp')
        self.assertEqual(self.install().returncode, 0)
        r = self.install('--undo')
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertFalse(self.entry.exists())
        self.assertEqual(list((self.prefix / 'lib').iterdir()) + list(self.keep.iterdir()), [])
        self.assertTrue(self.config.exists())


if __name__ == '__main__':
    unittest.main()
