#!/bin/sh
# Wake / unblank the Phosh session on the phone (run as pmos, no root needed).
#   sh /home/pmos/phosh-wake.sh
# Talks to phosh's org.gnome.ScreenSaver; also prints the DRM state.
set -eu
XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/10000}
export XDG_RUNTIME_DIR
PH=$(pgrep -x phosh | head -1)
[ -n "$PH" ] || { echo "phosh is not running"; exit 1; }
BUS=$(tr "\0" "\n" < "/proc/$PH/environ" | grep -m1 DBUS_SESSION_BUS_ADDRESS || true)
[ -n "$BUS" ] && export "${BUS?}" 
gdbus call --session --dest org.gnome.ScreenSaver --object-path /org/gnome/ScreenSaver --method org.gnome.ScreenSaver.SetActive false >/dev/null 2>&1 || true
sleep 1
echo "dpms=$(cat /sys/class/drm/card0-DSI-1/dpms 2>/dev/null) enabled=$(cat /sys/class/drm/card0-DSI-1/enabled 2>/dev/null)"