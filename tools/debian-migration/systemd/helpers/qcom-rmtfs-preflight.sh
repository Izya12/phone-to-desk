#!/bin/sh
# qcom-rmtfs-preflight.sh — ExecStartPre for rmtfs.service (bounded, always exit 0)
# Install to: /usr/local/libexec/qcom-rmtfs-preflight.sh   (mode 0755)
#
# Why this exists (all OBSERVED on the reference pmOS boot):
#   * rmtfs runs as `/usr/bin/rmtfs -s -P -r`:
#       -s  enable sync for the mss rproc instance: rmtfs publishes its QMI
#           service and then writes "start" to the modem remoteproc
#           (upstream rmtfs/rproc.c: rproc_init_by_modalias() matches a
#           remoteproc whose device/modalias contains "-mpss-pas" or "-mss-pil";
#           observed modalias: of:NremoteprocT(null)Cqcom,sm8150-mpss-pas)
#       -P  use raw partitions found by name under /dev/disk/by-partlabel
#       -r  open the storage read-only (never write to modemst*/fsg/fsc)
#   * With -P the storage is the raw block partitions, so there is NO storage
#     directory and nothing is written into the Debian rootfs image.
#   * It needs: /dev/qcom_rmtfs_mem<N> (CONFIG_QCOM_RMTFS_MEM=y, client-id=1 in
#     sm8150.dtsi -> observed /dev/qcom_rmtfs_mem1, mode 0600 root),
#     /dev/disk/by-partlabel/{modemst1,modemst2,fsg,fsc,...} created by udev,
#     and the qcom_pd_mapper module (stage 1).
#
# Never fails the unit: a missing partition must not stop rmtfs from serving the
# others, and a missing modem must never cost us the recovery SSH path.
set -u

warn=0
log() { echo "rmtfs-preflight: $*"; }

wait_for() { # wait_for <path> [iterations]
    p=$1
    n=${2:-100}
    i=0
    while [ "$i" -lt "$n" ]; do
        [ -e "$p" ] && return 0
        sleep 0.1 2>/dev/null || sleep 1
        i=$((i + 1))
    done
    return 1
}

# 1. rmtfs shared-memory character device (devtmpfs, built-in driver).
memdev=""
i=0
while [ "$i" -lt 100 ]; do
    for d in /dev/qcom_rmtfs_mem*; do
        [ -c "$d" ] && { memdev="$d"; break; }
    done
    [ -n "$memdev" ] && break
    sleep 0.1 2>/dev/null || sleep 1
    i=$((i + 1))
done
if [ -n "$memdev" ]; then
    log "shared memory device: $memdev"
else
    log "WARN: no /dev/qcom_rmtfs_mem* char device — rmtfs cannot allocate shared memory"
    warn=1
fi

# 2. PD mapper module (stage-1 modules-load.d).
if [ -d /sys/module/qcom_pd_mapper ]; then
    log "qcom_pd_mapper loaded"
else
    log "WARN: qcom_pd_mapper NOT loaded — modem PD-map requests will time out"
    warn=1
fi

# 3. Modem remoteproc (created by qcom_q6v5_pas; must exist and be offline here).
if [ -e /sys/class/remoteproc/remoteproc0 ]; then
    log "remoteproc0: name=$(cat /sys/class/remoteproc/remoteproc0/name 2>/dev/null) firmware=$(cat /sys/class/remoteproc/remoteproc0/firmware 2>/dev/null) state=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)"
    if [ "$(cat /sys/class/remoteproc/remoteproc0/name 2>/dev/null)" != "modem" ] && \
       ! grep -q 'mpss-pas' /sys/class/remoteproc/remoteproc0/device/modalias 2>/dev/null; then
        log "WARN: remoteproc0 is not the MPSS/modem instance"
        warn=1
    fi
else
    log "WARN: /sys/class/remoteproc/remoteproc0 missing — qcom_q6v5_pas not loaded?"
    warn=1
fi

# 4. EFS partitions that rmtfs -P serves (read-only).  Wait briefly for udev.
for p in modemst1 modemst2 fsg fsc; do
    link="/dev/disk/by-partlabel/$p"
    if wait_for "$link" 100; then
        log "ok: $link -> $(readlink -f "$link" 2>/dev/null)"
    else
        log "WARN: $link missing (udev not ready or partition renamed) — rmtfs will reject requests for '$p'"
        warn=1
    fi
done

log "done with $warn warning(s); continuing (rmtfs -P -r never writes)"
exit 0
