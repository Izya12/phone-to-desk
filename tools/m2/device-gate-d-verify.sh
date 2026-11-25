#!/bin/sh
# READ-ONLY GATE-D verification: XFCE autostarted on tty1 with DSI + external DP.
echo "=== TIME / BOOT ==="
date -u; awk '{print "uptime_s=" $1}' /proc/uptime; cat /proc/sys/kernel/random/boot_id
echo
echo "=== X SESSION ==="
ps -eo pid,ppid,pgid,stat,tty,args | grep -E 'Xorg|xterm|xfce4-session|xfwm4|xfce4-panel|xfdesktop|xfsettingsd|xfce4-power-manager|dbus-run-session|thunar|tumblerd' | grep -v grep
echo "--- stopped (T) GUI procs: $(ps -eo stat,args | grep -E 'Xorg|xfce|xterm' | grep -v grep | grep -c '^T' || true)"
echo "--- Xorg command"; tr '\0' ' ' < /proc/$(pgrep -x Xorg | head -1)/cmdline 2>/dev/null; echo
echo "--- Xorg log errors/warnings"
grep -E '\(EE\)' /var/log/Xorg.0.log 2>/dev/null
echo "EE count: $(grep -c '(EE)' /var/log/Xorg.0.log 2>/dev/null)"
grep -E '\(WW\)' /var/log/Xorg.0.log 2>/dev/null | head -8
echo "--- Xorg driver / outputs / modes"
grep -E 'Using (fbdev|modeset) driver|Output .* (connected|enabled)|Modeline .*2560|Setting mode' /var/log/Xorg.0.log 2>/dev/null | head -16
echo "--- X screens"
XAUTH=$(ls -t /home/pmos/.serverauth.* 2>/dev/null | head -1)
DISPLAY=:0 XAUTHORITY="$XAUTH" xset q 2>&1 | head -6
echo "--- xdpyinfo/xrandr presence"
command -v xdpyinfo xrandr xwininfo xwd import 2>/dev/null
DISPLAY=:0 XAUTHORITY="$XAUTH" xdpyinfo 2>/dev/null | grep -E 'dimensions|screen #|depth of root' | head -6
echo "--- root window children (XFCE windows)"
DISPLAY=:0 XAUTHORITY="$XAUTH" xwininfo -root -tree 2>/dev/null | head -20
echo
echo "=== DRM / MODES ==="
for d in card0-DSI-1 card0-DP-1; do
  echo "$d: status=$(cat /sys/class/drm/$d/status) enabled=$(cat /sys/class/drm/$d/enabled 2>/dev/null) dpms=$(cat /sys/class/drm/$d/dpms 2>/dev/null) mode=$(head -1 /sys/class/drm/$d/modes 2>/dev/null)"
done
echo "--- backlight"; cat /sys/class/backlight/*/brightness 2>/dev/null
echo
echo "=== SINCE X START: KERNEL ERRORS ==="
echo "dpu_irq_err=$(dmesg | grep -c 'dpu_encoder_helper_wait_for_irq')"
echo "vblank_timeout=$(dmesg | grep -ci 'vblank timeout')"
echo "drm_err=$(dmesg | grep -ciE '\[drm:.*(error|warn)')"
echo "panic_oops=$(dmesg | grep -cE 'Kernel panic|\bOops\b|BUG:|Call trace')"
echo "smmu_fault=$(dmesg | grep -ciE 'context fault|Unhandled.*fault')"
echo "--- last DRM/DPU/DSI messages (tail)"
dmesg | grep -iE 'dpu|dsi|displayport|drm|vblank|smmu' | tail -12
echo
echo "=== SESSION / SEAT ==="
loginctl list-sessions 2>/dev/null
loginctl show-session $(loginctl list-sessions --no-legend 2>/dev/null | awk '$3=="pmos"{print $1; exit}') 2>/dev/null | grep -E 'VTNr|Seat|Active|Remote|Type|Service' | head -8
echo "--- seat"; loginctl show-seat seat0 2>/dev/null | head -8
echo
echo "=== POWER / THERMAL NOW ==="
echo "capacity=$(cat /sys/class/power_supply/qcom-battery/capacity 2>/dev/null) status=$(cat /sys/class/power_supply/qcom-battery/status 2>/dev/null) uv=$(cat /sys/class/power_supply/qcom-battery/voltage_now 2>/dev/null) temp=$(cat /sys/class/power_supply/qcom-battery/temp 2>/dev/null)"
echo "charger_online=$(cat /sys/class/power_supply/pm8150b-charger/online 2>/dev/null) status=$(cat /sys/class/power_supply/pm8150b-charger/status 2>/dev/null)"
echo "cpu_temp_max=$(cat /sys/class/thermal/thermal_zone*/temp 2>/dev/null | sort -n | tail -1)"
echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"
echo "--- USB role / dock"; cat /sys/class/typec/port0/data_role 2>/dev/null; lsusb 2>/dev/null | grep -iE '343c|05e3|1a86' | head -4
echo
echo "=== INPUT DEVICES ==="
ls /dev/input/ 2>/dev/null | head -10
command -v libinput 2>/dev/null && libinput list-devices 2>/dev/null | grep -E '^Device|Kernel' | head -10
echo
echo "=== AUTOSTART CONFIG ==="
grep '^tty1' /etc/inittab
ls -l /etc/inittab.bak-xfce-* 2>&1 | tail -2
ls -l /home/pmos/.xfce-autostart-disabled 2>&1
echo "--- .profile guard"; grep -n 'tty1\|disabled\|startx' /home/pmos/.profile | head -8
echo "DONE"
