#!/bin/sh
# Read-only display diagnostics for the M2/DP incident. No state changes.
echo "=== BOOT ==="
uname -r
cat /proc/sys/kernel/random/boot_id
cut -d' ' -f1 /proc/uptime
echo
echo "=== DRM CONNECTORS ==="
for c in /sys/class/drm/card0-DSI-1 /sys/class/drm/card0-DP-1; do
  echo "$(basename $c): status=$(cat $c/status 2>/dev/null) enabled=$(cat $c/enabled 2>/dev/null) dpms=$(cat $c/dpms 2>/dev/null)"
done
echo
echo "=== BACKLIGHT ==="
for b in /sys/class/backlight/*/; do
  echo "$(basename $b): brightness=$(cat $b/brightness 2>/dev/null)/$(cat $b/max_brightness 2>/dev/null) actual=$(cat $b/actual_brightness 2>/dev/null)"
done
echo
echo "=== DPU/DSI ERRORS (this boot) ==="
dmesg | grep -cE 'dpu_encoder_helper_wait_for_irq' || true
dmesg | grep -E 'dpu_encoder_helper_wait_for_irq|vblank wait timed out|dsi_err|dsi_err_worker' | tail -12
echo
echo "=== DPU ERROR CONTEXT (first occurrence) ==="
dmesg | sed -n "/dpu_encoder_helper_wait_for_irq/,+12p" | head -30
echo
echo "=== DRM STATE: crtc-0 block ==="
sed -n '/^crtc\[0\]/,/^crtc\[1\]/p' /sys/kernel/debug/dri/0/state 2>/dev/null | head -45
echo
echo "=== DSI-1 debugfs panel ==="
cat /sys/kernel/debug/dri/0/DSI-1/panel 2>/dev/null | head -30
echo
echo "=== XORG: DSI/DP outputs and errors ==="
grep -E 'Output DSI-1|Output DP-1|DSI-1 using|DP-1 using|Disabling|disabled|screen\(s\)|EE\)' /var/log/Xorg.0.log 2>/dev/null | tail -25
echo
echo "=== XORG TAIL ==="
tail -6 /var/log/Xorg.0.log 2>/dev/null
echo
echo "=== PROCESSES ==="
ps ax | grep -E '[X]org|[x]fce4-session|[x]fwm4|[x]fdesktop' | head -6
echo
echo "=== BOOT REASON / WATCHDOG ==="
dmesg | grep -iE 'watchdog|wdt|reboot|panic|psci|restart|poweroff|shutdown' | tail -12
echo
echo "=== JOURNAL/MESSAGES (prev boot hints) ==="
ls -l /var/log/messages 2>/dev/null
tail -20 /var/log/messages 2>/dev/null
echo
echo "=== TYPEC/BAT ==="
for f in /sys/class/typec/port0/data_role /sys/class/typec/port0/power_role /sys/class/typec/port0-partner/type; do [ -f "$f" ] && echo "$f=$(cat $f)"; done
cat /sys/class/power_supply/qcom-battery/capacity /sys/class/power_supply/qcom-battery/status
echo
echo "=== DONE ==="
