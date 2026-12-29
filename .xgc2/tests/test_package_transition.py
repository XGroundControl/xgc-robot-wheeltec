#!/usr/bin/env python3
"""Run the generated maintainer scripts against private command and filesystem fixtures."""
from pathlib import Path
import os
import re
import subprocess
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1] / 'scripts'
UNIT = 'xgc2-wheeltec-chassis.service'


class PackageTransition(unittest.TestCase):
    def test_purge_only_orphan(self):
        text = (SCRIPTS / 'package_debs.sh').read_text()
        postrm, = re.findall(r'DEBIAN/postrm" <<\'EOF\'\n(.*?)\nEOF', text, re.S)
        with tempfile.TemporaryDirectory() as path:
            root = Path(path)
            # Redirect filesystem operations while retaining literal link targets.
            body = re.sub(r'/(?:usr/local/lib|usr/lib|etc|run|lib)/systemd/system(?!/")',
                          lambda match: path + match[0], postrm)
            trace = root / 'calls'
            for cmd, script in (
                ('systemctl', 'echo "$@" >> "$TRACE"'),
                ('dpkg-query', 'exit "$RC"'),
            ):
                tool = root / cmd
                tool.write_text('#!/bin/sh\n' + script + '\n')
                tool.chmod(0o755)
            unit = root / 'usr/lib/systemd/system' / UNIT
            unit.parent.mkdir(parents=True)
            unit.touch()
            link = root / 'etc/systemd/system/multi-user.target.wants' / UNIT
            link.parent.mkdir(parents=True)
            link.symlink_to('/usr/lib/systemd/system/' + UNIT)

            def purge(status):
                trace.write_text('')
                env = dict(os.environ, PATH=path + ':/usr/bin:/bin', TRACE=str(trace), RC=str(status))
                subprocess.run(['/bin/sh', '-c', body, 'postrm', 'purge'], env=env, check=True)
                return trace.read_text()

            for status in (0, 1, 2):
                self.assertNotIn(UNIT, purge(status))
                self.assertTrue(link.is_symlink())
            unit.unlink()
            for status in (0, 2):
                self.assertNotIn(UNIT, purge(status))
                self.assertTrue(link.is_symlink())
            unit.symlink_to('/dev/null')
            self.assertNotIn(UNIT, purge(1))
            unit.unlink()
            self.assertIn('disable ' + UNIT, purge(1))
            self.assertFalse(link.is_symlink())

    def test_legacy_state_blocks_unpack(self):
        helper = (SCRIPTS / 'build_guarded_deb.sh').read_text()
        script, = re.findall(r"<<'GUARD'\n(.*?)\nGUARD", helper, re.S)
        with tempfile.TemporaryDirectory() as path:
            query = Path(path) / 'dpkg-query'
            query.write_text('#!/bin/sh\necho "$STATUS"\nexit "$RC"\n')
            query.chmod(0o755)
            for inventory, status, success in (
                ('ros-melodic-xgc2-wheeltec-onboard-autostart installed', 0, False),
                ('ros-melodic-xgc2-wheeltec-onboard-autostart config-files', 0, False),
                ('ros-melodic-xgc-wheeltec-onboard-autostart installed', 0, True),
                ('', 2, False),
            ):
                for action in ('install', 'upgrade'):
                    env = dict(os.environ, PATH=path + ':/usr/bin:/bin', STATUS=inventory, RC=str(status))
                    result = subprocess.run(['/bin/sh', '-c', script, 'preinst', action],
                                            env=env, stderr=subprocess.PIPE)
                    self.assertEqual(result.returncode == 0, success, (action, inventory))


if __name__ == '__main__':
    unittest.main()
