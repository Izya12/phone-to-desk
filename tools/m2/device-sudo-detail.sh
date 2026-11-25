#!/bin/sh
# READ-ONLY: which sudo implementation is active, package ownership, docs.
echo "=== TIME ==="
date -u
echo "=== BINARIES ==="
for p in /usr/sbin/sudo /usr/bin/sudo /usr/sbin/sudo-rs /usr/bin/sudo-rs /usr/sbin/visudo /usr/bin/visudo /usr/bin/sudoedit; do
  if [ -e "$p" ]; then
    printf '%s -> %s  ' "$p" "$(readlink -f "$p" 2>/dev/null)"
    stat -c '%A %U:%G %s' "$p" 2>/dev/null
  else
    echo "ABSENT $p"
  fi
done
echo "=== command -v ==="
for c in sudo sudo-rs visudo su doas; do printf '%-8s %s\n' "$c" "$(command -v "$c" 2>/dev/null || echo MISSING)"; done
echo
echo "=== sudo -V (full) ==="
sudo -V 2>&1
echo
echo "=== sudo --version (if supported) ==="
sudo --version 2>&1 | head -10
echo
echo "=== PACKAGE OWNERSHIP ==="
for p in /usr/sbin/sudo /usr/sbin/visudo /usr/bin/sudo-rs /usr/sbin/sudo-rs; do
  [ -e "$p" ] && apk info -W "$p" 2>&1
done
echo "--- installed sudo-ish packages ---"
apk list -I 2>/dev/null | grep -iE '^sudo|sudo-rs|doas' 
echo "--- package file lists (sudo) ---"
apk info -L sudo 2>&1 | head -30
echo "--- package file lists (sudo-rs) ---"
apk info -L sudo-rs 2>&1 | head -40
echo
echo "=== SUDOERS FILE METADATA ==="
stat -c '%A %U:%G %s %n' /etc/sudoers /etc/sudoers.d 2>&1
echo "--- sudoers.d entries (dir is 0755) ---"
ls -la /etc/sudoers.d 2>&1
echo
echo "=== MAN PAGES / DOCS PRESENT ==="
ls /usr/share/man/man5/ 2>/dev/null | grep -i sudo
ls /usr/share/man/man8/ 2>/dev/null | grep -iE 'sudo|visudo'
ls /usr/share/doc/ 2>/dev/null | grep -iE 'sudo'
echo
echo "=== SUDOERS SUBSET HINTS FROM BINARY STRINGS (read-only) ==="
for b in /usr/sbin/sudo /usr/sbin/visudo; do
  [ -e "$b" ] || continue
  echo "--- $b"
  strings "$b" 2>/dev/null | grep -iE 'includedir|sudoers\.d|NOPASSWD|requiretty|noexec|secure_path|CMND|logfile|auth' | sort -u | head -40
done
echo
echo "=== POSSIBLE CONFIG SOURCES READABLE BY PMOS ==="
for f in /etc/sudoers.d/* /usr/share/doc/sudo* /usr/share/doc/sudo-rs*; do
  [ -e "$f" ] && { echo "--- $f"; ls -l "$f"; }
done
echo
echo "=== ROOT-ONLY DIAGNOSTIC TARGETS (supplement) ==="
for p in /sys/class/udc /sys/kernel/debug/usb /sys/kernel/debug/regulator /dev/mmcblk0 /dev/sda /sys/block/sda/device/health; do
  [ -e "$p" ] && printf '%-45s %s\n' "$p" "$(stat -c '%A %U:%G' "$p" 2>/dev/null)"
done
echo
echo "=== PSTORE / RAMOOPS ==="
ls -ld /sys/fs/pstore 2>&1
echo "=== DONE ==="
