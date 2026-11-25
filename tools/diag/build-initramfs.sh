#!/bin/bash
# Build the GM1901 diagnostic initramfs (RAM only) inside the pmos-build container.
#
# Inputs:
#   /root/diag/rootfs   - minimal aarch64 apk rootfs with busybox-static + dropbear
#   /root/diag/src      - init, collect.sh, udhcpc.script, authorized_keys
# Output:
#   /root/diag/initramfs.gz  (newc cpio, gzip)
set -euo pipefail

R=/root/diag/rootfs
T=/root/diag/initramfs
SRC=/root/diag/src
BB=$R/bin/busybox.static

rm -rf "$T"
mkdir -p "$T"/{bin,sbin,etc/dropbear,lib,usr/bin,usr/sbin,usr/lib,proc,sys,dev,tmp,root/.ssh,var}
cp -f "$BB" "$T/bin/busybox"
chmod 755 "$T/bin/busybox"

# applet symlinks must be relative to the *booted* initramfs, not the build path
for a in $($BB --list); do
    ln -sf /bin/busybox "$T/bin/$a"
done
for a in mdev modprobe; do ln -sf /bin/busybox "$T/sbin/$a"; done

# --- shared libraries needed by dropbear ---
cp -f "$R/lib/libc.musl-aarch64.so.1" "$T/lib/"
ln -sf libc.musl-aarch64.so.1 "$T/lib/ld-musl-aarch64.so.1"
for f in libz.so.1 libz.so.1.4 libutmps.so.0.1 libutmps.so.0.1.3.4 \
         libskarnet.so.2.16 libskarnet.so.2.16.0.0; do
    [ -e "$R/usr/lib/$f" ] && cp -f "$R/usr/lib/$f" "$T/usr/lib/"
done
cp -f "$R/usr/sbin/dropbear" "$T/usr/sbin/dropbear"
chmod 755 "$T/usr/sbin/dropbear"

# --- identity files ---
cat > "$T/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/bin/sh
EOF
cat > "$T/etc/group" <<'EOF'
root:x:0:
EOF
cat > "$T/etc/shadow" <<'EOF'
root::0:0:99999:7:::
EOF
chmod 600 "$T/etc/shadow"
echo "gm1901-diag" > "$T/etc/hostname"
echo "nameserver 172.16.42.2" > "$T/etc/resolv.conf"

# --- ssh authorized key ---
if [ -s "$SRC/authorized_keys" ]; then
    cp -f "$SRC/authorized_keys" "$T/root/.ssh/authorized_keys"
    chmod 700 "$T/root/.ssh"; chmod 600 "$T/root/.ssh/authorized_keys"
    echo "authorized_keys: $(cat "$T/root/.ssh/authorized_keys")"
else
    echo "ERROR: no authorized_keys" >&2; exit 1
fi

# --- init / collector / dhcp hook ---
cp -f "$SRC/init" "$T/init"
cp -f "$SRC/collect.sh" "$T/bin/collect.sh"
cp -f "$SRC/udhcpc.script" "$T/bin/udhcpc.script"
chmod 755 "$T/init" "$T/bin/collect.sh" "$T/bin/udhcpc.script"

# --- shell syntax check with the target busybox (runs via binfmt) ---
$BB ash -n "$T/init"
$BB ash -n "$T/bin/collect.sh"
$BB ash -n "$T/bin/udhcpc.script"
echo "syntax checks OK"

# --- safety audit: dangerous tokens must not appear outside comments ---
AUDIT=$(grep -vE '^[[:space:]]*#' "$T/init" "$T/bin/collect.sh" "$T/bin/udhcpc.script" | \
        grep -nE 'fsck|blkid|swapon|mkswap|mkfs\.|mount -t (ext[0-9]|f2fs|btrfs|xfs)|/dev/block/|/dev/sd[a-z]|partprobe|tune2fs|e2fsck|nvme[0-9]|mmcblk[0-9]' || true)
if [ -n "$AUDIT" ]; then
    echo "AUDIT FAIL: suspicious non-comment references:" >&2
    echo "$AUDIT" >&2
    exit 1
fi
echo "safety audit OK: no fsck/swap/mkfs/block-device access outside comments"

# --- pack ---
cd "$T"
find . -print0 | cpio --null -o -H newc 2>/dev/null | gzip -9 > /root/diag/initramfs.gz
ls -l /root/diag/initramfs.gz
gzip -t /root/diag/initramfs.gz && echo "gzip integrity OK"
echo "entries: $(find . | wc -l)  unpacked size: $(du -sb . | cut -f1) bytes"
