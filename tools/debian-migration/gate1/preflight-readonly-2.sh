#!/bin/sh
# GATE 1 PREFLIGHT — part 2: toolchain capability + privileged READ-ONLY superblock
# and boot_a identity reads. No write, no mount, no losetup change, no mkdir.
set -u
echo "===== PREFLIGHT-2 BEGIN ====="
echo "--- python3"
python3 -V 2>&1
python3 -c 'import os,sys,struct; print("python-ok", sys.version.split()[0], "os.rename", hasattr(os,"rename"), "SEEK_DATA", hasattr(os,"SEEK_DATA"))' 2>&1
echo "--- tar identity / sparse support"
tar --version 2>&1 | head -2
tar --help 2>&1 | grep -E -- '--sparse|-S' | head -5 || echo "tar: no sparse option in help"
echo "--- mv / cp / sync / truncate / fallocate identity"
mv --help 2>&1 | head -8
cp --version 2>&1 | head -1
sync --help 2>&1 | head -8
truncate --help 2>&1 | head -14
fallocate --version 2>&1 | head -1
cpio --version 2>&1 | head -1
sha256sum --version 2>&1 | head -1
echo "--- coreutils or busybox?"
ls -l /usr/sbin/mv /usr/sbin/cp /usr/sbin/sync /usr/sbin/truncate /usr/sbin/tar /usr/sbin/sha256sum /usr/sbin/fallocate /usr/sbin/dd 2>&1
echo "--- sudo non-interactive capability (read-only check)"
sudo -n -l 2>&1 | head -20
echo "--- ext4 superblock READ-ONLY (requires root to open block device)"
printf '%s\n' pmos | sudo -S -p '' dumpe2fs -h /dev/loop0p2 2>&1 | grep -E 'Filesystem volume name|Filesystem UUID|Filesystem features|Filesystem state|Block count|Reserved block count|Free blocks|Free inodes|Inode count|Block size|Journal inode|Journal size|Filesystem created|Last mount time|Last write time|Mount count|Maximum mount count|Filesystem flags|First block|Reserved GDT blocks|Blocks per group'
echo "--- ext4 mount/feature sanity (read-only)"
printf '%s\n' pmos | sudo -S -p '' tune2fs -l /dev/loop0p2 2>&1 | grep -E 'Filesystem features|Filesystem state|Block count|Free blocks|Reserved block count|Block size|Inode count|Free inodes|Default mount options|Errors behavior'
echo "--- boot_a raw READ-ONLY identity (M2 image size = 27590656 B = 6736 x 4096)"
printf '%s\n' pmos | sudo -S -p '' dd if=/dev/sde11 bs=4096 count=6736 status=none 2>/dev/null | sha256sum
echo "--- boot_a trailing bytes check (read-only, first 4 MiB after image end: must be zero/AVB-free marker capture)"
printf '%s\n' pmos | sudo -S -p '' dd if=/dev/sde11 bs=4096 skip=6736 count=1024 status=none 2>/dev/null | od -An -tx1 -N64
echo "--- partition sizes (blocks 4096-byte)"
blockdev --getsize64 /dev/sde11 2>&1 || true
echo "--- no hidden Debian artifacts"
ls -la /var/lib/debian /var/lib/debian/staging 2>&1
ls -la /mnt/debian-host /outer /newroot 2>&1
echo "--- free space now (baseline before any owner action)"
df -B1 / ; df -i / ; stat -f -c 'bsize=%s blocks=%b free=%f avail=%a' /
echo "===== PREFLIGHT-2 END ====="
