#!/bin/sh
# usb-gadget-early.sh — STAGE 1, INITRAMFS side (preferred over the systemd unit)
#
# The reference pmOS gadget is created by the pmOS initramfs BEFORE switch_root
# and the configfs state survives switch_root (observed: the running system still
# has /sys/kernel/config/usb_gadget/g1/UDC = a600000.usb, state=configured).
# Reproducing that in the Debian initramfs means the USB NCM link + address exist
# even if userspace never starts — the strongest possible recovery floor.
#
# HOW TO USE with the custom minimal initramfs used for this migration:
#   1. copy this file into the initramfs as /usb-gadget-early.sh
#   2. call it right before switch_root, after /proc, /sys and /dev are mounted:
#          sh /usb-gadget-early.sh
#   3. make sure the initramfs contains busybox with mount/ip/ifconfig/mkdir/ln.
#   It is best-effort: it always exits 0 so a USB problem can never abort the
#   Debian boot.  The stage-1 systemd unit (usb-gadget-ncm.service) is the
#   fallback and detects that the initramfs already did the work.
#
# It also assigns 172.16.42.1/16 before switch_root so that a PC with a *static*
# 172.16.42.2/16 address can reach SSH even if systemd/networkd fail.  Once
# userspace is up, systemd-networkd owns the interface and starts the DHCP server.
set -u

CONFIGFS=/sys/kernel/config/usb_gadget
G=g1
FN=ncm.usb0
VID=0x18d1
PID=0xd001

log() { echo "usb-gadget-early: $*"; }

[ -d /proc ] || return 0 2>/dev/null || exit 0
grep -qs ' /sys/kernel/config ' /proc/mounts || {
    mkdir -p /sys/kernel/config 2>/dev/null
    mount -t configfs -o nodev,noexec,nosuid configfs /sys/kernel/config 2>/dev/null \
        || { log "configfs mount failed, skipping"; exit 0; }
}
[ -d "$CONFIGFS" ] || { log "no $CONFIGFS, skipping"; exit 0; }

udc=""
for u in /sys/class/udc/*; do
    [ -e "$u" ] || continue
    udc=$(basename "$u")
    break
done
[ -n "$udc" ] || { log "no UDC, skipping"; exit 0; }

if [ -d "$CONFIGFS/$G" ] && [ -n "$(cat "$CONFIGFS/$G/UDC" 2>/dev/null)" ]; then
    log "gadget already bound to $(cat "$CONFIGFS/$G/UDC")"
else
    g="$CONFIGFS/$G"
    mkdir -p "$g" "$g/strings/0x409" "$g/configs/c.1/strings/0x409" 2>/dev/null
    printf '%s' "$VID" > "$g/idVendor"  2>/dev/null
    printf '%s' "$PID" > "$g/idProduct" 2>/dev/null
    printf '%s' 0x0210 > "$g/bcdUSB"    2>/dev/null
    printf '%s' 0x0700 > "$g/bcdDevice" 2>/dev/null
    printf '%s' super-speed-plus > "$g/max_speed" 2>/dev/null
    printf '%s' OnePlus     > "$g/strings/0x409/manufacturer" 2>/dev/null
    printf '%s' "OnePlus 7" > "$g/strings/0x409/product"      2>/dev/null
    printf '%s' postmarketOS > "$g/strings/0x409/serialnumber" 2>/dev/null

    mkdir -p "$g/functions/$FN" 2>/dev/null || true
    if [ -d "$g/functions/$FN" ]; then
        printf '%s' usb0 > "$g/functions/$FN/ifname" 2>/dev/null
        printf '%s' 1514 > "$g/functions/$FN/max_segment_size" 2>/dev/null
        printf '%s' 5    > "$g/functions/$FN/qmult" 2>/dev/null
    else
        FN=rndis.usb0
        mkdir -p "$g/functions/$FN" 2>/dev/null || true
        [ -d "$g/functions/$FN" ] && printf '%s' usb0 > "$g/functions/$FN/ifname" 2>/dev/null
    fi

    printf '%s' "USB network" > "$g/configs/c.1/strings/0x409/configuration" 2>/dev/null
    printf '%s' 2    > "$g/configs/c.1/MaxPower" 2>/dev/null
    printf '%s' 0x80 > "$g/configs/c.1/bmAttributes" 2>/dev/null
    [ -L "$g/configs/c.1/$FN" ] || ln -s "$g/functions/$FN" "$g/configs/c.1/$FN" 2>/dev/null

    printf '' > "$g/UDC" 2>/dev/null || true
    printf '%s' "$udc" > "$g/UDC" 2>/dev/null || log "UDC bind failed"
    log "bound $udc"
fi

# Early address so a statically-configured PC can already reach us.
i=0
while [ "$i" -lt 50 ]; do
    [ -e /sys/class/net/usb0 ] && break
    sleep 0.1 2>/dev/null || sleep 1
    i=$((i + 1))
done
if [ -e /sys/class/net/usb0 ]; then
    ip addr add 172.16.42.1/16 dev usb0 2>/dev/null || \
        ifconfig usb0 172.16.42.1 netmask 255.255.0.0 2>/dev/null || true
    ip link set usb0 up 2>/dev/null || ifconfig usb0 up 2>/dev/null || true
    log "usb0 addressed 172.16.42.1/16"
else
    log "usb0 netdev did not appear (host may not be attached)"
fi

exit 0
