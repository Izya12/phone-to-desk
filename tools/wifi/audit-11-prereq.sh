#!/bin/sh
# Bounded read-only diagnostics, round 2: userspace prerequisites for WLAN.
# No writes, no module loads, no service start, no remoteproc operations.
set -u
echo __TQFTPSERV__
pid=$(pidof tqftpserv 2>/dev/null)
echo "pid=$pid"
[ -n "$pid" ] && tr '\0' ' ' < /proc/$pid/cmdline && echo
[ -n "$pid" ] && ls -l /proc/$pid/cwd 2>/dev/null
echo '--- init script full ---'
cat /etc/init.d/tqftpserv
echo '--- conf.d ---'
ls /etc/conf.d/ 2>/dev/null | tr '\n' ' '; echo
cat /etc/conf.d/tqftpserv 2>/dev/null || echo NO_TQFTPSERV_CONF
echo '--- binary strings: paths ---'
strings /usr/bin/tqftpserv 2>/dev/null | grep -iE '^/|firmware|qcom|postmarketos|sm8150|jsn|mbn' | head -25

echo __RMTFS__
pid=$(pidof rmtfs 2>/dev/null)
echo "pid=${pid:-none}"
[ -n "$pid" ] && tr '\0' ' ' < /proc/$pid/cmdline && echo
echo '--- strings: partition/efs handling ---'
strings /usr/bin/rmtfs 2>/dev/null | grep -iE 'by-partlabel|modemst|fsg|fsc|persist|/dev/|rdonly|read.only|avoid|usage|Opt' | head -30
echo '--- rmtfs help ---'
/usr/bin/rmtfs --help 2>&1 | head -25

echo __PARTLABELS__
ls -l /dev/disk/by-partlabel/ 2>/dev/null | head -40
echo '--- protected partitions present? ---'
for p in modemst1 modemst2 fsg fsc persist bluetooth; do
  if [ -e "/dev/disk/by-partlabel/$p" ]; then
    printf '%-10s -> %s\n' "$p" "$(readlink -f /dev/disk/by-partlabel/$p)"
  else
    printf '%-10s MISSING\n' "$p"
  fi
done
echo '--- mounts (protected must not be mounted) ---'
cat /proc/mounts | grep -E 'modemst|fsg|fsc|persist' || echo NO_PROTECTED_MOUNTS

echo __PDMAPPER__
ls -l /lib/modules/$(uname -r)/kernel/drivers/soc/qcom/qcom_pd_mapper.ko* 2>/dev/null
grep -E 'qcom_pd_mapper|pd-mapper' /lib/modules/$(uname -r)/modules.alias 2>/dev/null
grep -E 'qcom_pd_mapper' /lib/modules/$(uname -r)/modules.dep 2>/dev/null
modinfo qcom_pd_mapper 2>/dev/null | head -8 || echo NO_MODINFO
echo '--- auxiliary devices ---'
ls /sys/bus/auxiliary/devices/ 2>/dev/null || echo NO_AUX_BUS
echo '--- loaded? ---'
lsmod | grep -E 'qcom_pd_mapper|qcom_q6v5|qcom_common|qcom_sysmon|qrtr|ath10k' || echo NONE_LOADED

echo __FW_PATHS__
echo '--- /lib/firmware/postmarketos ---'
find /lib/firmware/postmarketos -maxdepth 5 2>/dev/null || echo NO_POSTMARKETOS_DIR
echo '--- wlanmdsp anywhere ---'
find /lib/firmware -iname '*wlanmdsp*' 2>/dev/null
echo '--- jsn ---'
for f in /lib/firmware/qcom/sm8150/oneplus7/modemuw.jsn /lib/firmware/qcom/sm8150/oneplus7/modemor.jsn; do
  echo "== $f"; cat "$f" 2>/dev/null; echo
done
echo '--- firmware-5.bin hex ---'
od -An -tx1 /lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin 2>/dev/null
echo '--- board-2.bin head ---'
od -An -c -N 96 /lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin 2>/dev/null
echo '--- local modinfo ath10k_snoc ---'
modinfo ath10k_snoc 2>/dev/null | head -6

echo __QMI_HELPERS__
ls -l /lib/modules/$(uname -r)/kernel/net/qrtr/ 2>/dev/null
grep -c . /lib/modules/$(uname -r)/modules.alias 2>/dev/null

echo __DONE__
