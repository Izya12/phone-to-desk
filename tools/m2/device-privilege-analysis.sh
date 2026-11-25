#!/bin/sh
# READ-ONLY privilege/tooling analysis for the restricted-sudo proposal.
# Writes nothing.
echo "=== TIME ==="
date -u
echo "boot_id=$(cat /proc/sys/kernel/random/boot_id)"
echo "kernel=$(uname -r)"
echo
echo "=== IDENTITY / GROUPS ==="
id
echo "groups: $(id -Gn 2>/dev/null)"
echo
echo "=== SUDO PACKAGE / VERSION / PATHS ==="
command -v sudo || echo "sudo: not found"
command -v visudo || echo "visudo: not found"
sudo -V 2>&1 | head -40
echo
echo "=== SUDOERS PATHS AND PERMISSIONS (metadata only) ==="
for p in /etc/sudoers /etc/sudoers.d /etc/sudo.conf /etc/pam.d/sudo; do
  if [ -e "$p" ]; then
    stat -c '%A %U:%G %s %n' "$p" 2>/dev/null || ls -ld "$p"
  else
    echo "ABSENT $p"
  fi
done
echo "--- /etc/sudoers.d listing attempt ---"
ls -la /etc/sudoers.d 2>&1
echo "--- /etc/sudoers read attempt (expected denied) ---"
head -5 /etc/sudoers 2>&1
echo "--- /etc/sudo.conf read attempt ---"
cat /etc/sudo.conf 2>&1 | head -20
echo
echo "=== APK PACKAGE INFO ==="
apk info sudo 2>&1 | head -20
echo "---"
apk list -I sudo 2>&1 | head -5
echo
echo "=== TARGET DIRECTORIES FOR HELPER (metadata only) ==="
for d in /usr /usr/local /usr/local/sbin /usr/local/bin /usr/sbin /sbin /tmp; do
  if [ -e "$d" ]; then stat -c '%A %U:%G %n' "$d" 2>/dev/null || ls -ld "$d"; else echo "ABSENT $d"; fi
done
echo "rootfs mount: $(mount | grep -E ' on / ' )"
echo
echo "=== TOOL PATHS AVAILABLE TO A ROOT-OWNED SHELL SCRIPT ==="
for t in sh base64 sha256sum wc stat cat date uname id sort sed tr head ls; do
  printf '%-10s %s\n' "$t" "$(command -v "$t" 2>/dev/null || echo MISSING)"
done
echo "--- /bin vs /usr/bin for key tools ---"
for p in /bin/sh /bin/base64 /usr/bin/base64 /bin/sha256sum /usr/bin/sha256sum /bin/wc /usr/bin/wc /bin/stat /usr/bin/stat /bin/cat /usr/bin/cat /bin/date /usr/bin/date /bin/uname /usr/bin/uname /bin/sort /usr/bin/sort; do
  [ -e "$p" ] && printf '%s -> %s\n' "$p" "$(readlink "$p" 2>/dev/null)"
done
echo
echo "=== ROOT-ONLY RECURRING DIAGNOSTIC TARGETS: readability as pmos ==="
for p in /sys/fs/pstore /var/log/dmesg /sys/kernel/debug /sys/kernel/tracing /sys/kernel/debug/dri/0 /dev/sde11 /dev/disk/by-partlabel/boot_a /dev/kmsg /proc/kmsg /dev/i2c-0 /dev/dri/card0 /dev/watchdog0 /sys/class/power_supply/qcom-battery/voltage_now; do
  if [ -e "$p" ]; then
    perm=$(stat -c '%A %U:%G' "$p" 2>/dev/null)
    if [ -r "$p" ]; then rd="readable"; else rd="NOT-readable"; fi
    printf '%-52s %-18s %s\n' "$p" "$perm" "$rd"
  else
    printf '%-52s ABSENT\n' "$p"
  fi
done
echo "--- pstore dir listing (expected denied) ---"
ls -la /sys/fs/pstore 2>&1
echo "--- /var/log/dmesg read attempt ---"
head -1 /var/log/dmesg 2>&1
echo "--- debugfs read attempt ---"
ls /sys/kernel/debug 2>&1 | head -3
echo
echo "=== SUDOERS SYNTAX CHECKER ==="
visudo -c 2>&1 | head -10
echo
echo "=== KERNEL/PSTORE STATE (unprivileged) ==="
dmesg | grep -iE 'ramoops|pstore' 
ls -ld /sys/fs/pstore
echo
echo "=== DONE ==="
