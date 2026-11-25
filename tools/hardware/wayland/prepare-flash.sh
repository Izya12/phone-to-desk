#!/bin/sh
# GM1901: pre-flash preparation (run as root).
#
#   1. Dump the live boot_a partition into the pmos home directory so the
#      current image can be restored. The local build tree does NOT contain a
#      copy of the image that is actually on boot_a (its prefix hash differs
#      from boot-m2-dp2p.img), so this dump is the only rollback source.
#      The path is persistent on purpose: /tmp is tmpfs and a reboot wiped the
#      first attempt on 2026-11-25.
#   2. Make sure /usr/bin/Xwayland exists, because sway and the Sxmo session
#      look for the binary at that exact path.
#
# Nothing is written to any partition here.
set -e

BACKUP=/home/pmos/boot_a-backup.img

echo ">>> dumping boot_a to $BACKUP"
dd if=/dev/disk/by-partlabel/boot_a of="$BACKUP" bs=4M
chmod 644 "$BACKUP"
sha256sum "$BACKUP"
ls -l "$BACKUP"

echo ">>> boot_a is the running slot"
cat /proc/cmdline | tr ' ' '\n' | grep -E 'slot_suffix' || true

echo ">>> Xwayland path for sway and Sxmo"
[ -e /usr/bin/Xwayland ] || ln -s /usr/sbin/Xwayland /usr/bin/Xwayland
ls -l /usr/bin/Xwayland

echo ">>> disk"
df -h / | tail -1
echo "DONE"
