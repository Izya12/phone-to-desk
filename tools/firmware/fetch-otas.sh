#!/bin/bash
# Fetch the two official OxygenOS OTA packages needed for the GM1901 Wi-Fi
# firmware bundle. Run inside the pmos-build container (network + volume).
# Usage: fetch-otas.sh [target-dir]   (default /root/firmware)
set -euo pipefail

DIR="${1:-/root/firmware}"
mkdir -p "$DIR"
cd "$DIR"

U11='https://otafsg-cost-az.coloros.com/OnePlus7/OnePlus7Oxygen_14.P.44_GLO_0440_2205261923/patch/amazone2/GLO/OnePlus7Oxygen/OnePlus7Oxygen_14.P.44_GLO_0440_2205261923/OnePlus7Oxygen_14.P.44_OTA_0440_all_2205261923_742274f6d32.zip'
U12='https://gauss-otacostmanual-sg.allawnofs.com/remove-0ae35d7f2f587b69a6adb0b044b0318f/ota/23/03/28/1223d12a-94ea-459b-999b-4622fd609cfa.zip'
UA11='Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36'
UA12='okhttp/4.9.0'

command -v curl >/dev/null || { apt-get update -qq && apt-get install -y -qq curl; }

fetch() { # name url ua
    local out="$1" url="$2" ua="$3"
    echo "== $out"
    curl -sS -L -A "$ua" --retry 5 --retry-delay 5 -C - -o "$out" "$url"
    ls -l "$out"
}

fetch oos11.zip "$U11" "$UA11"
fetch oos12.zip "$U12" "$UA12"

echo "== identity checks"
MD5_11=$(md5sum oos11.zip | cut -d' ' -f1)
echo "oos11 md5=$MD5_11 (expected b70021de9df60bb4ad7c6c3c98b28706)"
[ "$MD5_11" = "b70021de9df60bb4ad7c6c3c98b28706" ] || { echo "MISMATCH oos11" >&2; exit 1; }
echo "oos12 sha256=$(sha256sum oos12.zip | cut -d' ' -f1)"
echo "expected sha256 2fb698275741d0e9edff3c13ac28069637bffc8c42b40f262eab33cc631be3df"
echo "== download OK"
