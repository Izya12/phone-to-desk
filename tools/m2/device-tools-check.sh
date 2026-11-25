#!/bin/sh
# READ-ONLY: verify tools the installer/helper rely on exist on the phone.
for t in su grep install cp chown chmod mkdir stat sha256sum base64 sort head cut id; do
    p=$(command -v "$t" 2>/dev/null)
    if [ -n "$p" ]; then printf '%-10s %s\n' "$t" "$p"; else printf '%-10s MISSING\n' "$t"; fi
done
echo "--- busybox applets present:"
for p in /bin/su /usr/sbin/su /bin/grep /usr/bin/grep /bin/sha256sum /bin/base64 /bin/sort /bin/head /bin/cut /bin/id /bin/cp /bin/chown /bin/chmod /bin/mkdir /bin/stat; do
    [ -e "$p" ] && printf '%s -> %s\n' "$p" "$(readlink "$p" 2>/dev/null)"
done
echo "--- install applet:"
/bin/busybox 2>/dev/null | grep -o '\binstall\b' | head -1 || true
echo "DONE"
