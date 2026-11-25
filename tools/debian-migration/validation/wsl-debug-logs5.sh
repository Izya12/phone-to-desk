#!/bin/bash
set -u
L=/opt/validator-independent/logs
for id in RB-3 RB-4 RB-5 RB-6; do
    echo "=== $id injections ==="; cat "$L/$id.injections" 2>/dev/null || echo none
    echo "--- $id log grep INJECT/rollback/hand ---"; grep -nE 'INJECT|ROLLBACK|rollback|refus|FATAL' "$L/$id.log" | tail -12
    echo
done
echo "=== loops now ==="; losetup -a
echo "=== mounts under lab/outer/newroot ==="; grep -E ' /opt/validator| /outer | /newroot ' /proc/mounts || echo none
echo "=== SAFE-3a source line in script ==="; grep -n 'SAFE-3a' -B4 -A2 /mnt/c/AI/phone-to-desk/tools/debian-migration/validation/wsl-runtime-independent.sh
