#!/bin/sh
# READ-ONLY: identity, storage layout, depmod resolution (modprobe dry-run).
echo "=== IDENTITY ==="
for f in model compatible serialno; do
  [ -e "/proc/device-tree/$f" ] && echo "$f=$(tr -d '\0' < /proc/device-tree/$f)"
done
echo "cmdline serial/slot/project:"
tr ' ' '\n' < /proc/cmdline | grep -E 'serialno|slot_suffix|project_codename|hw_version|prjname|platform_name'
uname -r
echo "hostname=$(hostname)"

echo "=== STORAGE LAYOUT (live) ==="
cat /etc/fstab 2>/dev/null
echo "--- mount"
mount 2>/dev/null | head -20
echo "--- loop devices"
losetup -a 2>/dev/null
echo "--- by-partlabel"
ls /dev/disk/by-partlabel 2>/dev/null
echo "--- block devices"
lsblk 2>/dev/null | head -20
echo "--- df"
df -h 2>/dev/null | head -10

echo "=== MODPROBE DRY-RUN (depmod metadata resolution) ==="
for m in ath10k_snoc btqca hci_uart hid-generic usbhid uinput typec_displayport qcom-wdt ncm; do
  echo "--- $m"
  modprobe -n -v "$m" 2>&1 | head -12
done

echo "=== MODULE METADATA CONSISTENCY ==="
ls -1 /lib/modules/7.0.0-sm8150-panel | head -30
echo "--- modules.dep head"
head -5 /lib/modules/7.0.0-sm8150-panel/modules.dep
echo "--- modules.softdep"
cat /lib/modules/7.0.0-sm8150-panel/modules.softdep 2>/dev/null
echo "--- builtin count"
wc -l /lib/modules/7.0.0-sm8150-panel/modules.builtin 2>/dev/null
echo "--- depmod version"
depmod -V 2>&1 | head -2
kmod --version 2>&1 | head -2

echo "=== BOOT PARTITION READ (non-root) ==="
ls -l /dev/disk/by-partlabel/boot_a 2>/dev/null
cat /sys/class/block/*/size 2>/dev/null | head -3
for p in /sys/class/block/*; do
  n=$(basename "$p")
  case "$n" in
    *boot*) echo "$n size512=$(cat "$p/size" 2>/dev/null)";;
  esac
done

echo "=== SESSION CHECK ==="
ss -tnp state established 2>/dev/null
who 2>/dev/null
loginctl list-sessions 2>/dev/null

echo "=== DONE ==="
