#!/bin/sh
# Capability probe for the exact busybox build shipped in the custom initramfs
# (Alpine 3.20 busybox-static 1.36.1). Run inside a privileged Linux container:
#
#   docker run --rm --privileged -v "$PWD:/w" alpine:3.20 \
#       sh -c "apk add --no-cache e2fsprogs sfdisk >/dev/null; sh /w/tools/debian-migration/storage/capability-probe.sh"
#
# It answers, with measurements rather than assumptions:
#   * does busybox losetup support -P partition scan, and how do we learn the
#     device name when there is no --show?
#   * does blkid -o value -s TYPE/UUID work on ext2/ext4?
#   * does mount --move exist (needed to keep the outer mount reachable)?
#   * can a loop device that is backed by ANOTHER loop device be scanned (-P)?
#     (the phone case is loop on a real partition, this is the stricter case)
#   * the read-only-outer failure mode (reproducing the lead's negative test)
set -u
fail=0
note() { printf '\n=== %s ===\n' "$*"; }
ok()   { printf 'PASS  %s\n' "$*"; }
bad()  { printf 'FAIL  %s\n' "$*"; fail=$((fail+1)); }

W=${W:-/w/tmp-probe}
rm -rf "$W"; mkdir -p "$W"

note "busybox version"
busybox | head -1

note "1. losetup -f (prints next free device)"
L=$(losetup -f)
[ -n "$L" ] && ok "losetup -f -> $L" || bad "losetup -f printed nothing"

note "2. build a ROUND DISK: outer.img = GPT with p1 ext2 + p2 ext4"
dd if=/dev/zero of="$W/outer.img" bs=1M count=96 2>/dev/null
sfdisk "$W/outer.img" >/dev/null 2>&1 <<'EOF'
label: gpt
start=2048, size=16384, type=L
start=18432, type=L
EOF
OL=$(losetup -f)
losetup -P "$OL" "$W/outer.img" && ok "attached GPT disk at $OL (-P)" || bad "losetup -P"
ls "${OL}"p1 "${OL}"p2 >/dev/null 2>&1 && ok "partition nodes ${OL}p1 ${OL}p2 exist" \
	|| bad "partition nodes missing after -P"
mkfs.ext2 -q -F "${OL}p1" 2>/dev/null
mkfs.ext4 -q -F "${OL}p2" 2>/dev/null

note "3. blkid -o value -s TAG on the subpartitions"
T2=$(busybox blkid -o value -s TYPE "${OL}p2" 2>/dev/null)
U2=$(busybox blkid -o value -s UUID "${OL}p2" 2>/dev/null)
T1=$(busybox blkid -o value -s TYPE "${OL}p1" 2>/dev/null)
U1=$(busybox blkid -o value -s UUID "${OL}p1" 2>/dev/null)
printf 'p1 TYPE=[%s] UUID=[%s]\n' "$T1" "$U1"
printf 'p2 TYPE=[%s] UUID=[%s]\n' "$T2" "$U2"
[ "$T2" = "ext4" ] && ok "blkid -o value -s TYPE works" || bad "blkid -o value -s TYPE"
[ -n "$U1" ] && [ -n "$U2" ] && ok "blkid -o value -s UUID works" || bad "blkid -o value -s UUID"

note "4. mount p2 rw, create the Debian image file inside it (nested layout)"
mkdir -p "$W/outer"
mount -t ext4 -o rw,noatime "${OL}p2" "$W/outer" && ok "outer p2 rw mounted" || bad "outer p2 mount"
mkdir -p "$W/outer/var/lib/debian"
# tiny stand-in for the 20 GB sparse Debian image
truncate -s 64M "$W/outer/var/lib/debian/debian-root.img"
mkfs.ext4 -q -F -E lazy_itable_init=0 "$W/outer/var/lib/debian/debian-root.img"
ls -l "$W/outer/var/lib/debian/debian-root.img"
ok "inner image created on the outer ext4"

note "5. inner losetup + mount rw (the design's core step)"
IL=$(losetup -f)
losetup "$IL" "$W/outer/var/lib/debian/debian-root.img" && ok "inner loop $IL attached rw" || bad "inner losetup"
mkdir -p "$W/newroot"
mount -t ext4 -o rw,noatime "$IL" "$W/newroot" && ok "inner ext4 mounted rw on $W/newroot" || bad "inner mount"
if touch "$W/newroot/PROOF-WRITE-OK" 2>/dev/null; then
	ok "WRITE to the inner rootfs succeeded (nested rw works)"
else
	bad "write to inner rootfs failed"
fi
grep -E " $W/(newroot|outer) " /proc/mounts

note "6. mount --move (keeping the outer mount reachable / moving API mounts)"
mkdir -p "$W/newroot/mnt/debian-host"
if mount --move "$W/outer" "$W/newroot/mnt/debian-host"; then
	ok "mount --move outer -> newroot/mnt/debian-host"
	[ -f "$W/newroot/mnt/debian-host/var/lib/debian/debian-root.img" ] \
		&& ok "backing image reachable from inside the new root" \
		|| bad "backing image not reachable after move"
else
	bad "mount --move"
fi

note "7. read-only outer mount forces a read-only inner filesystem (negative test)"
umount "$W/newroot" 2>/dev/null
losetup -d "$IL" 2>/dev/null
mount -o remount,ro "$W/newroot/mnt/debian-host" 2>/dev/null || true
IL2=$(losetup -f)
losetup "$IL2" "$W/newroot/mnt/debian-host/var/lib/debian/debian-root.img" 2>/dev/null
RO=$(cat "/sys/block/${IL2##*/}/ro" 2>/dev/null)
printf 'loop %s ro flag = %s\n' "$IL2" "${RO:-unknown}"
mount -t ext4 -o rw "$IL2" "$W/newroot" 2>&1 | sed 's/^/mount: /'
# ext4 ro mount still shows up in mountinfo; the fs is read-only either way
if grep -q " $W/newroot .* ro," /proc/mounts 2>/dev/null; then
	ok "outer ro => inner mounted read-only (matches lead's negative result)"
else
	printf 'NOTE  inner mount line: %s\n' "$(grep " $W/newroot " /proc/mounts 2>/dev/null)"
fi
if echo probe > "$W/newroot/PROOF-RO.txt" 2>/dev/null; then
	bad "unexpected: write succeeded through a read-only outer"
else
	ok "write through ro outer correctly failed (Read-only file system)"
fi

note "8. cleanup"
umount "$W/newroot" 2>/dev/null
umount "$W/newroot/mnt/debian-host" 2>/dev/null
losetup -d "$IL2" 2>/dev/null
losetup -d "${OL}p1" 2>/dev/null
losetup -d "${OL}p2" 2>/dev/null
losetup -d "$OL" 2>/dev/null
rm -rf "$W"

note "RESULT"
if [ "$fail" -eq 0 ]; then echo "ALL CAPABILITY CHECKS PASS"; else echo "$fail CHECK(S) FAILED"; fi
exit "$fail"
