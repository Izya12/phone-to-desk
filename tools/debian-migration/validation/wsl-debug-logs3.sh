#!/bin/bash
set -u
L=/opt/validator-independent/logs
echo "=== LAB-12 log tail ==="; tail -20 "$L/LAB-12.log"
echo; echo "=== RB-4 log tail ==="; tail -25 "$L/RB-4.log"; echo "injections:"; cat "$L/RB-4.injections" 2>/dev/null || echo none
echo; echo "=== current loops/mounts ==="; losetup -a; echo '---'; grep -E ' /opt/validator| /outer | /newroot ' /proc/mounts || true
