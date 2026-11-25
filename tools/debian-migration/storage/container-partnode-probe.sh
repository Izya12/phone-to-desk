#!/bin/sh
set -u
echo "--- devtmpfs mount into a directory ---"
mkdir -p /tmp/dv
if mount -t devtmpfs dev /tmp/dv 2>/dev/null; then
	echo "DVTMPFS_OK: $(ls /tmp/dv | wc -l) entries, loop-control present: $([ -e /tmp/dv/loop-control ] && echo yes || echo no)"
	umount /tmp/dv
else
	echo "DVTMPFS_FAILED"
fi
echo "--- partition nodes: kernel registers them, /dev tmpfs does not show them ---"
apk add --no-cache sfdisk e2fsprogs util-linux >/dev/null 2>&1
truncate -s 32M /tmp/d.img
printf 'label: gpt\nstart=2048, size=8192, type=L\nstart=10240, type=L\n' | sfdisk /tmp/d.img >/dev/null 2>&1
L=$(losetup -f)
losetup -P "$L" /tmp/d.img
sleep 0.2
B=$(basename "$L")
echo "loop=$L"
ls -d /sys/class/block/"$B"* 2>/dev/null
ls -l /dev/"$B"p1 2>/dev/null && echo "node already present" || echo "node NOT present in /dev (container tmpfs)"
for p in /sys/class/block/"$B"p*; do
	[ -e "$p" ] || continue
	n=$(basename "$p")
	d=$(cat "$p/dev")
	mj=${d%:*}
	mn=${d#*:}
	if mknod "/dev/$n" b "$mj" "$mn"; then echo "mknod /dev/$n $mj:$mn OK"; fi
done
ls -l /dev/"$B"p1 /dev/"$B"p2 2>&1
mkfs.ext4 -q -F /dev/"$B"p2 2>/dev/null && echo "mkfs on partition node OK"
mkdir -p /tmp/mnt
mount -t ext4 /dev/"$B"p2 /tmp/mnt 2>&1 && echo "mount on partition node OK" && umount /tmp/mnt
losetup -d "$L"
