#!/bin/bash
# Build the Wi-Fi-enabled variant (v2) of the GM1901 diagnostic initramfs.
#
# v2 changes vs the first Wi-Fi experiment:
#  * qcom_wcnss_pil is NOT loaded: there is no "qcom,wcnss-pil" node in the
#    SM8150/OnePlus device tree and no SM8150 driver uses that remote processor;
#    WLAN goes through ath10k_snoc + QMI/WLFW over QRTR (see the analysis in
#    docs/phase2-wifi-firmware.md).
#  * QRTR transport modules (qrtr, qrtr-smd) are shipped and loaded.
#  * the modem PAS chain is loaded first (mpss hosts the WLAN protection
#    domain on this platform); userspace PD services (rmtfs, pd-mapper,
#    tqftpserv) are NOT included in this RAM image and are documented as a
#    separate requirement for a full WLAN bring-up.
#
# Output: /root/diag-wifi-v2/initramfs.gz  (keep the v1 image untouched)
set -euo pipefail

SRC=/root/diag/initramfs
DST=/root/diag-wifi-v2/initramfs
FW=/root/firmware/bundle
MODSRC=/root/fwmods-tree/lib/modules/7.0.0-sm8150
KDIR=$DST/lib/modules/7.0.0-sm8150

rm -rf /root/diag-wifi-v2
mkdir -p /root/diag-wifi-v2
cp -a "$SRC" "$DST"

mkdir -p "$DST/lib/firmware"
cp -a "$FW"/. "$DST/lib/firmware/"
echo "firmware files: $(find "$DST/lib/firmware" -type f | wc -l)"

mkdir -p "$KDIR/kernel"
for m in \
  kernel/net/rfkill/rfkill.ko.zst \
  kernel/drivers/rpmsg/qcom_glink_smem.ko.zst \
  kernel/drivers/remoteproc/qcom_common.ko.zst \
  kernel/drivers/remoteproc/qcom_sysmon.ko.zst \
  kernel/drivers/remoteproc/qcom_q6v5.ko.zst \
  kernel/drivers/remoteproc/qcom_pil_info.ko.zst \
  kernel/drivers/remoteproc/qcom_q6v5_pas.ko.zst \
  kernel/net/qrtr/qrtr.ko.zst \
  kernel/net/qrtr/qrtr-smd.ko.zst \
  kernel/net/wireless/cfg80211.ko.zst \
  kernel/net/mac80211/mac80211.ko.zst \
  kernel/drivers/net/wireless/ath/ath.ko.zst \
  kernel/drivers/net/wireless/ath/ath10k/ath10k_core.ko.zst \
  kernel/drivers/net/wireless/ath/ath10k/ath10k_snoc.ko.zst ; do
    mkdir -p "$KDIR/$(dirname "$m")"
    cp -f "$MODSRC/$m" "$KDIR/$m"
done
cp -f "$MODSRC/modules.dep" "$KDIR/modules.dep"
cp -f "$MODSRC/modules.alias" "$KDIR/modules.alias" 2>/dev/null || true
cp -f "$MODSRC/modules.builtin" "$KDIR/modules.builtin" 2>/dev/null || true
echo "modules shipped: $(find "$KDIR/kernel" -name '*.ko.zst' | wc -l)"

cat > "$DST/bin/wifi-start.sh" <<'EOS'
#!/bin/busybox sh
# Wi-Fi bring-up chain for SM8150/WCN3990: remoteproc (mpss) -> QRTR ->
# WLAN protection domain -> ath10k_snoc. Userspace PD services are not part
# of this RAM image (documented separately).
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
BB=/bin/busybox
LOG=/tmp/collect/wifi.log
mkdir -p /tmp/collect
log() {
    UP=$($BB cat /proc/uptime 2>/dev/null); UP=${UP%%.*}
    $BB echo "[wifi ${UP:-?}] $*" | $BB tee -a $LOG
}
log "stage 1: romoteproc mpss via qcom_q6v5_pas (firmware qcom/sm8150/oneplus7/modem.mdt)"
$BB modprobe qcom_q6v5_pas >>$LOG 2>&1
sleep 2
$BB echo "remoteproc after mpss:" >>$LOG
for r in /sys/class/remoteproc/*; do [ -e "$r" ] || continue; $BB echo -n "$r name="; $BB cat "$r/name" 2>/dev/null; $BB echo -n " state="; $BB cat "$r/state" 2>/dev/null; done >>$LOG 2>&1

log "stage 2: QRTR transport"
$BB modprobe qrtr >>$LOG 2>&1
$BB modprobe qrtr-smd >>$LOG 2>&1
sleep 2
$BB echo "qrtr modules:" >>$LOG
$BB cat /proc/modules 2>/dev/null | $BB grep -E 'qrtr|qcom_glink|qcom_q6v5' >>$LOG 2>&1

log "stage 3: ath10k_snoc (WCN3990 WLAN, QMI WLFW over QRTR)"
$BB modprobe ath10k_snoc >>$LOG 2>&1
sleep 8
{
    $BB echo "=== dmesg (tail 160) ==="
    $BB dmesg | $BB tail -n 160
    $BB echo "=== remoteproc ==="
    for r in /sys/class/remoteproc/*; do [ -e "$r" ] || continue; $BB echo -n "$r name="; $BB cat "$r/name" 2>/dev/null; $BB echo -n " state="; $BB cat "$r/state" 2>/dev/null; done
    $BB echo "=== qrtr ==="
    $BB ls /sys/bus/qrtr 2>/dev/null || $BB echo "no qrtr sysfs bus"
    $BB cat /sys/kernel/debug/qrtr/* 2>/dev/null || true
    $BB echo "=== ieee80211 ==="
    $BB ls /sys/class/ieee80211 2>/dev/null || $BB echo "none"
    $BB echo "=== net ==="
    $BB ip addr show 2>/dev/null
} >>$LOG 2>&1
log "wifi bring-up attempt finished (RAM image: userspace PD services absent, expect partial result)"
EOS
chmod 755 "$DST/bin/wifi-start.sh"

python3 - "$DST/init" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
marker = "# PID 1 loop"
assert marker in s, "init loop marker not found"
block = '''# ------------------------------------------------------------- wifi bring-up
case "$CMDLINE" in
    *diag.wifi=1*) log "wifi bring-up requested"; /bin/wifi-start.sh & ;;
esac

'''
s = s.replace(marker, block + marker, 1)
open(p, "w").write(s)
print("init patched for diag.wifi=1")
PY

if [ -x /root/diag/initramfs/bin/busybox ]; then
    /root/diag/initramfs/bin/busybox ash -n "$DST/init"
    /root/diag/initramfs/bin/busybox ash -n "$DST/bin/wifi-start.sh"
    echo "syntax checks OK"
fi

cd "$DST"
find . -print0 | cpio --null -o -H newc 2>/dev/null | gzip -9 > /root/diag-wifi-v2/initramfs.gz
ls -l /root/diag-wifi-v2/initramfs.gz
gzip -t /root/diag-wifi-v2/initramfs.gz && echo "gzip integrity OK"
echo "entries: $(find . | wc -l)  unpacked: $(du -sb . | cut -f1) bytes"
