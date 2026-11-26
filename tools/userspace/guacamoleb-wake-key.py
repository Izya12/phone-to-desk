#!/usr/bin/env python3
"""GM1901 power-key wake helper.

The PMIC power key (pm8941_pwrkey) is grabbed so Phosh does not see it: in this
session (tinydm autologin, no logind session) a power press locks the screen and
phoc then blanks the DSI panel, and nothing can wake it again (touch/power do
not unblank). Instead, this helper turns the power key into a wake-only button:
if the panel is off it asks phosh to unblank it (org.gnome.ScreenSaver.SetActive
false); if the panel is on it does nothing. A long power hold still resets the
phone at the PMIC level (hardware, independent of evdev).
"""
import fcntl
import os
import struct
import subprocess
import time

DEV = "/dev/input/event0"
KEY_POWER = 116
EV_KEY = 1
EVIOCGRAB = 0x40044590
DPMS = "/sys/class/drm/card0-DSI-1/dpms"


def panel_on() -> bool:
    try:
        with open(DPMS) as fh:
            return fh.read().strip() == "On"
    except OSError:
        return True


def wake() -> None:
    subprocess.call(
        ["su", "-s", "/bin/sh", "pmos", "-c", "sh /home/pmos/phosh-wake.sh"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def main() -> None:
    # Wait for the device and for the session to come up.
    for _ in range(120):
        if os.path.exists(DEV):
            break
        time.sleep(1)
    fd = os.open(DEV, os.O_RDONLY)
    fcntl.ioctl(fd, EVIOCGRAB, 1)
    print("guacamoleb-wake-key: grabbed %s" % DEV, flush=True)
    while True:
        data = os.read(fd, 24 * 64)
        for off in range(0, len(data) - 23, 24):
            _s, _us, etype, code, value = struct.unpack("llHHi", data[off:off + 24])
            if etype == EV_KEY and code == KEY_POWER and value == 1:
                if not panel_on():
                    wake()
        time.sleep(0.05)


if __name__ == "__main__":
    main()