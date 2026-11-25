#!/bin/sh
# qcom-pd-mapper-check.sh — guard/self-heal for the in-kernel PD mapper
# Install to: /usr/local/libexec/qcom-pd-mapper-check.sh   (mode 0755)
#
# Reference facts this asserts:
#   CONFIG_QCOM_PD_MAPPER=m  -> module "qcom_pd_mapper"
#     /lib/modules/7.0.0-sm8150-panel/kernel/drivers/soc/qcom/qcom_pd_mapper.ko.zst
#   driver name "qcom_pd_mapper.qcom-pdm-mapper", aux modalias
#     "auxiliary:qcom_common.pd-mapper"
#   The aux device is created by the kernel at remoteproc prepare time
#   (drivers/remoteproc/qcom_common.c:pdm_notify_prepare()), i.e. only after
#   rmtfs has written "start" to the modem rproc state — so before rmtfs runs,
#   the *module* must be present but the *aux device* legitimately does not exist
#   yet.  This script checks exactly that.
set -u

fail=0

if [ -d /sys/module/qcom_pd_mapper ]; then
    echo "qcom_pd_mapper: loaded (refcnt=$(cat /sys/module/qcom_pd_mapper/refcnt 2>/dev/null))"
else
    echo "qcom_pd_mapper: NOT loaded — attempting modprobe fallback"
    if modprobe qcom_pd_mapper 2>&1; then
        if [ -d /sys/module/qcom_pd_mapper ]; then
            echo "qcom_pd_mapper: recovered by modprobe (modules-load.d is broken — fix it)"
        else
            echo "qcom_pd_mapper: ERROR still absent after modprobe"
            fail=1
        fi
    else
        echo "qcom_pd_mapper: ERROR modprobe failed (module tree missing or vermagic mismatch)"
        fail=1
    fi
fi

if [ -d /sys/bus/auxiliary/drivers/qcom_pd_mapper.qcom-pdm-mapper ]; then
    echo "aux driver: registered ($(basename /sys/bus/auxiliary/drivers/qcom_pd_mapper.qcom-pdm-mapper))"
else
    echo "aux driver: NOT registered (unexpected when the module is loaded)"
    fail=1
fi

bound=0
for d in /sys/bus/auxiliary/devices/qcom_common.pd-mapper.*; do
    [ -e "$d" ] || continue
    bound=1
    echo "aux device: $(basename "$d") driver=$(readlink -f "$d/driver" 2>/dev/null)"
done
[ "$bound" = "0" ] && echo "aux device: absent (normal before rmtfs starts the modem)"

if [ -e /sys/class/remoteproc/remoteproc0/name ]; then
    echo "remoteproc0: name=$(cat /sys/class/remoteproc/remoteproc0/name) firmware=$(cat /sys/class/remoteproc/remoteproc0/firmware) state=$(cat /sys/class/remoteproc/remoteproc0/state)"
else
    echo "remoteproc0: absent (qcom_q6v5_pas not loaded yet)"
fi

if [ -e /proc/net/protocols ] && grep -q '^QIPCRTR' /proc/net/protocols 2>/dev/null; then
    echo "qrtr: AF_QIPCRTR protocol present (kernel name service, no qrtr-ns daemon needed)"
else
    echo "qrtr: WARNING AF_QIPCRTR not in /proc/net/protocols (qrtr module not loaded yet?)"
fi

[ "$fail" = "0" ] && echo "pd-mapper check: OK" || echo "pd-mapper check: FAILED"
exit "$fail"
