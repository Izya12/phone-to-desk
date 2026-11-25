#!/bin/sh
# qcom-modem-status.sh — post-rmtfs diagnostics recorder (never fails)
# Install to: /usr/local/libexec/qcom-modem-status.sh   (mode 0755)
#
# Records, into the journal, the state that tells you whether the Qualcomm stack
# came up on the first boot:
#   remoteproc0 (modem) name/firmware/state/recovery
#   pd-mapper auxiliary device binding (exists only after rproc start)
#   rmtfs/tqftpserv processes and their argv
#   /dev/qcom_rmtfs_mem* and the EFS by-partlabel links
#   QRTR AF_QIPCRTR protocol presence
#   wlan0 / hci0 presence (they come up later — stage 2)
#
# Polls up to ~20 s for the modem to reach "running" (the reference boot starts
# rproc from rmtfs and the firmware boot takes ~1-2 s).
set -u

echo "=== qcom-modem-status $(date -u '+%Y-%m-%dT%H:%M:%SZ') ==="

i=0
while [ "$i" -lt 100 ]; do
    st=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null || echo unknown)
    [ "$st" = "running" ] && break
    # a crashed rproc reports "offline" with a crash reason; stop waiting then
    [ "$st" = "offline" ] && [ "$i" -gt 30 ] && break
    sleep 0.2 2>/dev/null || sleep 1
    i=$((i + 1))
done

echo "--- remoteproc"
for r in /sys/class/remoteproc/remoteproc*; do
    [ -d "$r" ] || continue
    echo "$(basename "$r"): name=$(cat "$r/name" 2>/dev/null) firmware=$(cat "$r/firmware" 2>/dev/null) state=$(cat "$r/state" 2>/dev/null) recovery=$(cat "$r/recovery" 2>/dev/null)"
done

echo "--- pd-mapper auxiliary binding (appears at remoteproc start)"
found=0
for d in /sys/bus/auxiliary/devices/qcom_common.pd-mapper.*; do
    [ -e "$d" ] || continue
    found=1
    echo "$(basename "$d") -> driver=$(readlink -f "$d/driver" 2>/dev/null)"
done
[ "$found" = "0" ] && echo "NO pd-mapper auxiliary device (servreg service NOT registered)"

echo "--- processes"
for n in rmtfs tqftpserv; do
    pid=$(pidof "$n" 2>/dev/null | awk '{print $1}')
    if [ -n "$pid" ]; then
        echo "$n pid=$pid argv=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)"
    else
        echo "$n NOT RUNNING"
    fi
done

echo "--- devices"
ls -l /dev/qcom_rmtfs_mem* 2>/dev/null || echo "no /dev/qcom_rmtfs_mem*"
for p in modemst1 modemst2 fsg fsc; do
    l="/dev/disk/by-partlabel/$p"
    [ -e "$l" ] && echo "$l -> $(readlink -f "$l")" || echo "$l MISSING"
done

echo "--- qrtr"
if grep -q '^QIPCRTR' /proc/net/protocols 2>/dev/null; then
    echo "AF_QIPCRTR present; qrtr module: $(cat /sys/module/qrtr/refcnt 2>/dev/null)"
else
    echo "AF_QIPCRTR absent"
fi

echo "--- stage-2 radios (may legitimately be absent at this point)"
for n in wlan0 hci0; do
    if [ -e "/sys/class/net/$n" ] || [ -e "/sys/class/bluetooth/$n" ]; then
        echo "$n present"
    else
        echo "$n not yet present"
    fi
done
echo "=== end qcom-modem-status ==="
exit 0
