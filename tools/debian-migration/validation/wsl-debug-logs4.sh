#!/bin/bash
set -u
L=/opt/validator-independent/logs
echo "=== current loops ==="; losetup -a
echo; echo "=== RB-4 injections ==="; cat "$L/RB-4.injections" 2>/dev/null || echo none
echo "=== RB-4 log: detach lines ==="; grep -nE 'detach|INJECT|rollback' "$L/RB-4.log" | tail -20
echo; echo "=== RB-6 injections ==="; cat "$L/RB-6.injections" 2>/dev/null || echo none
echo "=== RB-6 log: detach lines ==="; grep -nE 'detach|INJECT|rollback' "$L/RB-6.log" | tail -20
echo; echo "=== LAB-13 log loops tail ==="; grep -E 'losetup -a|/dev/loop' "$L/LAB-13.log" | tail -10
