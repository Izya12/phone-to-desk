#!/bin/sh
# READ-ONLY: stream the world-readable logbookd database and old Xorg log.
echo "=== LOGBOOKD_DB_B64_BEGIN ==="
base64 /var/log/logbookd.db 2>/dev/null
echo "=== LOGBOOKD_DB_B64_END ==="
echo "=== XORG_OLD_BEGIN ==="
cat /var/log/Xorg.0.log.old 2>/dev/null
echo "=== XORG_OLD_END ==="
echo "=== DONE ==="
