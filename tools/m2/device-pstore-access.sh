#!/bin/sh
# READ-ONLY evidence: privileged-access / pstore availability at GATE A time.
# Writes nothing on the device.
echo "=== UTC ==="
date -u
echo "boot_id=$(cat /proc/sys/kernel/random/boot_id)"
echo "kernel=$(uname -r)"
echo "uptime_s=$(awk '{print $1}' /proc/uptime)"
echo "=== whoami / groups ==="
id
echo "=== pstore mount + permissions ==="
mount | grep pstore
ls -ld /sys/fs/pstore
ls -la /sys/fs/pstore 2>&1
echo "=== ramoops (unprivileged view) ==="
dmesg | grep -iE 'ramoops|pstore'
for f in /proc/device-tree/reserved-memory/ramoops@a9800000/*; do
  [ -r "$f" ] || continue
  echo "  $(basename "$f")=$(od -An -tx1 "$f" 2>/dev/null | tr -d ' \n' | head -c 80)"
done
echo "=== privileged access probes (non-interactive only; never prompted) ==="
sudo -n true 2>&1 && echo "SUDO_NOPASSWD=yes" || echo "SUDO_NOPASSWD=no"
sudo -n -l 2>&1 | head -5
command -v doas 2>/dev/null || echo "doas=absent"
command -v pkexec 2>/dev/null || echo "pkexec=absent"
ls -l /dev/kmsg 2>&1
echo "=== /dev/kmsg readable? ==="
head -c 1 /dev/kmsg >/dev/null 2>&1 && echo "kmsg_readable=yes" || echo "kmsg_readable=no"
echo "=== DONE ==="
