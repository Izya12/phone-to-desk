#!/bin/bash
set -u
L=/opt/validator-independent/logs
echo "=== LAB-13 pre/post loops diff ==="
diff -u "$L/LAB-13.pre-loops" "$L/LAB-13.post-loops" | head -30
echo "=== LAB-13 log tail ==="; tail -30 "$L/LAB-13.log"
echo
echo "=== LAB-15 log (head+tail) ==="; head -40 "$L/LAB-15.log"; echo ...; tail -20 "$L/LAB-15.log"
echo
echo "=== LAB-15 loops diff ==="; diff -u "$L/LAB-15.pre-loops" "$L/LAB-15.post-loops" | head -30
echo
echo "=== LAB-10 log tail ==="; tail -40 "$L/LAB-10.log"; echo "--- injections:"; cat "$L/LAB-10.injections" 2>/dev/null
echo
echo "=== LAB-12 log tail ==="; tail -20 "$L/LAB-12.log"
echo
echo "=== RB-3 log tail + injections ==="; tail -25 "$L/RB-3.log"; echo "--- injections:"; cat "$L/RB-3.injections" 2>/dev/null || echo none
echo
echo "=== wrapper cleanup commands ==="
grep -nE 'umount|losetup|mount ' /mnt/c/AI/phone-to-desk/tools/debian-migration/storage/initramfs/init.debian | sed -n '1,80p'
