#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/10000
PH=$(pgrep -x phosh)
BUS=$(tr "\0" "\n" < /proc/$PH/environ | grep -m1 DBUS_SESSION_BUS_ADDRESS)
[ -n "$BUS" ] && export "${BUS?}"
export WAYLAND_DISPLAY=wayland-0
visible() { timeout 3 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method org.freedesktop.DBus.Properties.Get sm.puri.OSK0 Visible 2>/dev/null; }
pkill -f /usr/bin/foot 2>/dev/null; pkill -f /usr/bin/kgx 2>/dev/null; sleep 1
echo "1) show OSK manually: $(timeout 5 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method sm.puri.OSK0.SetVisible true 2>&1)"
sleep 1; echo "   visible=$(visible)"
echo "2) launch foot"; setsid /usr/bin/foot >/dev/null 2>&1 & sleep 3
echo "   visible after foot=$(visible)"
grim /tmp/osk-persist1.png 2>&1
echo "3) tap? (inject key to focus)"; sleep 2
echo "   visible=$(visible)"
grim /tmp/osk-persist2.png 2>&1
ls -l /tmp/osk-persist1.png /tmp/osk-persist2.png 2>/dev/null