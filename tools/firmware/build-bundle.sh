#!/bin/bash
# Assemble the installable firmware bundle from the staged files:
#   bundle/ath10k/WCN3990/hw1.0/{board-2.bin, firmware-5.bin}
#   bundle/qcom/sm8150/oneplus7/{modem.mdt, modem.bNN, modemu*.jsn, wlanmdsp.mbn}
# and write SHA256SUMS + manifest metadata.
# Usage: build-bundle.sh [work-dir]   (default /root/firmware)
set -euo pipefail

DIR="${1:-/root/firmware}"
cd "$DIR"
B=bundle
BDENCODER="${BDENCODER:-/root/qca-swiss-army-knife/tools/scripts/ath10k/ath10k-bdencoder}"

rm -rf "$B"
mkdir -p "$B/ath10k/WCN3990/hw1.0" "$B/qcom/sm8150/oneplus7"

# --- board-2.bin from the OOS 12 bdwlan.bin ---------------------------------
cat > bdencoder.json <<EOF
[
	{"names": ["bus=snoc,qmi-board-id=ff"], "data": "$DIR/extracted/oos12/bdwlan.bin"}
]
EOF
python3 "$BDENCODER" -c bdencoder.json -o "$B/ath10k/WCN3990/hw1.0/board-2.bin"
python3 "$BDENCODER" -i "$B/ath10k/WCN3990/hw1.0/board-2.bin"

# --- generic WCN3990 API descriptor (linux-firmware) ------------------------
if [ -f firmware-5.bin ]; then
    cp -f firmware-5.bin "$B/ath10k/WCN3990/hw1.0/firmware-5.bin"
else
    echo "fetching linux-firmware-ath10k from Alpine edge"
    rm -rf /tmp/fwroot && mkdir -p /tmp/fwroot
    APKSTATIC="${APKSTATIC:-/root/.local/var/pmbootstrap/apk.static}"
    "$APKSTATIC" --root /tmp/fwroot --arch aarch64 --initdb --no-progress --allow-untrusted \
        -X https://mirror.yandex.ru/mirrors/alpine/edge/main \
        -X https://mirror.yandex.ru/mirrors/alpine/edge/community \
        add linux-firmware-ath10k
    zstd -dq -f /tmp/fwroot/lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin.zst \
        -o "$B/ath10k/WCN3990/hw1.0/firmware-5.bin"
fi

# --- modem (OOS 11) + WLAN (OOS 12) into the qcom/oneplus7 tree ------------
D="$B/qcom/sm8150/oneplus7"
cp -f extracted/oos11/modem.mdt "$D/"
cp -f extracted/oos11/modem.b* "$D/"
cp -f extracted/oos11/modemr.jsn extracted/oos11/modemuw.jsn "$D/" 2>/dev/null || true
cp -f extracted/oos12/wlanmdsp.mbn "$D/"

# --- manifests --------------------------------------------------------------
mkdir -p meta
( cd "$B" && find . -type f -print0 | sort -z | xargs -0 sha256sum ) > meta/SHA256SUMS
"$BDENCODER" -i "$B/ath10k/WCN3990/hw1.0/board-2.bin" > meta/board-2.info 2>&1 || true
echo "== bundle files: $(find "$B" -type f | wc -l)"
echo "== bundle bytes: $(du -sb "$B" | cut -f1)"
cat meta/SHA256SUMS
