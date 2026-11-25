#!/bin/sh
# READ-ONLY: prove the live phone was NOT modified by the offline preparation.
echo "utc=$(date -u)"
echo "boot_id=$(cat /proc/sys/kernel/random/boot_id)"
echo "uptime_s=$(awk '{print $1}' /proc/uptime)"
echo "kernel=$(uname -r)"
echo "--- helper target (must be ABSENT)"
if [ -e /usr/local/sbin/pstore-export-ro ]; then echo "PRESENT (unexpected)"; ls -l /usr/local/sbin/pstore-export-ro; else echo "ABSENT"; fi
if [ -e /usr/local/sbin ]; then stat -c '%A %U:%G %n' /usr/local/sbin; else echo "/usr/local/sbin ABSENT"; fi
echo "--- sudoers drop-in (must be absent/empty)"
ls -la /etc/sudoers.d 2>&1
echo "--- /etc/sudoers metadata (must be unchanged: 0440 root:root 503 bytes)"
stat -c '%A %U:%G %s %y %n' /etc/sudoers 2>&1
echo "--- sudo still password-only (expected failure, no policy installed)"
sudo -n true 2>&1 && echo "SUDO_NOPASSWD=yes (unexpected)" || echo "SUDO_NOPASSWD=no (expected)"
echo "--- credentials/keys not touched"
ls -l /home/pmos/.ssh 2>&1 | head -5
echo "DONE"
