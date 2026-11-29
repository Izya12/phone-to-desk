#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/10000
PH=$(pgrep -x phosh)
BUS=$(tr "\0" "\n" < /proc/$PH/environ | grep -m1 DBUS_SESSION_BUS_ADDRESS)
[ -n "$BUS" ] && export "${BUS?}"
export WAYLAND_DISPLAY=wayland-0
visible() { timeout 3 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method org.freedesktop.DBus.Properties.Get sm.puri.OSK0 Visible 2>/dev/null; }
echo "== current: $(gsettings get mobi.phosh.osk ignore-hw-keyboards)"
gsettings set mobi.phosh.osk ignore-hw-keyboards true
echo "== set to: $(gsettings get mobi.phosh.osk ignore-hw-keyboards)"
pkill -f gnome-text-editor 2>/dev/null; sleep 1
setsid gnome-text-editor >/tmp/te4.log 2>&1 &
for i in 1 2 3 4 5 6 7 8; do echo "t=$i $(visible)"; sleep 0.7; done
grim /tmp/osk-hwfix.png 2>&1
ls -l /tmp/osk-hwfix.png