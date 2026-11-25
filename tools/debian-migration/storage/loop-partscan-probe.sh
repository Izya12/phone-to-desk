#!/bin/sh
# Why does `losetup -P` not expose partition nodes inside a container?
# Distinguishes kernel behaviour from the container's /dev tmpfs.
set -u
echo "kernel: $(uname -r)"
echo "loop max_part = $(cat /sys/module/loop/parameters/max_part 2>/dev/null)"
echo "loop max_loop = $(cat /sys/module/loop/parameters/max_loop 2>/dev/null)"
echo "--- /dev is: ---"
grep ' /dev ' /proc/mounts
rm -f /tmp/disk.img
truncate -s 32M /tmp/disk.img
sfdisk /tmp/disk.img >/dev/null 2>&1 <<'EOF'
label: gpt
start=2048, size=8192, type=L
start=10240, type=L
EOF
echo "--- after sfdisk ---"
sfdisk -d /tmp/disk.img 2>&1 | head -8
L=$(losetup -f)
echo "losetup -f -> $L"
losetup -P "$L" /tmp/disk.img && echo "losetup -P rc=0"
sleep 0.3
echo "--- /sys/class/block entries for the new loop ---"
ls -d /sys/class/block/$(basename "$L")* 2>&1
echo "--- /proc/partitions ---"
grep "$(basename "$L")" /proc/partitions 2>&1
echo "--- /dev nodes ---"
ls -l ${L} ${L}p1 ${L}p2 2>&1
echo "--- partscan flag ---"
cat /sys/block/$(basename "$L")/loop/partscan 2>/dev/null
echo "--- try raising max_part and retry ---"
losetup -d "$L" 2>/dev/null
if echo 16 > /sys/module/loop/parameters/max_part 2>/dev/null; then
	echo "max_part set to $(cat /sys/module/loop/parameters/max_part)"
else
	echo "cannot write max_part"
fi
L2=$(losetup -f)
losetup -P "$L2" /tmp/disk.img && echo "losetup -P rc=0 (after max_part)"
sleep 0.3
ls -d /sys/class/block/$(basename "$L2")* 2>&1
grep "$(basename "$L2")" /proc/partitions 2>&1
ls -l ${L2}p1 ${L2}p2 2>&1
echo "--- mknod fallback test ---"
MAJ=$(cat /sys/class/block/$(basename "$L2")/dev | cut -d: -f1)
MIN=$(cat /sys/class/block/$(basename "$L2")/dev | cut -d: -f2)
echo "loop dev major:minor = $MAJ:$MIN"
for m in $(cat /sys/class/block/$(basename "$L2")p1/dev 2>/dev/null); do
	echo "p1 dev = $m"; mm=${m#*:}; mknod /tmp/test-p1 b "$MAJ" "$mm" 2>&1 && echo "mknod OK" && ls -l /tmp/test-p1
done
losetup -d "$L2" 2>/dev/null
