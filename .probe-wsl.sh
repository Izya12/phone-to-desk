#!/bin/bash
echo "PATH=$PATH"
echo "--- binaries ---"
for t in python3 python sha256sum busybox zstd cpio tar gzip xz awk sed grep mount losetup sfdisk mkfs.ext4 mkfs.ext2 debugfs e2fsck dpkg dpkg-deb dpkg-query systemctl sshd ssh-keygen openssl curl wget; do
  p=$(command -v "$t" 2>/dev/null || true); echo "$t=${p:-MISSING}"
done
echo "--- packages ---"
dpkg-query -W -f='${Package}\n' 2>/dev/null | wc -l
dpkg-query -W -f='${Package} ${Version}\n' 2>/dev/null | grep -E '^(coreutils|python3|busybox|zstd|cpio|tar|util-linux|e2fsprogs|openssh|systemd|dpkg|kmod|file)' || true
echo "--- route/dns ---"
ip route 2>/dev/null
getent hosts deb.debian.org 2>&1 | head -2
timeout 5 bash -c 'cat < /dev/null > /dev/tcp/1.1.1.1/443' && echo TCP-OK || echo TCP-FAIL
echo "--- storage lab x86 tools ---"
ls -l /mnt/c/AI/phone-to-desk/artifacts/debian-migration/storage/lab-x86_64/ 2>/dev/null | head
file /mnt/c/AI/phone-to-desk/artifacts/debian-migration/storage/lab-x86_64/busybox 2>/dev/null || true
