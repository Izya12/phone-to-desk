#!/bin/sh
# qcom-display-report.sh — MANUAL diagnostic (not installed as a unit)
# Install to: /usr/local/libexec/qcom-display-report.sh   (mode 0755) — optional
# Run:        qcom-display-report.sh     (as root; read-only)
#
# The DRM/DSI/DP and Type-C/FSA4480 paths are entirely kernel-side on this
# platform and need NO systemd ordering: on the M2 kernel
#   CONFIG_DRM_MSM=y, DRM_MSM_DSI=y, DRM_MSM_DP=y  (framebuffer console works
#   before userspace), CONFIG_TYPEC=y, CONFIG_TYPEC_QCOM_PMIC=y,
#   CONFIG_TYPEC_MUX_FSA4480=y (built-in, i2c 0-0042), CONFIG_TYPEC_DP_ALTMODE=m
#   (typec_displayport autoloaded by udev modalias).
# Xorg's modesetting driver then picks up card0.  This script only records what
# the kernel reports so first-boot display problems can be triaged from the log.
#
# Reference state observed on the pmOS boot:
#   card0-DSI-1: connected   (DSI-1 1080x2340, panel s6e3fc2x01)
#   card0-DP-1 : disconnected (attached only when the dock is plugged)
#   card0-Writeback-1: unknown
#   /sys/class/typec/port0 + port0-partner
#   /sys/bus/i2c/devices/0-0042/name = fsa4480
set -u

echo "=== qcom-display-report $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="
echo "--- drm version: $(cat /sys/class/drm/version 2>/dev/null)"
for s in /sys/class/drm/card*-*/status; do
    [ -r "$s" ] || continue
    echo "$(basename "$(dirname "$s")"): $(cat "$s")"
done
echo "--- drm driver"
for d in /sys/class/drm/card*/device/driver; do
    [ -e "$d" ] && echo "card -> $(readlink -f "$d")"
done
echo "--- edid sizes (0 for DSI panel is normal: modes come from DT)"
for e in /sys/class/drm/card*-*/edid; do
    [ -r "$e" ] && echo "$e: $(stat -c %s "$e" 2>/dev/null) bytes"
done
echo "--- tty/framebuffer"
cat /sys/class/tty/tty0/active 2>/dev/null
for f in /sys/class/graphics/fb*/name; do [ -r "$f" ] && echo "$f = $(cat "$f")"; done
echo "--- typec"
for p in /sys/class/typec/*; do
    echo "$(basename "$p"): $(cat "$p/data_role" 2>/dev/null)/$(cat "$p/power_role" 2>/dev/null)"
done
echo "--- fsa4480 (i2c 0-0042)"
if [ -e /sys/bus/i2c/devices/0-0042/name ]; then
    echo "0-0042 name=$(cat /sys/bus/i2c/devices/0-0042/name) driver=$(readlink -f /sys/bus/i2c/devices/0-0042/driver 2>/dev/null)"
else
    echo "0-0042 (fsa4480) not present"
fi
echo "--- backlight"
for b in /sys/class/backlight/*; do
    [ -d "$b" ] || continue
    echo "$(basename "$b"): brightness=$(cat "$b/brightness" 2>/dev/null)/$(cat "$b/max_brightness" 2>/dev/null)"
done
echo "=== end ==="
exit 0
