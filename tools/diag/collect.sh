#!/bin/busybox sh
# Bounded, timestamped diagnostic collector (tmpfs only).
# Writes into /tmp/collect, rotates at 4 MB per file.
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
BB=/bin/busybox
OUT=/tmp/collect
$BB mkdir -p $OUT

ts() { $BB date '+%Y-%m-%dT%H:%M:%S'; }

size_of() {
    [ -f "$1" ] || { echo 0; return; }
    $BB cat "$1" 2>/dev/null | $BB wc -c
}

rot() {
    f="$1"
    [ -f "$f" ] || return 0
    sz=$(size_of "$f")
    [ "${sz:-0}" -gt 4194304 ] && $BB mv -f "$f" "$f.1"
    return 0
}

# 1) kernel log stream
$BB cat /dev/kmsg > "$OUT/kmsg.log" 2>/dev/null &

# 2) periodic system snapshots
while true; do
    {
        $BB echo "=== snapshot $(ts) uptime=$($BB cat /proc/uptime)"
        $BB echo "--- loadavg";   $BB cat /proc/loadavg
        $BB echo "--- meminfo";   $BB head -5 /proc/meminfo
        $BB echo "--- mounts";    $BB cat /proc/mounts
        $BB echo "--- block devices (listing only)"; $BB ls /dev/block 2>/dev/null
        $BB echo "--- net";       $BB ip addr show 2>/dev/null
        $BB echo "--- usb";       $BB ls /sys/bus/usb/devices 2>/dev/null
        $BB echo "--- power"
        for p in /sys/class/power_supply/*; do
            [ -d "$p" ] || continue
            $BB echo "[$p]"
            $BB cat "$p/uevent" 2>/dev/null
        done
        $BB echo "--- thermal"
        for z in /sys/class/thermal/thermal_zone*; do
            [ -d "$z" ] || continue
            $BB echo -n "$z "
            $BB cat "$z/temp" 2>/dev/null
            $BB echo
        done
        $BB echo "--- drm"
        for c in /sys/class/drm/card*/card*-*; do
            [ -d "$c" ] || continue
            $BB echo -n "$c status="
            $BB cat "$c/status" 2>/dev/null
            $BB echo -n " modes: "
            $BB cat "$c/modes" 2>/dev/null | $BB head -5
        done
        $BB echo "--- udc";       $BB cat /sys/class/udc/*/state 2>/dev/null
        $BB echo "--- dropbear";  $BB cat /tmp/dropbear.pid 2>/dev/null
        $BB echo
    } >> "$OUT/snapshots.log" 2>/dev/null
    rot "$OUT/snapshots.log"
    rot "$OUT/kmsg.log"
    $BB sleep 5
done
