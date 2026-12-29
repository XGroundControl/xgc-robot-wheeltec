#!/usr/bin/env python3
"""Exercise just the declared access mode on a disposable pseudo-terminal."""
import errno
import grp
import os
from pathlib import Path
import pty
import re

root = Path(__file__).resolve().parents[1] / 'onboard/ros1'
paths = [
    ('sensors/src/lidar/lslidar_driver/udev/99-xgc2-wheeltec-lidar.rules', 'autostart/src/wheeltec_onboard_autostart/systemd/xgc2-wheeltec-lidar.service'),
    ('chassis/src/turn_on_wheeltec_robot/udev/99-xgc2-wheeltec-controller.rules', 'autostart/src/wheeltec_onboard_autostart/systemd/xgc2-wheeltec-chassis.service'),
    ('chassis/src/turn_on_wheeltec_robot/udev/99-xgc2-wheeltec-controller-wch.rules', 'autostart/src/wheeltec_onboard_autostart/systemd/xgc2-wheeltec-chassis.service'),
]
gid = grp.getgrnam('dialout').gr_gid
assert os.geteuid() == 0 and gid > 0
assert Path('/.dockerenv').exists() and os.listdir('/sys/class/net') == ['lo']


def check_access(path, permit):
    child = os.fork()
    if child == 0:
        os.close(master)
        os.close(slave)
        os.setgroups([gid] if permit else [])
        os.setgid(65534)
        os.setuid(65534)
        assert os.geteuid() != 0
        try:
            descriptor = os.open(path, os.O_RDWR | os.O_NOCTTY)
        except OSError as exc:
            os._exit(0 if not permit and exc.errno == errno.EACCES else 1)
        os.write(descriptor, b'X')
        os.close(descriptor)
        os._exit(0 if permit else 1)
    assert os.waitpid(child, 0)[1] == 0, (path, permit)


for rules, service in paths:
    rule = (root / rules).read_text()
    mode, = re.findall(r'MODE="([0-7]{4})"', rule)
    group, = re.findall(r'GROUP="([a-z]+)"', rule)
    assert mode == '0660' and group == 'dialout'
    assert 'SupplementaryGroups=dialout' in (root / service).read_text().splitlines()
    master, slave = pty.openpty()
    try:
        path = os.ttyname(slave)
        os.chown(path, 0, gid)
        os.chmod(path, int(mode, 8))
        check_access(path, False)
        check_access(path, True)
        assert os.read(master, 1) == b'X'
        print('PASS dialout access and unprivileged denial', rules)
    finally:
        os.close(master)
        os.close(slave)
