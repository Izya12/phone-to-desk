#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/10000
PH=$(pgrep -x phosh)
BUS=$(tr "\0" "\n" < /proc/$PH/environ | grep -m1 DBUS_SESSION_BUS_ADDRESS)
[ -n "$BUS" ] && export "${BUS?}"
export WAYLAND_DISPLAY=wayland-0
visible() { timeout 3 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method org.freedesktop.DBus.Properties.Get sm.puri.OSK0 Visible 2>/dev/null; }
test_app() {
    name=$1; cmd=$2
    echo "== $name =="
    timeout 5 gdbus call --session --dest sm.puri.OSK0 --object-path /sm/puri/OSK0 --method sm.puri.OSK0.SetVisible false >/dev/null 2>&1
    pkill -f "$cmd" 2>/dev/null; sleep 1
    setsid "$cmd" >/dev/null 2>&1 &
    for i in 1 2 3 4 5 6; do echo "  t=$i $(visible)"; sleep 0.8; done
    pkill -f "$cmd" 2>/dev/null
    sleep 1
}
test_app foot /usr/bin/foot
test_app kgx /usr/bin/kgx
echo "== stevia schemas =="
gsettings list-schemas 2>/dev/null | grep -iE "osk|stevia" | head -5
for s in $(gsettings list-schemas 2>/dev/null | grep -iE "osk|stevia"); do
  echo "--- $s"; gsettings list-recursively "$s" 2>/dev/null | head -12
done