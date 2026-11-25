#!/bin/sh
# sync-firmware.sh — transplant the verified /lib/firmware tree into a staged
# Debian rootfs.  RUN BY THE OPERATOR (root) DURING STAGING — never by an auditor
# and never on a live pmOS boot.  It only READS the pmOS tree and only WRITES
# inside the destination you pass.
#
# Why a whole-tree copy: the reference stack loads files from several directories
# that are easy to miss (WCN3990 board/firmware + wlanmdsp.mbn, QCA BlueTooth
# rampatch/NVM, the 30-file MPSS .mdt split image, regulatory.db).  Copying the
# exact 87 MiB verified tree removes any chance of a wrong Debian
# firmware-qcom-* / firmware-atheros version mismatch on the first boot.
#
# Reference numbers (observed 2026-11-22, read-only):
#   /lib/firmware                     : 83 files, 91,273,817 bytes (87.0 MiB)
#   actually-used subset              : 44 files, 81,968,342 bytes (78.2 MiB)
#     ath10k/WCN3990/hw1.0/*          (firmware-5.bin, board-2.bin, wlanmdsp.mbn)
#     qca/crbtfw21.tlv + crnv21.bin   (BlueTooth rampatch + NVM)
#     qcom/sm8150/oneplus7/*          (modem.mdt + modem.b00..b31 + *.jsn + wlanmdsp.mbn)
#     regulatory.db + regulatory.db.p7s
#   kernel supports zstd-compressed firmware:
#     CONFIG_FW_LOADER_COMPRESS=y/ZSTD=y/XZ=y
#   relative symlinks exist inside the tree -> MUST preserve them (cp -a).
#
# Usage:
#   sync-firmware.sh <debian-rootfs-mountpoint> [sha256-manifest]
# Example:
#   sudo ./sync-firmware.sh /mnt/debian-root \
#        /root/artifacts/debian-migration/services/firmware-all.sha256
#
# Verification without a manifest:
#   find /mnt/debian-root/lib/firmware -type f | wc -l        # expect 83
#   du -sb /mnt/debian-root/lib/firmware                      # expect 91273817
set -eu

SRC=${FIRMWARE_SRC:-/lib/firmware}
DEST_ROOT=${1:-}
MANIFEST=${2:-}

if [ -z "$DEST_ROOT" ]; then
    echo "usage: $0 <debian-rootfs-mountpoint> [sha256-manifest]" >&2
    exit 2
fi
if [ "$(id -u)" != "0" ]; then
    echo "ERROR: must run as root (copies into a root-owned staged rootfs)" >&2
    exit 1
fi
[ -d "$SRC" ] || { echo "ERROR: $SRC not found" >&2; exit 1; }
[ -d "$DEST_ROOT" ] || { echo "ERROR: destination $DEST_ROOT not found" >&2; exit 1; }

DEST="$DEST_ROOT/lib/firmware"
echo "== source : $SRC"
echo "== dest   : $DEST"
mkdir -p "$DEST"

# cp -a preserves the relative symlinks and modes; no network, no package manager.
echo "== copying (this is ~87 MiB) ..."
cp -a "$SRC/." "$DEST/"

files=$(find "$DEST" -type f | wc -l)
bytes=$(find "$DEST" -type f -printf '%s\n' 2>/dev/null | awk '{s+=$1} END {print s+0}')
echo "== copied : $files files, $bytes bytes"
echo "   expected reference: 83 files, 91273817 bytes"

if [ -n "$MANIFEST" ]; then
    [ -f "$MANIFEST" ] || { echo "ERROR: manifest $MANIFEST not found" >&2; exit 1; }
    echo "== verifying sha256 against $MANIFEST"
    ( cd "$DEST" && sha256sum -c "$MANIFEST" ) || {
        echo "ERROR: firmware verification FAILED — do not boot this rootfs" >&2
        exit 1
    }
    echo "== sha256 verification OK"
else
    echo "== no manifest given; verify manually (see header) before first boot"
fi

cat <<'EOF'
== next steps in the staged rootfs
   1. This script copies firmware ONLY.  Do NOT copy /lib/modules from pmOS with
      it: the module tree and depmod are a separate migration step.
   2. Check ownership: every file must be root:root, mode 0644 (cp -a preserves
      the reference modes; observed reference is root:root 0644).
   3. Do not install a Debian kernel or firmware package that could overwrite
      this tree afterwards.
EOF
