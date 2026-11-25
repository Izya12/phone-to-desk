#!/bin/sh
# post-reboot-check.sh — verify automatic bring-up after the authorized reboot.
set -u
echo __BOOT__
cat /proc/sys/kernel/random/boot_id
cat /proc/uptime
uname -r
echo __MODULES__
lsmod | grep -E 'qcom_pd_mapper|qcom_q6v5_pas|ath10k_snoc|qrtr|mac80211' | awk '{print $1, $3}'
echo "etc_modules: $(tr '\n' ' ' < /etc/modules)"
echo __SERVICES__
rc-status default 2>/dev/null | grep -E 'rmtfs|networkmanager|bluetooth|wpa_supplicant' || true
echo __RPROC__
echo "state=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)"
echo "pdmap_aux=$(ls /sys/bus/auxiliary/devices/ 2>/dev/null | grep -c pd-mapper)"
echo "pdmap_drv=$(readlink -f /sys/bus/auxiliary/devices/qcom_common.pd-mapper.0/driver 2>/dev/null)"
echo __NET__
ip -br addr
ip route
echo __NM__
timeout 20 nmcli -t -f DEVICE,STATE,CONNECTION dev status 2>/dev/null
echo __WLAN__
cat /sys/class/net/wlan0/operstate 2>/dev/null
echo __BT__
timeout 12 bluetoothctl devices Connected 2>/dev/null
timeout 10 hciconfig -a 2>/dev/null | sed -n 1,5p
echo __BOOT_A__
dd if=/dev/disk/by-partlabel/boot_a bs=1M count=27 2>/dev/null | head -c 27566080 | sha256sum
echo __UFS__
dmesg | grep -icE 'ufshcd.*(error|OCS|UIC)' || echo 0
echo __DMESG_WIFI__
dmesg | grep -iE 'remoteproc|q6v5|wlfw|qmi|ath10k|wlan|rmtfs|pd.?mapper|crash|fatal' | tail -25
echo __DONE__
