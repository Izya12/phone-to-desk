#!/bin/sh
# MEASURE the loop-device budget and lifecycle on this LinuxKit kernel.
# Read-only except for a controlled attach/detach probe on ONE device it owns.
set -u
echo "=== kernel ==="
uname -a
echo ""
echo "=== loop module parameters ==="
for p in max_loop max_part; do
	printf '%s = %s\n' "$p" "$(cat /sys/module/loop/parameters/$p 2>/dev/null || echo ABSENT)"
done
echo ""
echo "=== device nodes visible in this container (/dev is a tmpfs) ==="
ls -l /dev/loop-control 2>&1
ls -d /dev/loop* 2>/dev/null | tr '\n' ' '; echo
echo "count: $(ls -d /dev/loop[0-9]* 2>/dev/null | wc -l)"
echo ""
echo "=== /dev/loop* inside vs outside: host sysfs truth ==="
echo "sysfs loop block devices: $(ls -d /sys/block/loop[0-9]* 2>/dev/null | wc -l)"
for d in /sys/block/loop[0-9]*; do
	[ -e "$d" ] || continue
	printf '%s dev=%s ro=%s backing=[%s] autoclear=%s\n' \
		"$(basename "$d")" "$(cat "$d/dev" 2>/dev/null)" \
		"$(cat "$d/ro" 2>/dev/null)" \
		"$(cat "$d/loop/backing_file" 2>/dev/null)" \
		"$(cat "$d/loop/autoclear" 2>/dev/null)"
done
echo ""
echo "=== losetup -a ==="
losetup -a 2>&1
echo ""
echo "=== losetup -l (detailed) ==="
losetup -l -O NAME,BACK-FILE,RO,OFFSET,SIZELIMIT,AUTOCLEAR 2>&1 || losetup -l 2>&1
echo ""
echo "=== controlled lifecycle probe on ONE owned device ==="
F=/tmp/lifecycle-probe.img
truncate -s 8M "$F"
D=$(losetup --show -f "$F" 2>&1) || { echo "alloc failed: $D"; exit 1; }
echo "allocated: $D"
echo "after attach: $(losetup -a 2>/dev/null | grep "^$D:")"
echo "immediate release+realloc of the SAME path:"
for i in 1 2 3 4 5; do
	D2=$(losetup --show -f "$F" 2>&1) || { echo "  iter $i: alloc failed ($D2)"; break; }
	echo "  iter $i: got $D2  (same=$([ "$D2" = "$D" ] && echo yes || echo no))"
	losetup -d "$D2" && echo "  iter $i: detached ok" || echo "  iter $i: detach FAILED"
	if [ -e "/sys/block/$(basename "$D2")/loop/backing_file" ]; then
		bf=$(cat "/sys/block/$(basename "$D2")/loop/backing_file" 2>/dev/null)
		[ -n "$bf" ] && echo "  iter $i: WARNING still attached backing=[$bf]"
	fi
	sleep 0.1
done
echo ""
echo "=== nested-loop detach order probe ==="
INNER_IMG=/tmp/nested-inner.img
truncate -s 16M "$INNER_IMG"
OUT=$(losetup --show -f "$INNER_IMG" 2>&1) || { echo "outer alloc failed"; exit 1; }
echo "outer(file-backed): $OUT"
mkfs.ext4 -q -F "$OUT" 2>/dev/null || true
mkdir -p /tmp/nest
mount -t ext4 "$OUT" /tmp/nest 2>/dev/null || echo "mount failed (continue)"
truncate -s 8M /tmp/nest/debian.img
mkfs.ext4 -q -F /tmp/nest/debian.img 2>/dev/null || true
IN=$(losetup --show -f /tmp/nest/debian.img 2>&1)
echo "inner(nested, backing file lives on $OUT): $IN -> $(/sys/block/$(basename "$IN")/loop/backing_file 2>/dev/null)"
echo "detaching outer first (expected to fail or be unsafe):"
losetup -d "$OUT" 2>&1; echo "  rc=$?"
echo "  outer still attached? $(losetup -a 2>/dev/null | grep -c "^$OUT:")"
echo "detaching inner first:"
losetup -d "$IN" 2>&1; echo "  rc=$?"
sync; sleep 0.2
echo "detaching outer after inner:"
losetup -d "$OUT" 2>&1; echo "  rc=$?"
umount /tmp/nest 2>/dev/null
echo "final losetup -a: $(losetup -a 2>/dev/null | wc -l) attached"
losetup -a 2>&1
echo ""
echo "=== END MEASUREMENT ==="
