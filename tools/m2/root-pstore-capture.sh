#!/bin/sh
# READ-ONLY root-side pstore/ramoops capture for the M2 controlled test.
#
# Run this ON THE PHONE through an interactive sudo, from the host:
#
#   type tools\m2\root-pstore-capture.sh | ssh -t -i .sshwork\id_ed25519 ^
#       -o StrictHostKeyChecking=yes -o UserKnownHostsFile=.sshwork\known_hosts.displayport ^
#       pmos@10.187.1.109 "sudo sh -s" > artifacts\m2-validation\pstore-before.txt
#
# It lists and reads the pstore backend and preserves existing records WITHOUT
# deleting or clearing them (reading a pstore file does not clear it). It writes
# nothing on the device.
set -u

echo "=== PSTORE / RAMOOPS CAPTURE (root) ==="
date -u
echo "boot_id=$(cat /proc/sys/kernel/random/boot_id)"
echo "uptime_s=$(awk '{print $1}' /proc/uptime)"
echo "uname=$(uname -r)"
echo "--- cmdline"
cat /proc/cmdline
echo
echo "--- pstore mount"
mount | grep -E 'pstore' || echo "pstore not mounted"
echo "--- /sys/fs/pstore listing"
ls -la /sys/fs/pstore 2>&1
echo "--- /sys/module/ramoops"
ls -l /sys/module/ramoops 2>&1 | head -20
for p in /sys/module/ramoops/parameters/*; do
  [ -e "$p" ] && echo "  $(basename "$p")=$(cat "$p" 2>/dev/null)"
done
echo "--- ramoops/pstore dmesg"
dmesg 2>/dev/null | grep -iE 'ramoops|pstore'
echo "--- reserved memory (DT)"
for f in /proc/device-tree/reserved-memory/ramoops@a9800000/*; do
  [ -r "$f" ] || continue
  echo "  $(basename "$f")=$(od -An -tx1 "$f" 2>/dev/null | tr -d ' \n' | head -c 80)"
done
echo
echo "--- pstore records (read-only; nothing is deleted)"
found=0
for f in /sys/fs/pstore/*; do
  [ -e "$f" ] || continue
  found=1
  echo "### $f"
  ls -l "$f" 2>&1
  sha256sum "$f" 2>&1
  echo "--- first 120 lines (NULs stripped) ---"
  tr -d '\000' < "$f" 2>/dev/null | head -120
  echo "--- last 40 lines ---"
  tr -d '\000' < "$f" 2>/dev/null | tail -40
done
[ "$found" -eq 0 ] && echo "(no pstore records present)"
echo
echo "=== END PSTORE CAPTURE ==="
