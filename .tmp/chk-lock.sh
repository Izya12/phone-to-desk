#!/bin/sh
XDG_RUNTIME_DIR=/run/user/10000; export XDG_RUNTIME_DIR
PH=$(pgrep -x phosh | head -1)
BUS=$(tr "\0" "\n" < /proc/$PH/environ | grep -m1 DBUS_SESSION_BUS_ADDRESS)
[ -n "$BUS" ] && export "${BUS?}"
echo "active=$(gdbus call --session --dest org.gnome.ScreenSaver --object-path /org/gnome/ScreenSaver --method org.gnome.ScreenSaver.GetActive 2>&1)"
echo "dpms=$(cat /sys/class/drm/card0-DSI-1/dpms)"