#!/bin/bash
# Extract the `modem` partitions from the two OTA packages and stage the raw
# firmware files. Run inside the pmos-build container (needs loop mounts).
# Usage: extract-bundle.sh [work-dir]   (default /root/firmware)
set -euo pipefail

DIR="${1:-/root/firmware}"
cd "$DIR"
PORT_EXTRACT="${PORT_EXTRACT:-/root/port/tools/payload_extract.py}"
[ -f "$PORT_EXTRACT" ] || { echo "missing $PORT_EXTRACT (port checkout)" >&2; exit 1; }

rm -rf out11 out12 extracted
mkdir -p out11 out12 extracted/oos11 extracted/oos12

echo "== extract modem from oos11.zip"
python3 "$PORT_EXTRACT" oos11.zip out11 modem
echo "== extract modem from oos12.zip"
python3 "$PORT_EXTRACT" oos12.zip out12 modem

for tag in 11 12; do
    IMG="out$tag/modem.img"
    MNT="/mnt/fw$tag"
    mkdir -p "$MNT"
    umount "$MNT" 2>/dev/null || true
    mount -o loop,ro -t vfat "$IMG" "$MNT" || mount -o loop,ro "$IMG" "$MNT"
    D="$MNT/image"
    echo "== OOS$tag modem image: $IMG"
    ls -l "$D/modem.mdt" "$D/wlanmdsp.mbn" "$D/bdwlan.bin" 2>/dev/null || true
    if [ "$tag" = "11" ]; then
        cp -f "$D/modem.mdt" extracted/oos11/
        cp -f "$D"/modem.b* extracted/oos11/
        cp -f "$D"/*.jsn extracted/oos11/ 2>/dev/null || true
        cp -f "$D/bdwlan.bin" extracted/oos11/bdwlan-oos11.bin
        cp -f "$D/wlanmdsp.mbn" extracted/oos11/ 2>/dev/null || true
        echo "-- OOS11 segment count: $(find "$D" -maxdepth 1 -name 'modem.b[0-9][0-9]' | wc -l)"
        echo "-- OOS11 segment bytes: $(find "$D" -maxdepth 1 -name 'modem.b[0-9][0-9]' -printf '%s\n' | awk '{s+=$1} END {print s}')"
        echo "-- mpss_mem size (DTS): 157286400 (0x9600000)"
    else
        cp -f "$D/wlanmdsp.mbn" extracted/oos12/
        cp -f "$D/bdwlan.bin" extracted/oos12/
        cp -f "$D/modem.mdt" extracted/oos12/
        cp -f "$D"/modem.b* extracted/oos12/
        cp -f "$D"/*.jsn extracted/oos12/ 2>/dev/null || true
    fi
    umount "$MNT"
done

echo "== hashes of staged files"
for d in extracted/oos11 extracted/oos12; do
    echo "-- $d"
    ( cd "$d" && sha256sum modem.mdt wlanmdsp.mbn bdwlan*.bin 2>/dev/null )
done

echo "== modem version strings"
for f in extracted/oos11/wlanmdsp.mbn extracted/oos12/wlanmdsp.mbn; do
    [ -f "$f" ] && { echo "-- $f"; strings "$f" | grep -m1 'QC_IMAGE_VERSION_STRING'; }
done
