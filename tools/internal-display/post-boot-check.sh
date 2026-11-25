#!/bin/sh
# Read-only post-boot verification for the internal DRM/DSI panel candidate.
# Run on the device over SSH after an authorized boot.  Changes nothing.
export PATH=/usr/sbin:/usr/bin:/sbin:/bin

echo "===== identity ====="
date -u '+%Y-%m-%dT%H:%M:%SZ'
uname -a
cat /proc/sys/kernel/random/boot_id
cat /proc/uptime
echo "battery: $(cat /sys/class/power_supply/qcom-battery/capacity 2>/dev/null)% $(cat /sys/class/power_supply/qcom-battery/status 2>/dev/null)"

echo "===== kernel cmdline ====="
cat /proc/cmdline

echo "===== DRM / DSI / panel ====="
ls -l /dev/dri 2>/dev/null || echo "(no /dev/dri)"
ls -l /sys/class/drm 2>/dev/null || echo "(no /sys/class/drm)"
echo "--- mipi-dsi drivers:"
ls /sys/bus/mipi-dsi/drivers 2>/dev/null || true
echo "--- mipi-dsi devices:"
ls -l /sys/bus/mipi-dsi/devices 2>/dev/null || true
echo "--- backlight:"
for b in /sys/class/backlight/*; do
    [ -e "$b" ] || continue
    echo "$b brightness=$(cat "$b/brightness" 2>/dev/null) max=$(cat "$b/max_brightness" 2>/dev/null)"
done
echo "--- DRM summary:"
cat /sys/kernel/debug/dri/0/summary 2>/dev/null || echo "(debugfs/dri summary unavailable)"

echo "===== panel / mdss / dsi dmesg (errors and info) ====="
dmesg | grep -iE 'panel|guacamoleb|mdss|dpu|dsi|drm|backlight|regulator.*poc|vreg_l14a' | tail -120

echo "===== failures / deferrals ====="
dmesg | grep -iE 'error|failed|defer|timeout|panic|oops|BUG' | tail -60

echo "===== framebuffer / console ====="
ls -l /dev/fb* 2>/dev/null || echo "(no /dev/fb)"
cat /sys/class/graphics/fb0/virtual_size 2>/dev/null || true
cat /proc/fb 2>/dev/null || true

echo "===== Xorg availability (no autostart was installed) ====="
command -v Xorg Xorg.wrap xinit xterm 2>/dev/null
ls -l /usr/lib/xorg/modules/drivers/ 2>/dev/null

echo "===== done ====="
