#!/bin/sh
# Bounded read-only state capture. No writes outside /tmp, no module loads,
# no service starts, no remoteproc operations.
set -u
L=/tmp/wifiaudit.$$
mkdir -p "$L" 2>/dev/null

echo __ID__
uname -a
cat /proc/device-tree/model; echo
cat /proc/cmdline
echo "uptime: $(cut -d' ' -f1 /proc/uptime)"
date -u
cat /etc/os-release | head -4

echo __PARTS__
cat /proc/partitions
echo '--- blkid ---'
blkid 2>/dev/null | head -40

echo __FWTREE__
ls -la /lib/firmware/ 2>/dev/null | head -30
echo '--- qcom ---'
find /lib/firmware/qcom -maxdepth 4 2>/dev/null | head -60 || echo NO_QCOM_DIR
echo '--- ath10k/WCN3990 ---'
find /lib/firmware/ath10k/WCN3990 -maxdepth 3 2>/dev/null
echo '--- qca ---'
ls -la /lib/firmware/qca 2>/dev/null || echo NO_QCA_DIR
echo '--- sha256 fw ---'
( cd /lib/firmware && for f in ath10k/WCN3990/hw1.0/* ath10k/WCN3990/hw1.0/*/* qcom/sm8150/*/* qca/*; do
    if [ -f "$f" ]; then printf '%s  %s\n' "$(sha256sum "$f" 2>/dev/null | cut -d' ' -f1)" "$f"; fi
  done ) 2>/dev/null

echo __MODULES__
lsmod
echo '--- modules.dep relevant ---'
grep -E 'qcom_q6v5_pas|qcom_pd_mapper|qrtr|glink|ath10k|qcom_common|qcom_sysmon|qcom_pil|qcom_q6v5|cfg80211|mac80211' /lib/modules/$(uname -r)/modules.dep 2>/dev/null | cut -d: -f1
echo '--- /etc/modules ---'
cat /etc/modules 2>/dev/null
echo '--- modprobe.d ---'
find /etc/modprobe.d -type f 2>/dev/null -exec sh -c 'echo "== $1"; cat "$1"' _ {} \;

echo __REMOTEPROC__
for r in /sys/class/remoteproc/*; do
  [ -d "$r" ] || continue
  echo "== $r"
  for a in name state firmware recovery_disabled coredump; do
    [ -e "$r/$a" ] && printf '  %s = %s\n' "$a" "$(cat "$r/$a" 2>/dev/null)"
  done
done
ls -la /dev/remoteproc* 2>/dev/null || echo NO_RP_DEV
echo '--- dt remoteproc nodes ---'
ls /proc/device-tree/soc@0/ | grep -i remoteproc
echo '--- reserved-memory ---'
for n in /proc/device-tree/reserved-memory/*; do
  [ -d "$n" ] || continue
  printf '%-40s reg=%s no-map=%s\n' "$(basename $n)" "$(od -An -tx1 -N16 "$n/reg" 2>/dev/null | tr -d '\n')" "$([ -e "$n/no-map" ] && echo yes || echo no)"
done 2>/dev/null

echo __QRTR__
ls -la /dev/qrtr* /dev/qcom* 2>/dev/null || echo NO_QRTR_DEV
echo '--- ss ---'
ss -xp 2>/dev/null | head -30 || echo NO_SS
echo '--- pkgs ---'
apk info -v 2>/dev/null | grep -iE 'qmi|qrtr|rmtfs|tqftp|pdmapper|pd-mapper|ath10k|wpa|networkmanager|iw|wireless' | sort
echo '--- tools ---'
for t in pd-mapper qrtr-lookup qmicli rmtfs tqftpserv iw wpa_supplicant nmcli; do
  printf '%-14s %s\n' "$t" "$(command -v $t 2>/dev/null || echo MISSING)"
done

echo __SERVICES__
rc-status -a 2>/dev/null | head -60
echo '--- rmtfs init ---'
cat /etc/init.d/rmtfs 2>/dev/null
echo '--- rmtfs conf ---'
cat /etc/conf.d/rmtfs 2>/dev/null || echo NO_CONF_D
echo '--- tqftpserv init ---'
cat /etc/init.d/tqftpserv 2>/dev/null

echo __NET__
ip -br addr
ip route
rfkill list 2>/dev/null
echo '--- nm ---'
nmcli -t dev status 2>/dev/null || echo NO_NMCLI
nmcli -t radio 2>/dev/null

echo __BT__
cat /sys/class/bluetooth/hci0/address 2>/dev/null
cat /sys/class/bluetooth/hci0/name 2>/dev/null
ls /sys/class/bluetooth/ 2>/dev/null
echo '--- connected ---'
timeout 8 bluetoothctl devices Connected 2>/dev/null || echo NO_BLUETOOTHCTL
echo '--- uhid ---'
ls -l /dev/uhid 2>/dev/null
cat /proc/bus/input/devices 2>/dev/null | grep -E '^N:|^H:' | head -20

echo __DMESG_MPSS__
dmesg | grep -inE 'remoteproc|q6v5|mpss|modem|pas|iommu|smmu|PIL|subsys|rproc' | head -80
echo __DMESG_WLAN__
dmesg | grep -inE 'ath10k|wcn3990|wlan|wlfw|wifi|18800000|qmi|qrtr|glink|smp2p|smem' | head -80
echo __DMESG_ERR__
dmesg | grep -inE 'error|fail|timeout|denied|BUG|WARN|Oops|panic|fatal' | head -80
echo __DMESG_TAIL__
dmesg | tail -30

echo __CONFIG__
zcat /proc/config.gz 2>/dev/null | grep -E '^(CONFIG_(QCOM|ATH10K|QRTR|RPMSG|REMOTEPROC|BT_QCA|BT_HCIUART|FW_LOADER|CFG80211|MAC80211|IOMMU|ARM_SMMU|QCOM_SMEM|QCOM_SMD|QCOM_RMTFS|QCOM_QMI|QCOM_PD|QCOM_SCM|QCOM_GLINK|QCOM_SYS|QCOM_PIL|QCOM_Q6V5|SLIMBUS|WCN36XX|MODULE_SIG|QCOM_MDT)[A-Z0-9_]*)=' | sort
echo __DMESG_SAVE__
cp /dev/null "$L/.keep" 2>/dev/null
echo DONE
