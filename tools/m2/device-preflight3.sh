#!/bin/sh
# READ-ONLY preflight snapshot #3 for the M2 controlled test. Writes nothing.
set -u

echo "=== TIME ==="
date -u
echo "=== BOOT / IDENTITY ==="
uname -r
cat /proc/sys/kernel/random/boot_id
echo "uptime_s=$(cut -d' ' -f1 /proc/uptime)"
echo "uptime_since=$(uptime -s)"
echo "hostname=$(hostname)"
for f in model compatible serialno; do
  [ -e "/proc/device-tree/$f" ] && echo "$f=$(tr -d '\0' < /proc/device-tree/$f)"
done
tr ' ' '\n' < /proc/cmdline | grep -E 'serialno|slot_suffix|project_codename|hw_version|prjname|platform_name|startupmode|androidboot.mode|recoveryreason'

echo "=== BATTERY / POWER ==="
for ps in /sys/class/power_supply/*; do
  [ -e "$ps" ] || continue
  n=$(basename "$ps")
  echo "--- $n"
  for f in type online present status capacity voltage_now current_now temp health \
           charge_counter charge_full charge_full_design constant_charge_current_max \
           input_current_limit usb_type voltage_max; do
    [ -r "$ps/$f" ] && echo "  $f=$(cat "$ps/$f" 2>/dev/null)"
  done
done

echo "=== TYPEC / USB LINK (dock vs direct cable) ==="
for f in data_role power_role orientation port_type; do
  [ -r "/sys/class/typec/port0/$f" ] && echo "port0/$f=$(cat "/sys/class/typec/port0/$f" 2>/dev/null)"
done
[ -r /sys/class/typec/port0-partner/type ] && echo "partner/type=$(cat /sys/class/typec/port0-partner/type 2>/dev/null)"
[ -r /sys/class/typec/port0-partner/supports_usb_power_delivery ] && echo "partner/pd=$(cat /sys/class/typec/port0-partner/supports_usb_power_delivery 2>/dev/null)"
[ -r /sys/class/typec/port0/uevent ] && grep -E 'TYPEC|POWER' /sys/class/typec/port0/uevent 2>/dev/null | head
for u in /sys/class/udc/*; do
  [ -d "$u" ] || continue
  echo "udc $(basename "$u"): state=$(cat "$u/state" 2>/dev/null) speed=$(cat "$u/current_speed" 2>/dev/null) max=$(cat "$u/maximum_speed" 2>/dev/null)"
done
ip -br address 2>/dev/null
echo "usb0 operstate: $(cat /sys/class/net/usb0/operstate 2>/dev/null)"

echo "=== BOOT PARTITION SIZE / SLOT (sysfs) ==="
ls -l /dev/disk/by-partlabel/boot_a /dev/disk/by-partlabel/boot_b 2>/dev/null
for p in /sys/class/block/*; do
  n=$(basename "$p")
  case "$n" in
    *boot*|*sde11*|*sde12*) echo "$n sectors512=$(cat "$p/size" 2>/dev/null) bytes=$(( $(cat "$p/size" 2>/dev/null) * 512 ))";;
  esac
done
echo "slot file: /proc/cmdline slot_suffix above"
echo "=== PSTORE / RAMOOPS (ramoops status; records need root) ==="
mount 2>/dev/null | grep pstore
ls -ld /sys/fs/pstore 2>&1
ls -la /sys/fs/pstore 2>&1
echo "--- ramoops dmesg"
dmesg 2>/dev/null | grep -iE 'ramoops|pstore' | head
echo "--- ramoops DT"
for f in /proc/device-tree/reserved-memory/ramoops@a9800000/*; do
  [ -r "$f" ] || continue
  echo "  $(basename "$f")=$(od -An -tx1 "$f" 2>/dev/null | tr -d ' \n' | head -c 64)"
done
echo "--- sudo non-interactive test"
sudo -n true 2>&1 && echo "SUDO_NOPASSWD=yes" || echo "SUDO_NOPASSWD=no"

echo "=== WATCHDOG ==="
ls /sys/class/watchdog 2>/dev/null
for w in /sys/class/watchdog/*; do
  [ -d "$w" ] || continue
  echo "--- $(basename "$w")"
  for f in state timeout nowayout pretimeout bootstatus identity; do
    [ -r "$w/$f" ] && echo "  $f=$(cat "$w/$f" 2>/dev/null)"
  done
done
rc-service watchdog status 2>&1 | head -3
for d in /proc/[0-9]*; do ls -l "$d/fd" 2>/dev/null | grep -q watchdog && echo "holder: $d $(tr '\0' ' ' < "$d/cmdline" 2>/dev/null)"; done

echo "=== THERMAL ==="
for tz in /sys/class/thermal/thermal_zone*; do
  [ -r "$tz/temp" ] || continue
  printf '%s %s %s\n' "$(basename "$tz")" "$(cat "$tz/type" 2>/dev/null)" "$(cat "$tz/temp" 2>/dev/null)"
done
cat /proc/loadavg

echo "=== MODULES (preservation check) ==="
echo "proc_modules=$(grep -c . /proc/modules)"
ls -1 /lib/modules
for r in 7.0.0-sm8150-panel 7.0.0-sm8150; do
  echo "$r count=$(find /lib/modules/$r -name '*.ko.zst' 2>/dev/null | wc -l) size=$(du -sh /lib/modules/$r 2>/dev/null | cut -f1)"
done
echo "--- -panel content manifest (sha256) ---"
cd /lib/modules/7.0.0-sm8150-panel 2>/dev/null && find . -name '*.ko.zst' -exec sha256sum {} + 2>/dev/null | sort
echo "--- depmod metadata mtimes"
ls -l /lib/modules/7.0.0-sm8150-panel/modules.dep /lib/modules/7.0.0-sm8150-panel/modules.dep.bin \
      /lib/modules/7.0.0-sm8150-panel/modules.alias /lib/modules/7.0.0-sm8150-panel/modules.builtin 2>/dev/null

echo "=== BOOT POLICY / DEVICEINFO ==="
sha256sum /etc/deviceinfo 2>/dev/null
cat /etc/deviceinfo 2>/dev/null
ls -l /boot/dtbs/stage-a/ 2>/dev/null
sha256sum /boot/sm8150-oneplus-guacamoleb.dtb 2>/dev/null

echo "=== UFS / DRM / KERNEL SIGNALS (this boot) ==="
for u in /proc/device-tree/soc@0/ufshc@1d84000; do
  [ -e "$u/limit-hs-gear" ] && echo "limit-hs-gear=$(od -An -tx1 "$u/limit-hs-gear" 2>/dev/null | tr -d ' \n')"
done
for c in /sys/class/drm/card*-*; do
  [ -r "$c/status" ] || continue
  echo "$(basename "$c"): status=$(cat "$c/status" 2>/dev/null) enabled=$(cat "$c/enabled" 2>/dev/null) dpms=$(cat "$c/dpms" 2>/dev/null) first_mode=$(head -1 "$c/modes" 2>/dev/null)"
done
for bl in /sys/class/backlight/*; do
  [ -d "$bl" ] && echo "backlight $(basename "$bl"): $(cat "$bl/brightness" 2>/dev/null)/$(cat "$bl/max_brightness" 2>/dev/null) power=$(cat "$bl/bl_power" 2>/dev/null)"
done
dmesg 2>/dev/null | grep -icE 'ufs.*(error|timeout|reset)|arm-smmu.*fault|dpu_encoder|vblank wait|Oops|BUG:|panic|failed to validate module|BTF:'
echo "--- last 25 warn/err lines"
dmesg 2>/dev/null | grep -iE 'error|failed|timeout|warning|fault|panic|oops|BTF|ramoops' | tail -25

echo "=== SESSIONS / COMPETING OPERATIONS ==="
loginctl list-sessions 2>/dev/null
ss -tnp state established 2>/dev/null
ps -eo pid,etimes,args 2>/dev/null | grep -E 'ssh|scp|sftp|fastboot|adb|apk |boot-deploy|flash' | grep -v grep
echo "--- no X running expected:"; pgrep -a Xorg 2>/dev/null || echo "no Xorg"

echo "=== DONE ==="
