#!/bin/sh
# deploy-1-bringup.sh — THE single hardware experiment. REQUIRES OWNER AUTHORIZATION.
#
# Effect: loads the in-kernel PD mapper and starts rmtfs, which (rmtfs -s) powers up the
# MPSS modem remoteproc. Nothing else is changed: no DT, no boot image, no partition write,
# no ath10k unbind/rebind, no service is enabled persistently.
#
# Read-only NV intent: /etc/conf.d/rmtfs already carries rmtfs_avoid_writing="true", so rmtfs
# runs with -r and serves a RAM shadow of modemst1/modemst2/fsg/fsc; modem writes are discarded.
#
# Abort policy: stop at the first failed checkpoint; do not retry. Capture the log and stop.
set -u
LOG=/tmp/wifi-bringup-$(date +%s).log
WATCH_S=${WATCH_S:-120}

say() { echo "$*" | tee -a "$LOG"; }
die() { say "ABORT: $*"; say "log: $LOG"; exit 1; }

say "=== step 0: preconditions ==="
[ "$(id -u)" -eq 0 ] || die "must run as root"
state=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)
[ "$state" = "offline" ] || die "remoteproc0 state is '$state', expected 'offline' (reboot for a clean start; do not force)"
pidof tqftpserv >/dev/null || die "tqftpserv is not running"
pidof rmtfs >/dev/null && die "rmtfs already running (refusing to become a second modem-state owner)"
lsmod | grep -q '^qcom_pd_mapper' && die "qcom_pd_mapper already loaded"
say "ok: modem offline, tqftpserv up, no rmtfs, no pd_mapper"

say "=== step 1: load in-kernel PD mapper (inert until rproc starts) ==="
modprobe qcom_pd_mapper || die "modprobe qcom_pd_mapper failed"
lsmod | grep -q '^qcom_pd_mapper' || die "qcom_pd_mapper not listed after modprobe"
say "ok: qcom_pd_mapper loaded"

say "=== step 2: start rmtfs (this starts MPSS) ==="
say "rmtfs effective args: -s -P -r  (-s starts/stops MPSS, -P uses /dev/disk/by-partlabel, -r never writes)"
grep -q 'rmtfs_avoid_writing="true"' /etc/conf.d/rmtfs || { say "ABORT: rmtfs_avoid_writing is not true — refusing to run a writable-NV configuration"; exit 1; }
rc-service rmtfs start || die "rc-service rmtfs start failed"
sleep 3
pidof rmtfs >/dev/null || die "rmtfs process not running after start"
say "ok: rmtfs running pid=$(pidof rmtfs)"

say "=== step 3: wait up to ${WATCH_S}s for MPSS / WLFW / wlan0 ==="
i=0
while [ "$i" -lt "$WATCH_S" ]; do
  rp=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)
  wl=$(ls /sys/class/net 2>/dev/null | tr '\n' ' ')
  phy=$([ -e /sys/class/ieee80211/phy0 ] && echo yes || echo no)
  [ $((i % 10)) -eq 0 ] && say "t+${i}s rproc=$rp phy0=$phy net=[$wl]"
  case "$wl" in *wlan*) break;; esac
  case "$rp" in crashed) break;; esac
  i=$((i + 3)); sleep 3
done

say "=== result ==="
say "remoteproc0 state: $(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)"
say "aux devices: $(ls /sys/bus/auxiliary/devices/ 2>/dev/null | tr '\n' ' ')"
say "pd-mapper driver bound: $(ls /sys/bus/auxiliary/drivers/qcom-pdm-mapper/ 2>/dev/null | tr '\n' ' ')"
say "ieee80211: $(ls /sys/class/ieee80211/ 2>/dev/null | tr '\n' ' ')"
say "net: $(ls /sys/class/net 2>/dev/null | tr '\n' ' ')"
say "--- dmesg (remoteproc/qmi/ath10k/qrtr/crash) ---"
dmesg | grep -iE 'remoteproc|q6v5|mpss|pil|wlfw|qmi|ath10k|wcn3990|qrtr|pd.?mapper|PDM|rmtfs|crash|fatal' | tail -80 | tee -a "$LOG"
say "--- bluetooth unchanged check ---"
say "hci0: $(cat /sys/class/bluetooth/hci0/address 2>/dev/null || echo MISSING)"
timeout 8 bluetoothctl devices Connected 2>/dev/null | tee -a "$LOG"
say "log saved: $LOG"
