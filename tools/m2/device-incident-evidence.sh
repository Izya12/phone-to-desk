#!/bin/sh
# Second bounded READ-ONLY device snapshot: display-incident and power/recovery
# evidence. Writes nothing on the device.
set -u

echo "=== TIME ==="
date -u
echo "=== BOOT REASON TOKENS (cmdline) ==="
tr ' ' '\n' < /proc/cmdline | grep -E 'startupmode|androidboot.mode|recoveryreason|bootdevice|slot_suffix' 

echo "=== FULL DMESG ==="
dmesg 2>/dev/null

echo "=== DMESG FILTERED: display/clk/smmu/pstore/watchdog/ufs ==="
dmesg 2>/dev/null | grep -iE 'clk-rcg2|dsi_err|dpu|vblank|smmu|iommu|ramoops|pstore|watchdog|wdt|ufs|phy|mdss|edp|dp_|typec' | head -200

echo "=== PSTORE ACCESS ==="
id
ls -ld /sys/fs/pstore 2>&1
ls -la /sys/fs/pstore 2>&1
sudo -n true 2>&1 && echo "SUDO_NOPASSWD=yes" || echo "SUDO_NOPASSWD=no"
command -v doas 2>/dev/null || true

echo "=== WATCHDOG ==="
for w in /sys/class/watchdog/*; do
  [ -d "$w" ] || continue
  echo "--- $w"
  for f in state timeout identity nowayout pretimeout bootstatus; do
    [ -r "$w/$f" ] && echo "$f=$(cat "$w/$f" 2>/dev/null)"
  done
done
echo "--- module params"
for p in /sys/module/qcom_wdt/parameters/*; do [ -e "$p" ] && echo "$(basename "$p")=$(cat "$p" 2>/dev/null)"; done
echo "--- processes holding /dev/watchdog*"
for d in /proc/[0-9]*; do
  if ls -l "$d/fd" 2>/dev/null | grep -qE 'watchdog'; then
    echo "$d $(tr -d '\0' < "$d/cmdline" 2>/dev/null | tr '\0' ' ')"
  fi
done
echo "--- watchdog services"
rc-service --list 2>/dev/null | grep -iE 'watchdog|log|boot' || echo "rc-service list unavailable"
rc-status -a 2>/dev/null | head -60

echo "=== POWER SUPPLY INVENTORY ==="
for ps in /sys/class/power_supply/*; do
  echo "--- $(basename "$ps")"
  for f in type online present status capacity voltage_now current_now temp charge_counter \
           input_current_limit constant_charge_current_max usb_type power_now \
           health charge_full charge_full_design voltage_max; do
    [ -r "$ps/$f" ] && echo "  $f=$(cat "$ps/$f" 2>/dev/null)"
  done
done
echo "--- typec"
cat /sys/class/typec/port0/data_role 2>/dev/null
cat /sys/class/typec/port0/power_role 2>/dev/null
cat /sys/class/typec/port0-partner/type 2>/dev/null
cat /sys/class/typec/port0/uevent 2>/dev/null | head -20

echo "=== REGULATORS / RAILS (AMOLED relevant) ==="
for r in /sys/class/regulator/*; do
  [ -r "$r/name" ] || continue
  n=$(cat "$r/name" 2>/dev/null)
  case "$n" in
    *lab*|*ibb*|*oled*|*amoled*) echo "$(basename "$r") name=$n state=$(cat "$r/state" 2>/dev/null) microvolts=$(cat "$r/microvolts" 2>/dev/null)";;
  esac
done

echo "=== UFS DT / LIVE GEAR ==="
for u in /proc/device-tree/soc@0/ufshc@*; do
  echo "node=$u"
  for f in limit-hs-gear status; do
    [ -e "$u/$f" ] && echo "  $f=$(od -An -tx1 "$u/$f" 2>/dev/null | tr -d ' \n')"
  done
done
dmesg 2>/dev/null | grep -iE 'ufshcd|ufs.*gear|HS-G' | head -20

echo "=== DISPLAY / DRM DETAIL ==="
for c in /sys/class/drm/card*-*; do
  [ -r "$c/status" ] || continue
  echo "--- $(basename "$c")"
  for f in status enabled dpms modes; do
    [ -r "$c/$f" ] && { echo "  $f:"; head -3 "$c/$f" 2>/dev/null | sed 's/^/    /'; }
  done
done
echo "--- backlight"
for bl in /sys/class/backlight/*; do
  [ -d "$bl" ] || continue
  echo "$(basename "$bl"): brightness=$(cat "$bl/brightness" 2>/dev/null) max=$(cat "$bl/max_brightness" 2>/dev/null) actual=$(cat "$bl/actual_brightness" 2>/dev/null) bl_power=$(cat "$bl/bl_power" 2>/dev/null)"
done
echo "--- dsi debugfs"
find /sys/kernel/debug/dri -maxdepth 2 -name '*DSI*' 2>/dev/null | head
echo "--- fb"
ls -l /dev/fb* 2>/dev/null

echo "=== XORG LOG (full) ==="
for l in /var/log/Xorg.0.log /var/log/Xorg.1.log /home/pmos/.local/share/xorg/Xorg.0.log; do
  [ -r "$l" ] && { echo "### $l"; ls -l "$l"; cat "$l"; }
done

echo "=== INPUT DEVICES ==="
cat /proc/bus/input/devices 2>/dev/null | head -80
ls -l /dev/input/ 2>/dev/null
libinput list-devices 2>/dev/null | head -60

echo "=== BLUETOOTH ==="
hciconfig -a 2>/dev/null | head -40
bluetoothctl devices 2>/dev/null | head
rc-service bluetooth status 2>&1 | head -3

echo "=== NETWORK ==="
ip -br address
iw dev 2>/dev/null | head -20
nmcli -t -f NAME,STATE,DEVICE connection show 2>/dev/null | head -10

echo "=== SESSIONS / PROCESSES ==="
loginctl list-sessions 2>/dev/null
who -a 2>/dev/null
ss -tnp state established 2>/dev/null | head -20
ps -eo pid,etimes,stat,args 2>/dev/null | head -80

echo "=== CPU LOAD / FREQ ==="
cat /proc/loadavg
for c in 0 4 7; do cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_cur_freq 2>/dev/null; done

echo "=== DONE ==="
