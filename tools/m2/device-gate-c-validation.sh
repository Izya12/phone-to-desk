#!/bin/sh
# READ-ONLY GATE-C validation after the first M2 boot.
echo "=== TIME / BOOT ==="
date -u
echo "boot_id=$(cat /proc/sys/kernel/random/boot_id)"
echo "uptime_s=$(awk '{print $1}' /proc/uptime)"
echo "hostname=$(hostname)"
uname -a
echo "cmdline=$(cat /proc/cmdline)"
echo "slot=$(tr ' ' '\n' < /proc/cmdline | grep slot_suffix | cut -d= -f2)"
echo "serial=$(tr ' ' '\n' < /proc/cmdline | grep androidboot.serialno | cut -d= -f2)"
echo "startupmode=$(tr ' ' '\n' < /proc/cmdline | grep startupmode | cut -d= -f2)"
echo
echo "=== ROOTFS / MOUNTS ==="
mount | grep -E ' on / |loop0|boot' 
df -h / /boot 2>/dev/null | head -6
echo "--- loop devices"
losetup -a 2>/dev/null | head -5
echo "--- fstab"
cat /etc/fstab 2>/dev/null | head -10
echo
echo "=== KERNEL / MODULES MATCH ==="
echo "running kernel: $(uname -r)"
echo "modules dirs:"; ls -1 /lib/modules/ 2>/dev/null
echo "module count in running tree: $(find /lib/modules/$(uname -r) -name '*.ko.zst' 2>/dev/null | wc -l)"
echo "module count total: $(find /lib/modules -name '*.ko.zst' 2>/dev/null | wc -l)"
echo "vermagic sample:"; for m in $(find /lib/modules/$(uname -r) -name '*.ko.zst' 2>/dev/null | head -2); do
  zstd -dc "$m" 2>/dev/null | strings | grep -m1 '^vermagic=' || echo "  (cannot decompress $m)"
done
echo "loaded modules: $(lsmod 2>/dev/null | tail -n +2 | wc -l)"
echo "lsmod sample:"; lsmod 2>/dev/null | head -8
echo
echo "=== PSTORE / RAMOOPS ==="
dmesg | grep -iE 'ramoops|pstore' | head -6
echo "--- helper presence (installed 15:41)"; ls -l /usr/local/sbin/pstore-export-ro 2>&1
echo "--- pstore capture via helper (read-only)"; sudo -n /usr/local/sbin/pstore-export-ro 2>/dev/null | head -8
echo
echo "=== DMESG: ERRORS / PANIC / DISPLAY ==="
echo "--- panic/oops/warn summary"
dmesg | grep -icE 'kernel panic|oops|BUG:|WARNING:|call trace'
dmesg | grep -iE 'kernel panic|oops|BUG:|WARNING:|call trace' | head -10
echo "--- UFS"
dmesg | grep -iE 'ufshcd|ufs.*gear|hs-gear|limit-hs' | head -8
echo "--- DPU/DSI/DP"
dmesg | grep -iE 'dpu|dsi|displayport|dp_|msm_drm|panel' | head -14
echo "--- SMMU / IOMMU faults"
dmesg | grep -icE 'smmu|iommu.*fault|context bank'
dmesg | grep -iE 'smmu|iommu.*fault|context bank' | head -6
echo "--- Bluetooth / WLAN / MPSS"
dmesg | grep -iE 'bluetooth|hci0|wcn3990|wlan|wifi|qmi|mss|mpss|remoteproc' | head -14
echo "--- USB / gadget / typec"
dmesg | grep -iE 'dwc3|gadget|configfs|ncm|typec|ucsi|usb.*role' | head -14
echo
echo "=== NETWORK (Wi-Fi / USB) ==="
ip -4 addr show 2>/dev/null | grep -E 'inet |^[0-9]+:'
echo "--- routes"; ip route 2>/dev/null | head -8
echo "--- wlan link"; iw dev 2>/dev/null | grep -E 'Interface|ssid|type' | head -8
echo "--- NetworkManager"; nmcli -t -f DEVICE,STATE,CONNECTION device 2>/dev/null | head -8
echo "--- wpa"; ps aux 2>/dev/null | grep -E 'wpa_supplicant|NetworkManager' | grep -v grep | head -4
echo
echo "=== BLUETOOTH ==="
rfkill list 2>/dev/null | head -8
hciconfig -a 2>/dev/null | head -12 || echo "(hciconfig absent)"
ps aux 2>/dev/null | grep -E 'bluetoothd|bluez' | grep -v grep | head -4
echo
echo "=== TYPE-C / DISPLAY STATE ==="
for f in /sys/class/drm/*/status; do echo "$(basename $(dirname $f)): $(cat $f 2>/dev/null)"; done
echo "--- typec ports"
for p in /sys/class/typec/port*; do [ -e "$p" ] || continue; echo "$p: data_role=$(cat $p/data_role 2>/dev/null) power_role=$(cat $p/power_role 2>/dev/null)"; done
echo "--- DSI DPMS"
cat /sys/class/drm/card0-DSI-1/dpms 2>/dev/null
echo "--- panel backlight"; ls /sys/class/backlight 2>/dev/null; cat /sys/class/backlight/*/brightness 2>/dev/null | head -3
echo
echo "=== POWER / THERMAL ==="
echo "capacity=$(cat /sys/class/power_supply/qcom-battery/capacity 2>/dev/null)"
echo "batt_status=$(cat /sys/class/power_supply/qcom-battery/status 2>/dev/null)"
echo "batt_uv=$(cat /sys/class/power_supply/qcom-battery/voltage_now 2>/dev/null)"
echo "batt_temp=$(cat /sys/class/power_supply/qcom-battery/temp 2>/dev/null)"
echo "charger_online=$(cat /sys/class/power_supply/pm8150b-charger/online 2>/dev/null)"
echo "charger_status=$(cat /sys/class/power_supply/pm8150b-charger/status 2>/dev/null)"
echo "cpu_temp_max=$(cat /sys/class/thermal/thermal_zone*/temp 2>/dev/null | sort -n | tail -1)"
echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"
echo
echo "=== SERVICES / SESSION ==="
rc-status 2>/dev/null | head -30
echo "--- sshd/desktop"
ps aux 2>/dev/null | grep -E 'sshd|Xorg|xfce|lightdm|greetd' | grep -v grep | head -10
echo "--- logind sessions"; loginctl list-sessions 2>/dev/null | head -5
echo
echo "=== PROTECTED CONFIG ==="
sha256sum /etc/deviceinfo 2>/dev/null
grep -E 'flash_kernel_on_update|deviceinfo_' /etc/deviceinfo 2>/dev/null | head -5
echo "boot partition files:"; ls -l /boot 2>/dev/null | head -10
echo "DONE"
