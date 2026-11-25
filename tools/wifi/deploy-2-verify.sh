#!/bin/sh
# deploy-2-verify.sh — post-bring-up verification, read-only.
# Run after deploy-1-bringup.sh. Reports PASS/FAIL per checkpoint; changes nothing.
set -u
fail=0
ok()  { echo "OK    $*"; }
bad() { echo "FAIL  $*"; fail=1; }
inf() { echo "INFO  $*"; }

echo "=== kernel/remote processor ==="
rp=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)
[ "$rp" = "running" ] && ok "MPSS remoteproc0 running" || bad "MPSS state '$rp'"

echo "=== pd-mapper (in-kernel SERVREG) ==="
ls /sys/bus/auxiliary/devices/ 2>/dev/null | grep -q 'pd-mapper' && ok "pd-mapper aux device present" || bad "no pd-mapper aux device"
if readlink -f /sys/bus/auxiliary/devices/qcom_common.pd-mapper.0/driver 2>/dev/null | grep -q qcom_pd_mapper; then ok "qcom_pd_mapper bound to qcom_common.pd-mapper.0"; else bad "qcom_pd_mapper not bound"; fi

echo "=== tqftpserv / rmtfs ==="
pidof tqftpserv >/dev/null && ok "tqftpserv running" || bad "tqftpserv not running"
pidof rmtfs     >/dev/null && ok "rmtfs running"     || bad "rmtfs not running"

echo "=== WLFW / ath10k ==="
if [ -e /sys/class/ieee80211/phy0 ]; then ok "phy0 exists"; else bad "no phy0"; fi
if [ -d /sys/class/net/wlan0 ]; then
  ok "wlan0 exists: $(cat /sys/class/net/wlan0/address 2>/dev/null) state=$(cat /sys/class/net/wlan0/operstate 2>/dev/null)"
else
  bad "no wlan0"
fi
inf "ath10k bind: $(readlink -f /sys/bus/platform/devices/18800000.wifi/driver 2>/dev/null || echo none)"
dmesg | grep -iE 'ath10k|wlfw|qmi' | tail -25 | sed 's/^/INFO  /'

echo "=== firmware requests actually satisfied ==="
dmesg | grep -iE 'board-2\.bin|firmware-5\.bin|wlanmdsp|qmi-board-id|board name' | tail -15 | sed 's/^/INFO  /'

echo "=== regulatory ==="
inf "cfg80211 regdom param: $(cat /sys/module/cfg80211/parameters/ieee80211_regdom 2>/dev/null || echo unset)"
dmesg | grep -iE 'regulatory|reg domain|country' | tail -10 | sed 's/^/INFO  /'
if [ -d /sys/class/net/wlan0/wireless ]; then
  ok "wlan0/wireless present (cfg80211 device)"
  if command -v iw >/dev/null 2>&1; then
    iw reg get | sed 's/^/INFO  /'
  else
    inf "iw not installed: regulatory readback limited to cfg80211 param + dmesg"
  fi
else
  bad "wlan0/wireless missing"
fi

echo "=== scan (bounded, 15 s) ==="
if command -v nmcli >/dev/null 2>&1; then
  if [ "$(nmcli -t -f WIFI general 2>/dev/null)" = "enabled" ]; then
    nmcli dev wifi rescan >/dev/null 2>&1
    sleep 15
    n=$(nmcli -t -f SSID dev wifi list 2>/dev/null | grep -c . )
    inf "visible SSIDs: $n"
    nmcli -t -f SSID,SIGNAL,SECURITY dev wifi list 2>/dev/null | head -10 | sed 's/^/INFO  /'
    [ "$n" -ge 1 ] && ok "scan returned >=1 SSID" || bad "scan returned no SSID"
  else
    bad "NetworkManager wifi radio disabled"
  fi
else
  bad "nmcli missing"
fi

echo "=== bluetooth coexistence ==="
[ -d /sys/class/bluetooth/hci0 ] && ok "hci0 present" || bad "hci0 gone"
timeout 8 bluetoothctl devices Connected 2>/dev/null | sed 's/^/INFO  connected: /'
c=$(timeout 8 bluetoothctl devices Connected 2>/dev/null | grep -c .)
[ "${c:-0}" -ge 1 ] && ok "BT devices still connected: $c" || bad "no BT device connected (HID regression!)"

echo "=== dmesg fatal check ==="
if dmesg | grep -qiE 'fatal error without message|crash detected in modem'; then
  bad "modem fatal/crash present in dmesg"
  dmesg | grep -iE 'fatal|crash detected' | tail -10 | sed 's/^/INFO  /'
else
  ok "no modem fatal/crash in dmesg"
fi

echo
[ "$fail" -eq 0 ] && echo "VERIFY: PASS" || echo "VERIFY: FAIL ($fail checkpoint(s))"
exit "$fail"
