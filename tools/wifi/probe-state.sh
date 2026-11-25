#!/bin/sh
# probe-state.sh — lean read-only state capture after Wi-Fi bring-up.
echo __AUX__
ls /sys/bus/auxiliary/drivers/ 2>/dev/null
for d in /sys/bus/auxiliary/devices/*; do
  echo "$(basename "$d") -> $(readlink -f "$d/driver" 2>/dev/null || echo NO_DRIVER)"
done
echo __RPROC__
cat /sys/class/remoteproc/remoteproc0/state
echo __WLAN__
ip -br addr show wlan0 2>/dev/null
cat /sys/class/net/wlan0/operstate 2>/dev/null
echo __WIRELESS__
head -4 /proc/net/wireless 2>/dev/null
echo __REG__
cat /sys/module/cfg80211/parameters/ieee80211_regdom 2>/dev/null
echo __NMFAST__
timeout 10 nmcli -t -f DEVICE,STATE,CONNECTION dev status 2>/dev/null || echo NMCLI_TIMEOUT
echo __BT__
timeout 10 bluetoothctl devices Connected 2>/dev/null
echo __TAIL__
dmesg | tail -16
echo __DONE__
