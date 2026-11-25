#!/bin/sh
# Post-preflight read-only state snapshot: proves the preflight changed nothing.
set -u
echo "===== POST-PREFLIGHT STATE (read-only) ====="
date -u
echo "--- uptime / cmdline slot"
uptime
tr ' ' '\n' < /proc/cmdline | grep -E 'slot_suffix|verifiedbootstate|serialno' || true
echo "--- mounts (root/boot/loop relevant)"
grep -E 'loop0| / | /boot ' /proc/mounts
echo "--- loop devices"
losetup -a
echo "--- capacity / inodes"
df -B1 / /boot
df -i /
echo "--- /var/lib/debian must still be absent"
ls -la /var/lib/debian 2>&1
ls -la /mnt/debian-host /outer /newroot 2>&1
echo "--- power"
cat /sys/class/power_supply/qcom-battery/capacity /sys/class/power_supply/qcom-battery/status /sys/class/power_supply/qcom-battery/temp 2>/dev/null
echo "--- sshd"
rc-service sshd status 2>&1 | head -2
echo "===== END ====="
