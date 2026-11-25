#!/bin/bash
set -u
SRC=/opt/validator-independent
DST=/mnt/c/AI/phone-to-desk/artifacts/debian-migration/validation/wsl-final-evidence
mkdir -p "$DST"
cp -a "$SRC/runtime-results.tsv" "$SRC/runtime.log" "$SRC/safe-loops-pre.txt" "$SRC/safe-loops-post.txt" \
      "$SRC/safe-mounts-pre.txt" "$SRC/safe-mounts-post.txt" "$SRC/foreign-pin.txt" "$DST/" 2>/dev/null || true
mkdir -p "$DST/logs"; cp -a "$SRC/logs"/. "$DST/logs/" 2>/dev/null || true
echo "copied runtime evidence:"
ls -la "$DST" | head -20
wc -l "$DST/runtime-results.tsv" 2>/dev/null
