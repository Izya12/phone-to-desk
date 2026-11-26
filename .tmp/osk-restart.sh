#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/10000
PH=$(pgrep -x phosh)
BUS=$(tr "\0" "\n" < /proc/$PH/environ | grep -m1 DBUS_SESSION_BUS_ADDRESS)
[ -n "$BUS" ] && export "${BUS?}"
export WAYLAND_DISPLAY=wayland-0
echo "== stevia before: $(pgrep -x phosh-osk-stevi)"
pkill -x phosh-osk-stevia
sleep 6
echo "== stevia after: $(pgrep -x phosh-osk-stevi)"
timeout 5 gdbus call --session --dest org.freedesktop.DBus --object-path /org/freedesktop/DBus --method org.freedesktop.DBus.GetNameOwner sm.puri.OSK0 2>&1
echo "== open editor and poll =="
pkill -f gnome-text-editor 2>/dev/null; sleep 1
setsid gnome-text-editor >/tmp/te3.log 2>&1 &
for i in 1 2 3 4 5 6 7 8; do
    V=$(timeout 3 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method org.freedesktop.DBus.Properties.Get sm.puri.OSK0 Visible 2>/dev/null)
    echo "t=$i $V"; sleep 0.7
done
grim /tmp/osk-after-restart.png 2>&1
ls -l /tmp/osk-after-restart.png