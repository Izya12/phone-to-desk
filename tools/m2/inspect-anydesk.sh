#!/bin/sh
# Inspect the AnyDesk arm64 tarball inside an arm64 container (offline analysis).
set -u
WORK=${WORK:-/work}
OUT="$WORK/artifacts/m2-preflight/anydesk-inspect"
mkdir -p "$OUT"
apk add --no-cache curl tar file binutils >/dev/null 2>&1
cd /tmp
if [ ! -f ad.tar.gz ]; then
    curl -fsSL -o ad.tar.gz https://download.anydesk.com/rpi/anydesk-8.1.1-arm64.tar.gz || { echo DOWNLOAD_FAIL; exit 1; }
fi
echo "tarball: $(ls -l ad.tar.gz | awk '{print $5}') bytes sha256=$(sha256sum ad.tar.gz | cut -d' ' -f1)"
rm -rf ad; mkdir ad; tar xzf ad.tar.gz -C ad
BIN=$(find ad -maxdepth 2 -type f -name anydesk | head -1)
echo "binary: $BIN"
file "$BIN"
echo "--- NEEDED libs"
readelf -d "$BIN" 2>/dev/null | grep -E 'NEEDED|RPATH|RUNPATH'
echo "--- INTERP"
readelf -l "$BIN" 2>/dev/null | grep -A1 INTERP
echo "--- GLIBC symbol versions"
strings "$BIN" | grep -E '^GLIBC_[0-9]' | sort -u | tail -8
echo "--- bundled files"
find ad -maxdepth 3 -type f | sort | head -40
echo "--- install.sh head"
head -40 ad/anydesk-8.1.1/install.sh 2>/dev/null
echo "--- try running --version (no X needed)"
"$BIN" --version 2>&1 | head -10
echo "rc=$?"
echo "--- try with gcompat installed"
apk add --no-cache gcompat >/dev/null 2>&1
"$BIN" --version 2>&1 | head -10
echo "rc_with_gcompat=$?"
echo "DONE"
