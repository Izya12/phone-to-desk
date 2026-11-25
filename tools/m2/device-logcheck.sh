#!/bin/sh
# READ-ONLY: locate persistent log material that might contain pre-freeze records.
echo "=== /var/log ==="
ls -la /var/log 2>&1
echo "=== /var/log subdirs ==="
find /var/log -maxdepth 2 -type f 2>/dev/null | head -40
echo "=== logbookd.db ==="
ls -l /var/log/logbookd.db 2>&1
md5sum /var/log/logbookd.db 2>&1
echo "=== logbookd service ==="
rc-service logbookd status 2>&1 | head -5
echo "=== logbookd config ==="
cat /etc/logbookd.conf 2>/dev/null | head -40
cat /etc/conf.d/logbookd 2>/dev/null | head -20
echo "=== spool ==="
ls -la /var/spool 2>/dev/null
echo "=== disk free (root) ==="
df -h / 2>/dev/null
echo "=== dmesg_restrict / kptr ==="
cat /proc/sys/kernel/dmesg_restrict 2>/dev/null
cat /proc/sys/kernel/kptr_restrict 2>/dev/null
echo "=== DONE ==="
