#!/bin/sh
# rollback.sh — undo the Wi-Fi bring-up experiment. Idempotent. No partition or image changes.
#
# Effects, in order:
#   1. stop rmtfs  -> rmtfs sends "stop" to remoteproc0 and exits (modem goes offline)
#   2. unload qcom_pd_mapper if nothing uses it
#   3. verify: modem offline, no wlan0, Bluetooth/HID untouched
#
# It does NOT touch /etc/modules, runlevels, NetworkManager profiles or any protected NV
# partition. Use it if the modem crash-loops or if Wi-Fi work is paused for the day.
set -u
say() { echo "$*"; }

say "=== 1. stopping rmtfs (stops MPSS via rmtfs -s) ==="
if pidof rmtfs >/dev/null 2>&1; then
  rc-service rmtfs stop || say "warn: rc-service rmtfs stop returned non-zero"
  sleep 2
fi
if pidof rmtfs >/dev/null 2>&1; then
  say "warn: rmtfs still running, sending TERM"
  kill "$(pidof rmtfs)" 2>/dev/null
  sleep 3
fi
say "rmtfs running: $(pidof rmtfs || echo no)"

say "=== 2. modem state ==="
if [ -e /sys/class/remoteproc/remoteproc0/state ]; then
  rp=$(cat /sys/class/remoteproc/remoteproc0/state)
  say "remoteproc0: $rp"
  if [ "$rp" = "running" ]; then
    say "modem still running: requesting stop once (no retry loop)"
    echo stop > /sys/class/remoteproc/remoteproc0/state 2>/dev/null || say "warn: stop write failed"
    sleep 2
    say "remoteproc0 now: $(cat /sys/class/remoteproc/remoteproc0/state)"
  fi
fi

say "=== 3. unloading pd-mapper module ==="
if lsmod | grep -q '^qcom_pd_mapper'; then
  rmmod qcom_pd_mapper 2>/dev/null && say "qcom_pd_mapper unloaded" || say "warn: qcom_pd_mapper busy (a rproc may still be up)"
else
  say "qcom_pd_mapper not loaded"
fi

say "=== 4. verification ==="
[ -e /sys/class/net/wlan0 ] && say "warn: wlan0 still present" || say "ok: no wlan0"
if [ -d /sys/class/bluetooth/hci0 ]; then say "ok: hci0 present ($(timeout 8 bluetoothctl show 2>/dev/null | sed -n 's/^Controller \(..:..:..:..:..:..\).*/\1/p' | head -1))"; else say "WARN: hci0 missing"; fi
timeout 8 bluetoothctl devices Connected 2>/dev/null | sed 's/^/   connected: /'
ip -br addr show usb0 2>/dev/null | sed 's/^/   /'
say "rollback complete"
