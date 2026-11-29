#!/usr/bin/env python3
"""GM1901 power-key helper.

Grabs the PMIC power key (/dev/input/event0) so Phosh does not use it with its
broken blank/wake path on this build, and gives it a predictable action:
  * panel off -> wake the panel (phosh-wake.sh);
  * unlocked  -> lock the screen (phosh-lock.sh);
  * locked    -> do nothing (PIN keypad is already shown).
A long power hold still resets the phone at the PMIC level (hardware).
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


def user_script(path: str) -> None:
    subprocess.call(
        ["su", "-s", "/bin/sh", "pmos", "-c", "sh %s" % path],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def screensaver_locked() -> bool:
    try:
        out = subprocess.run(
            ["su", "-s", "/bin/sh", "pmos", "-c",
             "sh -c 'eval $(tr \"\\\\0\" \"\\\\n\" < /proc/$(pgrep -x phosh)/environ | "
             "grep -m1 DBUS_SESSION_BUS_ADDRESS); "
             "gdbus call --session --dest org.gnome.ScreenSaver "
             "--object-path /org/gnome/ScreenSaver --method org.gnome.ScreenSaver.GetActive'"],
            capture_output=True, text=True, timeout=8,
        )
        return "true" in out.stdout
    except Exception:
        return False


def main() -> None:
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
                    user_script("/home/pmos/phosh-wake.sh")
                elif not screensaver_locked():
                    user_script("/home/pmos/phosh-lock.sh")
        time.sleep(0.05)


if __name__ == "__main__":
    main()