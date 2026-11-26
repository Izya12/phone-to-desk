#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/10000
PH=$(pgrep -x phosh)
BUS=$(tr "\0" "\n" < /proc/$PH/environ | grep -m1 DBUS_SESSION_BUS_ADDRESS)
[ -n "$BUS" ] && export "${BUS?}"
export WAYLAND_DISPLAY=wayland-0
echo "== phoc text-input log lines =="
grep -iE "text.input|input.method|osk" /home/pmos/.phosh-session.log 2>/dev/null | tail -10
echo "== hide then open editor, poll Visible =="
timeout 5 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method sm.puri.OSK0.SetVisible false >/dev/null 2>&1
pkill -f gnome-text-editor 2>/dev/null; sleep 1
setsid gnome-text-editor >/tmp/te2.log 2>&1 &
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
    V=$(timeout 3 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method org.freedesktop.DBus.Properties.Get sm.puri.OSK0 Visible 2>/dev/null)
    echo "t=$i $V"
    sleep 0.7
done
grim /tmp/osk-poll.png 2>&1
ls -l /tmp/osk-poll.png