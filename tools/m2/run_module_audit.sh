#!/bin/bash
# Decompress and audit every M2 kernel module (run inside pmos-build container).
# Usage: docker run --rm -v <workspace>:/work pmos-build:2026-11-20 bash /work/tools/m2/run_module_audit.sh
set -euo pipefail
WORK=${WORK:-/work}
ARCHIVE="$WORK/build/m2-dp2p/modules-7.0.0-sm8150-panel.tar.zst"
OUT="$WORK/artifacts/m2-preflight/module-elf-audit.txt"
REL=7.0.0-sm8150-panel

rm -rf /tmp/mods
mkdir -p /tmp/mods
tar --zstd -xf "$ARCHIVE" -C /tmp/mods
cd "/tmp/mods/lib/modules/$REL"

n_zst=$(find . -name '*.ko.zst' | wc -l)
find . -name '*.ko.zst' -print0 | while IFS= read -r -d '' f; do
    zstd -q -dc "$f" > "${f%.zst}"
done
n_ko=$(find . -name '*.ko' | wc -l)

{
    echo "=== M2 MODULE DECOMPRESSION ==="
    echo "archive          : $ARCHIVE"
    echo "release          : $REL"
    echo "ko.zst count     : $n_zst"
    echo "decompressed .ko : $n_ko"
    if [ "$n_zst" -ne "$n_ko" ]; then echo "MISMATCH: not every module decompressed"; exit 1; fi
    echo
    python3 "$WORK/tools/m2/module_elf_audit.py" .
} > "$OUT" 2>&1
rc=$?
echo "module audit rc=$rc -> $OUT"
tail -n 6 "$OUT"
exit $rc
