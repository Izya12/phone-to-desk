#!/bin/sh
# persist.sh — make the working Wi-Fi bring-up survive reboot. Two reversible changes + NM priority.
# Authorized 2026-11-21. No image/partition/DT change.
set -u
echo __MODULES_BEFORE__
cat /etc/modules 2>/dev/null
grep -qx qcom_pd_mapper /etc/modules 2>/dev/null || echo qcom_pd_mapper >> /etc/modules
echo __MODULES_AFTER__
cat /etc/modules

echo __RCUPDATE__
rc-update add rmtfs default 2>&1 || true
rc-update add tqftpserv boot 2>&1 || true
echo '--- runlevels (relevant) ---'
rc-update show 2>/dev/null | grep -E 'rmtfs|tqftpserv|networkmanager|modules|bluetooth'

echo __NM_PRIORITY__
nmcli connection modify Izya12_5G connection.autoconnect-priority 10 2>&1 || echo WARN_5G_PRIO
nmcli connection modify Izya12    connection.autoconnect-priority 0  2>&1 || echo WARN_24G_PRIO
echo '--- profile summary ---'
for c in Izya12_5G Izya12; do
  printf '%s: autoconnect=%s priority=%s\n' "$c" \
    "$(nmcli -g connection.autoconnect connection show "$c" 2>/dev/null)" \
    "$(nmcli -g connection.autoconnect-priority connection show "$c" 2>/dev/null)"
done

echo __SYNC__
sync && echo SYNC_OK
echo __DONE__
