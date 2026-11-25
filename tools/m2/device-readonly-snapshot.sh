#!/bin/sh
# Bounded READ-ONLY device snapshot for the M2 pre-deployment audit.
# Writes nothing on the device; all output goes to stdout (captured on the host).
set -u

echo "=== HOST TIME (UTC) ==="
date -u

echo "=== IDENTITY ==="
uname -a
echo "boot_id: $(cat /proc/sys/kernel/random/boot_id)"
echo "uptime_s: $(cut -d' ' -f1 /proc/uptime)"
echo "uptime_since: $(uptime -s)"
cat /etc/os-release
echo "--- cmdline ---"
cat /proc/cmdline

echo "=== SLOT / BOOT POLICY ==="
echo "slot_suffix: $(cat /proc/cmdline | tr ' ' '\n' | grep slot_suffix)"
sha256sum /etc/deviceinfo 2>/dev/null
cat /etc/deviceinfo 2>/dev/null
ls -l /boot/dtbs/stage-a/ 2>/dev/null

echo "=== BATTERY ==="
for ps in /sys/class/power_supply/*; do
  [ -e "$ps/capacity" ] || continue
  n=$(basename "$ps")
  echo "--- $n"
  for f in type status capacity voltage_now current_now temp health charge_counter \
           charge_full charge_full_design constant_charge_current_max input_current_limit \
           online usb_type voltage_max; do
    [ -r "$ps/$f" ] && echo "$f=$(cat "$ps/$f" 2>/dev/null)"
  done
done

echo "=== THERMAL ==="
for tz in /sys/class/thermal/thermal_zone*; do
  [ -r "$tz/temp" ] || continue
  printf '%s %s %s\n' "$(basename "$tz")" "$(cat "$tz/type" 2>/dev/null)" "$(cat "$tz/temp" 2>/dev/null)"
done

echo "=== CPU ==="
nproc
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null
cat /proc/loadavg

echo "=== MODULES (running) ==="
echo "proc_modules_count=$(grep -c . /proc/modules)"
awk '{print $1}' /proc/modules | sort | tr '\n' ' '; echo
echo "--- ls /lib/modules"
ls -1 /lib/modules 2>/dev/null
echo "--- -panel tree count/size"
find /lib/modules/7.0.0-sm8150-panel -name '*.ko.zst' 2>/dev/null | wc -l
du -sh /lib/modules/7.0.0-sm8150-panel 2>/dev/null
echo "--- depmod metadata"
ls -l /lib/modules/7.0.0-sm8150-panel/modules.dep* /lib/modules/7.0.0-sm8150-panel/modules.alias* \
      /lib/modules/7.0.0-sm8150-panel/modules.builtin* /lib/modules/7.0.0-sm8150-panel/modules.softdep 2>/dev/null
echo "--- old tree count"
find /lib/modules/7.0.0-sm8150 -name '*.ko.zst' 2>/dev/null | wc -l

echo "=== MODULE CONTENT MANIFEST (-panel) ==="
cd /lib/modules/7.0.0-sm8150-panel 2>/dev/null && find . -name '*.ko.zst' -exec sha256sum {} + 2>/dev/null | sort

echo "=== VERMAGIC SAMPLES (-panel rootfs) ==="
for m in kernel/drivers/net/wireless/ath/ath10k/ath10k_snoc.ko.zst \
         kernel/drivers/bluetooth/btqca.ko.zst \
         kernel/drivers/hid/hid-generic.ko.zst \
         kernel/drivers/usb/class/cdc-acm.ko.zst \
         kernel/drivers/input/evdev.ko.zst; do
  p=/lib/modules/7.0.0-sm8150-panel/$m
  [ -e "$p" ] || { echo "MISSING $m"; continue; }
  echo "--- $m"
  modinfo -F vermagic "$p" 2>&1 | head -1
done

echo "=== PSTORE / RAMOOPS / WATCHDOG ==="
ls -la /sys/fs/pstore 2>&1
mount 2>/dev/null | grep -E 'pstore|ramoops' || echo "pstore not mounted"
echo "--- device-tree ramoops"
find /proc/device-tree -name 'ramoops*' -maxdepth 6 2>/dev/null | head
ls /proc/device-tree/reserved-memory/ 2>/dev/null
for f in /proc/device-tree/reserved-memory/ramoops@a9800000/*; do
  [ -r "$f" ] || continue
  echo "$(basename "$f"): $(tr -d '\0' < "$f" 2>/dev/null | head -c 80)"
done
echo "--- watchdog"
ls -l /dev/watchdog* 2>&1
ls /sys/class/watchdog 2>/dev/null && cat /sys/class/watchdog/*/state 2>/dev/null

echo "=== KERNEL MESSAGE SIGNALS ==="
dmesg 2>/dev/null | grep -iE 'BTF:|Unknown symbol|disagrees about version|failed to validate module|module verification|ramoops|pstore|watchdog|smmu.*context fault|dpu_encoder|vblank wait|ufs.*(error|timeout|reset)|Oops|BUG:|call trace|panic|thermal.*trip' | head -80
echo "--- dmesg error count"
dmesg 2>/dev/null | grep -ciE 'error|failed|timeout' 

echo "=== DRM / DISPLAY ==="
for c in /sys/class/drm/card*-*; do
  [ -r "$c/status" ] || continue
  echo "$(basename "$c"): status=$(cat "$c/status" 2>/dev/null) enabled=$(cat "$c/enabled" 2>/dev/null) dpms=$(cat "$c/dpms" 2>/dev/null) modes=$(head -1 "$c/modes" 2>/dev/null)"
done
ls /sys/class/drm 2>/dev/null
for bl in /sys/class/backlight/*; do
  [ -d "$bl" ] && echo "backlight $(basename "$bl"): $(cat "$bl/brightness" 2>/dev/null)/$(cat "$bl/max_brightness" 2>/dev/null)"
done
echo "--- displayport controller DT status"
for d in /proc/device-tree/soc@0/*/displayport-controller@ae90000 /proc/device-tree/soc@0/displayport-controller@ae90000; do
  [ -e "$d/status" ] && echo "$d: $(tr -d '\0' < "$d/status")"
done
echo "--- ufs DT limit-hs-gear"
find /proc/device-tree/soc@0 -maxdepth 1 -name 'ufs*' 2>/dev/null
for u in /proc/device-tree/soc@0/ufs@*; do
  [ -e "$u/limit-hs-gear" ] && echo "$(basename "$u") limit-hs-gear=$(od -An -tu4 --endian=big "$u/limit-hs-gear" 2>/dev/null)"
done

echo "=== SESSIONS / COMPETING ACCESS ==="
who 2>/dev/null
loginctl list-sessions --no-legend 2>/dev/null
ss -tn state established 2>/dev/null | grep -E ':22\b' | head
ps -eo pid,etimes,args 2>/dev/null | grep -E 'ssh|scp|sftp|adb|fastboot|apk |boot-deploy|flash' | grep -v grep | head -20
echo "--- last logins"
last -n 6 2>/dev/null

echo "=== JOURNAL / PREVIOUS BOOT ==="
journalctl --list-boots --no-pager 2>&1 | tail -5
echo "--- persistence"
ls -ld /var/log/journal 2>&1

echo "=== X / XFCE ==="
ps -eo pid,etimes,args 2>/dev/null | grep -E 'Xorg|xfce4-session|xfwm4|xfdesktop|startx' | grep -v grep
echo "--- xorg log tails"
for l in /home/pmos/.local/share/xorg/Xorg.0.log /var/log/Xorg.0.log; do
  [ -r "$l" ] && { echo "### $l"; grep -E '\(EE\)|Output .* using initial mode' "$l" | tail -15; }
done
echo "--- user Xorg log (if any)"
ls -l /home/pmos/.local/share/xorg/ 2>/dev/null

echo "=== NET ==="
ip -br address 2>/dev/null
iw dev 2>/dev/null | grep -E 'Interface|ssid|channel' 
nmcli -t -f GENERAL.STATE,IP4.ADDRESS dev show wlan0 2>/dev/null | head -3

echo "=== DNS/latency sanity ==="
cat /etc/resolv.conf 2>/dev/null | head -3

echo "=== DONE ==="
