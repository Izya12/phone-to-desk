#!/bin/sh
# deploy-0-preflight.sh — read-only gate before the single Wi-Fi bring-up experiment.
# Run as root on the phone. Touches nothing: no writes, no module loads, no services.
# Exit 0 = all preconditions satisfied; non-zero = STOP.
set -u

EXPECT_BOOT_SHA="8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b"
EXPECT_BOOT_BYTES=27566080
EXPECT_MODEL="OnePlus 7"
EXPECT_KERNEL="7.0.0-sm8150"

fail=0
ok()   { echo "OK    $*"; }
bad()  { echo "FAIL  $*"; fail=1; }
info() { echo "INFO  $*"; }

echo "=== 1. identity ==="
model=$(tr -d '\0' < /proc/device-tree/model)
[ "$model" = "$EXPECT_MODEL" ] && ok "model: $model" || bad "model: '$model' (expected '$EXPECT_MODEL')"
kernel=$(uname -r)
[ "$kernel" = "$EXPECT_KERNEL" ] && ok "kernel: $kernel" || bad "kernel: $kernel (expected $EXPECT_KERNEL)"
serial=$(tr ' ' '\n' < /proc/cmdline | sed -n 's/^androidboot.serialno=//p')
[ "$serial" = "37d5a1f7" ] && ok "serial: $serial" || bad "serial: '$serial' (expected 37d5a1f7)"

echo "=== 2. running boot image (BT fix v1) ==="
boot=$(readlink -f /dev/disk/by-partlabel/boot_a 2>/dev/null)
[ -n "$boot" ] || { bad "boot_a partlabel not resolved"; boot=/dev/sde11; }
sha=$(dd if="$boot" bs=1M count=27 2>/dev/null | head -c "$EXPECT_BOOT_BYTES" | sha256sum | cut -d' ' -f1)
[ "$sha" = "$EXPECT_BOOT_SHA" ] && ok "boot_a head SHA-256: $sha" || bad "boot_a head SHA-256: $sha (expected $EXPECT_BOOT_SHA)"

echo "=== 3. power ==="
# this image exposes the pack as /sys/class/power_supply/qcom-battery (not 'battery')
psd=""
for d in /sys/class/power_supply/*; do
  [ -e "$d/type" ] || continue
  [ "$(cat "$d/type" 2>/dev/null)" = "Battery" ] && { psd="$d"; break; }
done
[ -n "$psd" ] || psd=/sys/class/power_supply/qcom-battery
cap=$(cat "$psd/capacity" 2>/dev/null || echo "")
st=$(cat "$psd/status" 2>/dev/null || echo "")
temp=$(cat "$psd/temp" 2>/dev/null || echo "")
vnow=$(cat "$psd/voltage_now" 2>/dev/null || echo "")
info "battery($(basename "$psd")): ${cap}% status=${st} temp_raw=${temp} voltage_now=${vnow}"
[ -n "$cap" ] && [ "$cap" -ge 40 ] && ok "battery >= 40%" || bad "battery low or unreadable — charge before the experiment"

echo "=== 4. rollback assets on device ==="
for f in /home/pmos/boot_a-rollback.img /home/pmos/ufs-production-g3.img; do
  if [ -f "$f" ]; then ok "staged: $f ($(stat -c %s "$f") B)"; else info "not present: $f"; fi
done

echo "=== 5. USB management path (must survive) ==="
ip -br addr show usb0 2>/dev/null | grep -q '172.16.42.1' && ok "usb0 172.16.42.1 up" || bad "usb0 address missing"

echo "=== 6. firmware files ==="
check_sha() { # path expected
  if [ ! -f "$1" ]; then bad "missing $1"; return; fi
  s=$(sha256sum "$1" | cut -d' ' -f1)
  [ "$s" = "$2" ] && ok "$1" || bad "$1 sha=$s expected=$2"
}
check_sha /lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin  fd003f19cad4c70d20021d9af23091acfa39b747c1b21c992f33326a2c35d28f
check_sha /lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin fef6539e0127579536bc977be57a90d018b83f2931fedc3a8870fbe38d6c4127
check_sha /lib/firmware/qcom/sm8150/oneplus7/wlanmdsp.mbn c3c22b29388a4ddda9ab1de991d17f953d56ec38ee170c0190ff2ecc75e7c408
check_sha /lib/firmware/qcom/sm8150/oneplus7/modem.mdt    a7051126a3442be520609a3d138344a4de8cc9869b4821edf95bfb89bc38be4d

echo "=== 7. required modules present on disk ==="
kd=/lib/modules/$(uname -r)
for m in qcom_pd_mapper qcom_q6v5_pas ath10k_snoc qrtr; do
  if find "$kd" -name "$m.ko*" | grep -q .; then ok "module $m present"; else bad "module $m NOT found"; fi
done

echo "=== 8. current state (must be the expected starting point) ==="
rproc=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null || echo MISSING)
info "remoteproc0 state: $rproc"
[ "$rproc" = "offline" ] && ok "modem offline (clean start)" || bad "modem state '$rproc' — do not proceed; reboot first"
cat /sys/class/remoteproc/remoteproc0/name 2>/dev/null | grep -qx modem && ok "remoteproc0 is 'modem'" || bad "remoteproc0 is not the modem"
fw=$(cat /sys/class/remoteproc/remoteproc0/firmware 2>/dev/null || echo "")
[ "$fw" = "qcom/sm8150/oneplus7/modem.mdt" ] && ok "firmware-name: $fw" || bad "firmware-name '$fw'"
lsmod | grep -q '^qcom_pd_mapper' && bad "qcom_pd_mapper already loaded" || ok "qcom_pd_mapper not loaded"
pidof rmtfs >/dev/null 2>&1 && bad "rmtfs already running" || ok "rmtfs not running"
pidof tqftpserv >/dev/null 2>&1 && ok "tqftpserv running" || bad "tqftpserv NOT running (start it first, it is boot-time)"
lsmod | grep -q '^ath10k_snoc' && ok "ath10k_snoc loaded" || bad "ath10k_snoc not loaded"
if [ -L /sys/bus/platform/devices/18800000.wifi/driver ]; then
  ok "ath10k_snoc bound to 18800000.wifi"
else
  bad "ath10k_snoc not bound to 18800000.wifi"
fi
[ -e /sys/class/ieee80211/phy0 ] && bad "phy0 already exists — unexpected starting point" || ok "no phy0 yet (expected)"

echo "=== 9. Bluetooth baseline (must be recorded for after-comparison) ==="
if [ -d /sys/class/bluetooth/hci0 ]; then
  bda=$(timeout 8 bluetoothctl show 2>/dev/null | sed -n 's/^Controller \(..:..:..:..:..:..\).*/\1/p' | head -1)
  ok "hci0 present: ${bda:-address-not-reported}"
  timeout 8 bluetoothctl devices Connected 2>/dev/null | sed 's/^/INFO  connected: /'
else
  bad "hci0 missing — do not run the experiment until Bluetooth is back"
fi
ls -l /dev/uhid >/dev/null 2>&1 && ok "/dev/uhid present" || bad "/dev/uhid missing"
[ -f /etc/init.d/bluetooth ] && ok "BlueZ init script present" || info "no /etc/init.d/bluetooth"

echo "=== 10. protected NV partitions (read-only intent) ==="
for p in modemst1 modemst2 fsg fsc persist; do
  if [ -e /dev/disk/by-partlabel/$p ]; then ok "present: $p -> $(readlink -f /dev/disk/by-partlabel/$p)"; else bad "missing: $p"; fi
done
if grep -qE '/dev/(sd[a-z][0-9]+)' /proc/mounts; then :; fi
grep -qE 'modemst|/fsg|/fsc' /proc/mounts && bad "a protected NV partition is mounted" || ok "no protected NV partition mounted"

echo
if [ "$fail" -eq 0 ]; then
  echo "PREFLIGHT: PASS — ready for the authorized bring-up experiment."
else
  echo "PREFLIGHT: FAIL — do not proceed. Resolve the FAIL lines above."
fi
exit "$fail"
