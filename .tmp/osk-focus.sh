#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/10000
PH=$(pgrep -x phosh)
BUS=$(tr "\0" "\n" < /proc/$PH/environ | grep -m1 DBUS_SESSION_BUS_ADDRESS)
[ -n "$BUS" ] && export "${BUS?}"
export WAYLAND_DISPLAY=wayland-0
visible() { timeout 3 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method org.freedesktop.DBus.Properties.Get sm.puri.OSK0 Visible 2>/dev/null; }
show() { timeout 5 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method sm.puri.OSK0.SetVisible true >/dev/null 2>&1; }
echo "== foot focused, then show OSK =="
pkill -f /usr/bin/foot 2>/dev/null; sleep 1
setsid /usr/bin/foot >/dev/null 2>&1 & sleep 3
echo "before: $(visible)"
show; sleep 1
for i in 1 2 3 4 5; do echo "t=$i $(visible)"; sleep 0.8; done
grim /tmp/osk-focus1.png 2>&1
echo "== text editor focused, then show OSK =="
pkill -f /usr/bin/foot 2>/dev/null; sleep 1
setsid gnome-text-editor >/dev/null 2>&1 & sleep 3
show; sleep 1
for i in 1 2 3 4 5; do echo "t=$i $(visible)"; sleep 0.8; done
grim /tmp/osk-focus2.png 2>&1
ls -l /tmp/osk-focus1.png /tmp/osk-focus2.png 2>/dev/null