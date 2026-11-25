#!/bin/sh
# READ-ONLY refined post-boot checks for the first M2 boot.
echo "=== uptime / boot ==="
awk '{print "uptime_s=" $1}' /proc/uptime
cat /proc/sys/kernel/random/boot_id
echo
echo "=== module load sanity ==="
dmesg | grep -iE 'module (verification|version|disagrees|invalid|unknown symbol|load)' | head -10
dmesg | grep -iE 'disagrees about version|invalid module format|unknown symbol|module verification failed' | head -6
echo "--- modinfo vermagic (kmod zstd support)"
for m in typec_dp_altmode hid_generic input_evdev; do
  printf '%-20s ' "$m"; modinfo -F vermagic "$m" 2>/dev/null || echo "(not found)"
done
echo "--- module files present for running release"
ls -1 /lib/modules/7.0.0-sm8150-panel/kernel/drivers/usb/typec/ 2>/dev/null | head -5
echo
echo "=== UFS gear / health ==="
for f in /proc/device-tree/soc@0/ufshc@1d84000/limit-hs-gear /proc/device-tree/soc@0/ufshc@1d84000/limit-hs-rate; do
  [ -e "$f" ] && printf '%s=' "$(basename $f)" && od -An -tx1 "$f" | tr -d ' \n' && echo
done
dmesg | grep -iE 'ufs.*(gear|rate|hs-)|gear.*[0-9]' | head -6
ls /sys/class/scsi_host/ 2>/dev/null
echo
echo "=== DRM / DPU / vblank / clocks (current boot) ==="
dmesg | grep -iE 'dpu_encoder_helper_wait_for_irq|vblank timeout|rcg2|clk_pixel_set_rate|drm.*error|drm.*warn' | head -10
echo "count_dpu_irq_err=$(dmesg | grep -c 'dpu_encoder_helper_wait_for_irq')"
echo "count_vblank_timeout=$(dmesg | grep -ci 'vblank timeout')"
echo "count_drm_err=$(dmesg | grep -ciE '\[drm:.*(error|warn)')"
dmesg | grep -iE '\[drm:' | tail -8
echo
echo "=== real faults summary ==="
echo "kernel_panic=$(dmesg | grep -ci 'kernel panic')"
echo "oops=$(dmesg | grep -cE '\bOops\b|BUG:')"
echo "call_trace=$(dmesg | grep -ci 'call trace')"
echo "smmu_context_fault=$(dmesg | grep -ciE 'context fault|Unhandled.*fault')"
echo "watchdog=$(dmesg | grep -ciE 'watchdog|hard reset|startupmode')"
dmesg | grep -iE 'context fault|Unhandled.*fault' | head -5
echo
echo "=== DP / dock state ==="
cat /sys/class/drm/card0-DP-1/status 2>/dev/null
cat /sys/class/drm/card0-DP-1/enabled 2>/dev/null
cat /sys/class/drm/card0-DSI-1/status 2>/dev/null
echo "usb role: $(cat /sys/class/typec/port0/data_role 2>/dev/null) power: $(cat /sys/class/typec/port0/power_role 2>/dev/null)"
echo "--- usb devices"; lsusb 2>/dev/null | head -10 || echo "(lsusb absent)"
echo
echo "=== X / session state ==="
ps aux 2>/dev/null | grep -E 'Xorg|xfce|lightdm|greetd|phosh' | grep -v grep | head -8
echo "--- console/framebuffer"; ls -l /dev/fb0 /dev/dri/card0 /dev/dri/renderD128 2>&1
echo
echo "=== storage / memory ==="
free -h 2>/dev/null | head -4
df -h / /boot | tail -3
echo
echo "=== wifi ssh reachability from device side ==="
ip -4 addr show wlan0 2>/dev/null | grep inet
ss -tn state established 2>/dev/null | grep ':22' | head -5
echo "DONE"
