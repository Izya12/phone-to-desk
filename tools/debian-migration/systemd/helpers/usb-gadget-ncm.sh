#!/bin/sh
# usb-gadget-ncm.sh — Qualcomm USB NCM recovery gadget (configfs)
# Install to: /usr/local/libexec/usb-gadget-ncm.sh   (mode 0755, root:root)
# Usage:      usb-gadget-ncm.sh up|down|status
#
# Reproduces the *observed* reference gadget bit-for-bit:
#   /sys/kernel/config/usb_gadget/g1:
#     idVendor=0x18d1 idProduct=0xd001 bcdUSB=0x0210 bcdDevice=0x0700
#     bDeviceClass=0x00 bDeviceSubClass=0x00 bDeviceProtocol=0x00
#     bMaxPacketSize0=0x40 max_speed=super-speed-plus
#     strings/0x409: manufacturer=OnePlus product=OnePlus 7 serialnumber=postmarketOS
#     configs/c.1: MaxPower=2 bmAttributes=0x80 strings=USB network
#     functions/ncm.usb0: ifname=usb0 max_segment_size=1514 qmult=5
#     UDC=a600000.usb   (dwc3-gadget, state=configured, current_speed=high-speed)
#   netdev: usb0, and the reference host address is random-per-boot (the pmOS
#   initramfs only sets host_addr when deviceinfo_usb_network_host_addr exists,
#   which it does not on this device) — so by default we let the kernel pick.
#
# Observed reference gadget owner: created by the pmOS initramfs before
# switch_root; this script is the systemd-side fallback and is idempotent.
set -u

CONFIGFS=/sys/kernel/config/usb_gadget
G=g1

VID=${USB_GADGET_VID:-0x18d1}
PID=${USB_GADGET_PID:-0xd001}
BCDUSB=${USB_GADGET_BCDUSB:-0x0210}
BCDDEVICE=${USB_GADGET_BCDDEVICE:-0x0700}
MAXSPEED=${USB_GADGET_MAXSPEED:-super-speed-plus}
MANUFACTURER=${USB_GADGET_MANUFACTURER:-OnePlus}
PRODUCT=${USB_GADGET_PRODUCT:-OnePlus 7}
SERIALNUMBER=${USB_GADGET_SERIAL:-postmarketOS}
CONFIG_NAME=${USB_GADGET_CONFIG_NAME:-USB network}
MAXPOWER=${USB_GADGET_MAXPOWER:-2}
IFNAME=${USB_GADGET_IFNAME:-usb0}
DEV_ADDR=${USB_GADGET_DEV_ADDR:-}
HOST_ADDR=${USB_GADGET_HOST_ADDR:-}

FN=ncm.usb0
FN_FALLBACK=rndis.usb0

log() { echo "usb-gadget-ncm: $*"; }
die() { echo "usb-gadget-ncm: ERROR: $*" >&2; exit 1; }

sleep_short() { sleep 0.1 2>/dev/null || sleep 1; }

need_root() { [ "$(id -u)" = "0" ] || die "must run as root"; }

ensure_configfs() {
    if ! grep -qs ' /sys/kernel/config ' /proc/mounts; then
        mkdir -p /sys/kernel/config 2>/dev/null || true
        mount -t configfs -o nodev,noexec,nosuid configfs /sys/kernel/config \
            || die "cannot mount configfs"
    fi
    [ -d "$CONFIGFS" ] || die "$CONFIGFS missing (kernel built without CONFIG_USB_CONFIGFS?)"
}

find_udc() {
    for u in /sys/class/udc/*; do
        [ -e "$u" ] || continue
        basename "$u"
        return 0
    done
    return 1
}

gadget_bound() {
    [ -d "$CONFIGFS/$G" ] && [ -n "$(cat "$CONFIGFS/$G/UDC" 2>/dev/null)" ]
}

wait_netdev() {
    i=0
    while [ "$i" -lt 50 ]; do
        [ -e "/sys/class/net/$IFNAME" ] && return 0
        sleep_short
        i=$((i + 1))
    done
    return 1
}

write_attr() { # write_attr <path> <value>
    printf '%s' "$2" > "$1" 2>/dev/null || log "warning: cannot write $1 = $2"
}

up_gadget() {
    need_root
    ensure_configfs

    udc=$(find_udc) || die "no UDC under /sys/class/udc (dwc3-qcom not probed?)"

    if gadget_bound; then
        log "gadget already bound to $(cat "$CONFIGFS/$G/UDC") — skipping (initramfs did it?)"
        wait_netdev || log "warning: $IFNAME not visible yet"
        ip -brief addr show "$IFNAME" 2>/dev/null || true
        return 0
    fi

    g="$CONFIGFS/$G"
    mkdir -p "$g" || die "cannot create $g"
    mkdir -p "$g/strings/0x409" "$g/configs/c.1/strings/0x409" \
        || die "cannot create gadget subdirectories"

    write_attr "$g/idVendor"  "$VID"
    write_attr "$g/idProduct" "$PID"
    write_attr "$g/bcdUSB"    "$BCDUSB"
    write_attr "$g/bcdDevice" "$BCDDEVICE"
    write_attr "$g/max_speed" "$MAXSPEED"

    write_attr "$g/strings/0x409/manufacturer" "$MANUFACTURER"
    write_attr "$g/strings/0x409/product"      "$PRODUCT"
    write_attr "$g/strings/0x409/serialnumber" "$SERIALNUMBER"

    # Network function: NCM preferred, RNDIS fallback (same order as pmOS).
    if mkdir -p "$g/functions/$FN" 2>/dev/null || [ -d "$g/functions/$FN" ]; then
        :
    elif mkdir -p "$g/functions/$FN_FALLBACK" 2>/dev/null \
         || [ -d "$g/functions/$FN_FALLBACK" ]; then
        FN="$FN_FALLBACK"
        log "NCM unavailable, falling back to RNDIS"
    else
        die "cannot create network function in configfs"
    fi

    write_attr "$g/functions/$FN/ifname" "$IFNAME"
    # Optional stable MACs; empty = kernel random (reference behaviour).
    [ -n "$DEV_ADDR" ]  && write_attr "$g/functions/$FN/dev_addr"  "$DEV_ADDR"
    [ -n "$HOST_ADDR" ] && write_attr "$g/functions/$FN/host_addr" "$HOST_ADDR"
    case "$FN" in
        ncm.usb0)
            write_attr "$g/functions/$FN/max_segment_size" "1514"
            write_attr "$g/functions/$FN/qmult" "5"
            ;;
    esac

    write_attr "$g/configs/c.1/strings/0x409/configuration" "$CONFIG_NAME"
    write_attr "$g/configs/c.1/MaxPower"     "$MAXPOWER"
    write_attr "$g/configs/c.1/bmAttributes" "0x80"

    [ -L "$g/configs/c.1/$FN" ] || ln -s "$g/functions/$FN" "$g/configs/c.1/$FN" \
        || die "cannot link function into configuration"

    # Re-binding needs a clean UDC first ("Resource busy" otherwise).
    if [ -n "$(cat "$g/UDC" 2>/dev/null)" ]; then
        printf '' > "$g/UDC" 2>/dev/null || true
    fi
    printf '%s' "$udc" > "$g/UDC" || die "cannot bind UDC $udc"
    log "bound UDC $udc (idVendor=$(cat "$g/idVendor") idProduct=$(cat "$g/idProduct"))"

    wait_netdev || log "warning: $IFNAME did not appear within 5 s"
    ip -brief addr show "$IFNAME" 2>/dev/null || true
    return 0
}

down_gadget() {
    need_root
    g="$CONFIGFS/$G"
    [ -d "$g" ] || { log "no gadget to tear down"; return 0; }

    # Stop the DHCP server side first if networkd is running.
    command -v networkctl >/dev/null 2>&1 && networkctl reconfigure "$IFNAME" >/dev/null 2>&1 || true

    printf '' > "$g/UDC" 2>/dev/null || log "warning: cannot clear UDC"
    for l in "$g"/configs/c.1/*.usb*; do
        [ -L "$l" ] && rm -f "$l"
    done
    for f in "$g"/functions/*.usb*; do
        [ -d "$f" ] && rmdir "$f" 2>/dev/null || true
    done
    rmdir "$g/configs/c.1/strings/0x409" "$g/configs/c.1" \
          "$g/strings/0x409" "$g" 2>/dev/null || true
    log "gadget torn down"
    return 0
}

status() {
    if [ ! -d "$CONFIGFS/$G" ]; then
        echo "usb-gadget-ncm: no gadget ($CONFIGFS/$G missing)"
        return 1
    fi
    g="$CONFIGFS/$G"
    echo "UDC          : $(cat "$g/UDC" 2>/dev/null)"
    echo "idVendor     : $(cat "$g/idVendor" 2>/dev/null)"
    echo "idProduct    : $(cat "$g/idProduct" 2>/dev/null)"
    echo "bcdUSB       : $(cat "$g/bcdUSB" 2>/dev/null)"
    echo "max_speed    : $(cat "$g/max_speed" 2>/dev/null)"
    for f in "$g"/functions/*.usb*; do
        [ -d "$f" ] || continue
        echo "function     : $(basename "$f")"
        echo "  ifname     : $(cat "$f/ifname" 2>/dev/null)"
        echo "  dev_addr   : $(cat "$f/dev_addr" 2>/dev/null)"
        echo "  host_addr  : $(cat "$f/host_addr" 2>/dev/null)"
    done
    for u in /sys/class/udc/*; do
        [ -e "$u" ] || continue
        echo "UDC $(basename "$u"): state=$(cat "$u/state" 2>/dev/null) speed=$(cat "$u/current_speed" 2>/dev/null)"
    done
    ip -brief addr show "$IFNAME" 2>/dev/null || true
}

case "${1:-}" in
    up)     up_gadget ;;
    down)   down_gadget ;;
    status) status ;;
    *)      echo "usage: $0 up|down|status" >&2; exit 2 ;;
esac
