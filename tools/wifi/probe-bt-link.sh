#!/bin/sh
# probe-5g.sh — check current link, BT keyboard bond, then (optionally) switch to 5 GHz.
# PSK is read from /tmp/wifi-psk (mode 600, removed after use) — never committed or logged.
set -u
echo __CURRENT__
ip -br addr show wlan0 2>/dev/null
timeout 10 nmcli -t -f GENERAL.STATE,IP4.ADDRESS dev show wlan0 2>/dev/null
echo __BT__
timeout 12 bluetoothctl info 13:05:AA:82:0A:0C 2>/dev/null | grep -E 'Name|Paired|Bonded|Trusted|Connected' || echo KBD_INFO_UNAVAILABLE
echo __BTCONNECTED__
timeout 12 bluetoothctl devices Connected 2>/dev/null
echo __DONE__
