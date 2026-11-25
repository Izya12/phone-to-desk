#!/bin/bash
set -u
T=/opt/validator-independent/image
IMG="$T/debian-root1.img"
M="$T/mnt2"
mkdir -p "$M"
L=$(losetup -f --show --read-only "$IMG")
mount -o ro "$L" "$M"
echo "=== firmware dir (top entries) ==="
ls -la "$M/lib/firmware" | head -20
echo "--- files named *SUM* or *sha* ---"
find "$M/lib/firmware" -maxdepth 2 -iname '*sum*' -o -maxdepth 2 -iname '*sha*' 2>/dev/null | head -20
echo "--- count entries ---"; find "$M/lib/firmware" -maxdepth 1 -mindepth 1 | wc -l
echo
echo "=== autologin matches ==="
grep -rIlE 'autologin|--autologin|-a [a-z]+' "$M/etc/systemd/system" 2>/dev/null | head -20
echo "--- matching lines ---"
grep -rInE 'autologin|--autologin|-a [a-z]+' "$M/etc/systemd/system" 2>/dev/null | head -20
echo "--- getty dirs ---"
find "$M/etc/systemd/system" -maxdepth 2 -type d -name '*getty*' 2>/dev/null
echo "--- getty override files ---"
find "$M/etc/systemd/system" \( -path '*getty*' -o -path '*serial-getty*' \) -type f 2>/dev/null | head -20
echo "--- /proc cmdline-ish overrides in units ---"
grep -rIl 'agetty' "$M/etc/systemd/system" 2>/dev/null | head -10
umount "$M"; losetup -d "$L" 2>/dev/null
