#!/bin/bash
# Offline read-only audit of the frozen Debian image (mount ro, no writes).
set -u
IMG=/mnt/c/AI/phone-to-desk/build/debian-rootfs/debian-root1.img
SUMS=/mnt/c/AI/phone-to-desk/artifacts/debian-migration/firmware/SHA256SUMS
MNT=/mnt/gate0img
mkdir -p "$MNT"
mountpoint -q "$MNT" && umount "$MNT"
mount -o loop,ro "$IMG" "$MNT" || { echo "MOUNT FAILED"; exit 1; }
echo "mounted_readonly=$(findmnt -no OPTIONS "$MNT" | grep -o '^ro')"
echo "--- /lib/firmware entry inventory (image)"
cd "$MNT/lib/firmware" || { umount "$MNT"; exit 1; }
total=$(find . | wc -l)
files=$(find . -type f | wc -l)
links=$(find . -type l | wc -l)
dirs=$(find . -type d | wc -l)
bytes=$(find . -type f -printf '%s\n' | awk '{s+=$1} END {print s}')
echo "total_nodes=$total"
echo "regular_files=$files"
echo "symlinks=$links"
echo "dirs=$dirs"
echo "regular_bytes=$bytes"
echo "SHA256SUMS_in_image=$(test -e SHA256SUMS && echo yes || echo no)"
echo "--- symlinks"
find . -type l -printf '%p -> %l\n'
echo "--- sha256sum -c against the 91-line host manifest"
sha256sum -c "$SUMS" > /tmp/fw-check.txt 2>&1
rc=$?
echo "sha256sum_check_rc=$rc"
grep -c ': OK$' /tmp/fw-check.txt
grep -v ': OK$' /tmp/fw-check.txt | head -10
echo "--- image /boot (must be empty)"
ls -la "$MNT/boot"
echo "--- image root ext4 (read-only view)"
df -B1 "$MNT" | tail -1
cd /
umount "$MNT"
echo "unmounted=$(mountpoint -q "$MNT" && echo NO || echo YES)"
