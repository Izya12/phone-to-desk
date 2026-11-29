#!/bin/sh
export XDG_RUNTIME_DIR=/run/user/10000
PH=$(pgrep -x phosh)
BUS=$(tr "\0" "\n" < /proc/$PH/environ | grep -m1 DBUS_SESSION_BUS_ADDRESS)
[ -n "$BUS" ] && export "${BUS?}"
export WAYLAND_DISPLAY=wayland-0
pkill -f /usr/bin/foot 2>/dev/null; sleep 1
WAYLAND_DEBUG=1 setsid /usr/bin/foot >/tmp/foot-debug.log 2>&1 &
sleep 4
pkill -f /usr/bin/foot
echo "== text_input bindings in foot log =="
grep -E "zwp_text_input_manager_v3|zwp_text_input_v3" /tmp/foot-debug.log | head -12
echo "== enable/commit =="
grep -E "enable|\.commit" /tmp/foot-debug.log | grep -i text | head -8
echo "== log size: $(wc -l < /tmp/foot-debug.log)"