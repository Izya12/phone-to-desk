#!/bin/sh
# Lock the Phosh session (run as pmos). Companion of phosh-wake.sh.
set -eu
XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/10000}
export XDG_RUNTIME_DIR
PH=$(pgrep -x phosh | head -1)
[ -n "$PH" ] || { echo "phosh is not running"; exit 1; }
BUS=$(tr "\0" "\n" < "/proc/$PH/environ" | grep -m1 DBUS_SESSION_BUS_ADDRESS || true)
if [ -n "$BUS" ]; then
    export "${BUS?}"
fi
gdbus call --session --dest org.gnome.ScreenSaver --object-path /org/gnome/ScreenSaver --method org.gnome.ScreenSaver.SetActive true >/dev/null 2>&1 || true
echo "locked"