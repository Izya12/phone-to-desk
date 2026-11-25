#!/bin/sh
# final-evidence.sh — post-validation snapshot for the artifacts directory (read-only).
set -u
echo __ID__
uname -r; cat /proc/device-tree/model; echo
cat /proc/uptime
echo __RPROC__
echo "state=$(cat /sys/class/remoteproc/remoteproc0/state)"
echo "fw=$(cat /sys/class/remoteproc/remoteproc0/firmware)"
lsmod | grep -E 'qcom_pd_mapper|qcom_q6v5_pas|ath10k_snoc|mac80211|cfg80211|qrtr' | awk '{print $1, $3}'
echo __AUX__
readlink -f /sys/bus/auxiliary/devices/qcom_common.pd-mapper.0/driver 2>/dev/null
echo __NET__
ip -br addr
ip route
echo __NM__
timeout 20 nmcli -t -f NAME,UUID,TYPE,DEVICE connection show 2>/dev/null
echo '--- profiles ---'
for f in /etc/NetworkManager/system-connections/*; do
  [ -f "$f" ] || continue
  echo "== $(basename "$f")"
  grep -E '^(ssid|key-mgmt|autoconnect|autoconnect-priority|cloned-mac-address|powersave)=' "$f" 2>/dev/null
  ls -l "$f"
done
echo __WLAN__
cat /sys/class/net/wlan0/operstate
for s in tx_bytes rx_bytes tx_errors rx_errors tx_dropped rx_dropped; do
  printf '%s=%s ' "$s" "$(cat /sys/class/net/wlan0/statistics/$s)"
done; echo
echo __BT__
timeout 12 bluetoothctl devices Connected 2>/dev/null
timeout 10 hciconfig -a 2>/dev/null | sed -n 1,6p
echo __TEMP__
for z in /sys/class/thermal/thermal_zone0/temp /sys/class/thermal/thermal_zone1/temp /sys/class/power_supply/qcom-battery/capacity /sys/class/power_supply/qcom-battery/temp; do
  printf '%s=%s ' "$(basename "$z")" "$(cat "$z" 2>/dev/null)"
done; echo
echo __ATH_SUMMARY__
dmesg | grep -iE 'ath10k' | grep -vE 'chan info: invalid frequency' | tail -14
echo "chan_info_noise_lines=$(dmesg | grep -c 'chan info: invalid frequency')"
echo "key_install_timeouts=$(dmesg | grep -c 'failed to install key')"
echo "modem_fatal_lines=$(dmesg | grep -cE 'fatal error without message|crash detected')"
echo __DONE__
