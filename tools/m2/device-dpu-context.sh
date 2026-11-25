#!/bin/sh
# READ-ONLY: dmesg context around the t≈2245-2260 s DPU event on the current boot.
echo "=== uptime ==="
awk '{print $1}' /proc/uptime
echo "=== dmesg 2230-2280s ==="
dmesg | grep -E '^\[ *22[3-8][0-9]\.' 
echo "=== dmesg 2240-2255s (exact) ==="
dmesg | grep -E '^\[ *224[0-9]\.|^\[ *225[0-5]\.'
echo "=== display/DRM/dpu lines this boot ==="
dmesg | grep -iE 'dpu|drm|dsi|vblank|mdss|backlight|blank'
echo "=== console blank / pm events ==="
dmesg | grep -iE 'console|fbcon|blank|pm_' | tail -20
echo "=== DONE ==="
