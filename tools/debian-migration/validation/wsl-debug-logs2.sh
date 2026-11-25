#!/bin/bash
set -u
L=/opt/validator-independent/logs
echo "=== LAB-10 full log ==="; cat "$L/LAB-10.log"
echo; echo "=== RB-4 log ==="; cat "$L/RB-4.log"; echo "injections:"; cat "$L/RB-4.injections" 2>/dev/null || echo none
echo; echo "=== RB-5 log tail ==="; tail -12 "$L/RB-5.log"; echo "injections:"; cat "$L/RB-5.injections" 2>/dev/null || echo none
echo; echo "=== LAB-12 full log ==="; cat "$L/LAB-12.log"
echo; echo "=== wrapper rollback section (lines 205-345) ==="; sed -n '205,345p' /mnt/c/AI/phone-to-desk/tools/debian-migration/storage/initramfs/init.debian
