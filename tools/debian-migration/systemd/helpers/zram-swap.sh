#!/bin/sh
# zram-swap.sh — zram compressed swap, pmOS `postmarketos-zram-swap` equivalent
# Install to: /usr/local/libexec/zram-swap.sh   (mode 0755)
# Usage:      zram-swap.sh start|stop|status
#
# Faithful port of /usr/sbin/zramstart (observed on the reference unit):
#   RAM <= 32 GB  -> 150 % of RAM (default; deviceinfo_zram_swap_pct unset here)
#   RAM >  32 GB  ->  50 % of RAM
#   algo = zstd (deviceinfo_zram_swap_algo unset)
#   modprobe zram num_devices=1 ; zramctl -f -a zstd -s <size>M ; mkswap ; swapon -p 300
#   sysctl vm.page-cluster=0 vm.swappiness=180 ; raise vm.min_free_kbytes to 100000
#
# Reference boot numbers: MemTotal 7,705,032 kB -> zram0 11,556,860 kB
# (11834228736 bytes), priority 300, algorithm [zstd].
#
# The sysctl subset is also shipped declaratively as /etc/sysctl.d/90-zram.conf;
# setting it twice is harmless and keeps this script usable standalone.
set -u

ALGO=${ZRAM_ALGO:-zstd}
PRIO=${ZRAM_PRIO:-300}
PCT_SMALL=${ZRAM_PCT_SMALL:-150}
PCT_LARGE=${ZRAM_PCT_LARGE:-50}
THRESHOLD_MB=${ZRAM_THRESHOLD_MB:-32768}

log() { echo "zram-swap: $*"; }

mem_total_mb() {
    awk '/^MemTotal:/ { printf "%d", $2 / 1024 }' /proc/meminfo
}

calc_size_mb() {
    m=$(mem_total_mb)
    [ -n "$m" ] || return 1
    if [ "$m" -le "$THRESHOLD_MB" ]; then
        echo $((m * PCT_SMALL / 100))
    else
        echo $((m * PCT_LARGE / 100))
    fi
}

active_zram_swap() {
    awk '$1 ~ /^\/dev\/zram/ { found = 1 } END { exit found ? 0 : 1 }' /proc/swaps
}

apply_tunables() {
    cur=$(cat /proc/sys/vm/min_free_kbytes 2>/dev/null || echo 0)
    if [ "$cur" -lt 100000 ]; then
        sysctl -qw vm.min_free_kbytes=100000 2>/dev/null || true
    fi
    sysctl -qw vm.page-cluster=0 vm.swappiness=180 2>/dev/null || true
}

start() {
    [ "$(id -u)" = "0" ] || { echo "must be root" >&2; exit 1; }

    apply_tunables

    if active_zram_swap; then
        log "zram swap already active, skipping setup"
        cat /proc/swaps
        return 0
    fi

    size=$(calc_size_mb) || { log "cannot read MemTotal"; return 1; }
    if [ "$size" -le 0 ]; then
        log "computed size 0 MB, disabled"
        return 0
    fi

    modprobe -q zram num_devices=1 || true
    if ! command -v zramctl >/dev/null 2>&1; then
        log "ERROR: zramctl not found (apt install util-linux)"
        return 1
    fi

    dev=$(zramctl -f -a "$ALGO" -s "${size}M") || { log "ERROR: zramctl failed"; return 1; }
    mkswap "$dev" >/dev/null || { log "ERROR: mkswap $dev failed"; return 1; }
    swapon "$dev" -p "$PRIO" || { log "ERROR: swapon $dev failed"; return 1; }

    apply_tunables
    log "zram swap $dev active: ${size} MB, algo=$ALGO, prio=$PRIO"
    cat /proc/swaps
    return 0
}

stop() {
    [ "$(id -u)" = "0" ] || { echo "must be root" >&2; exit 1; }
    for d in /dev/zram*; do
        [ -b "$d" ] || continue
        if awk -v d="$d" '$1 == d { found = 1 } END { exit found ? 0 : 1 }' /proc/swaps; then
            swapoff "$d" 2>/dev/null || true
            n=$(basename "$d")
            printf '1' > "/sys/block/$n/reset" 2>/dev/null || true
            log "$d deactivated"
        fi
    done
    return 0
}

case "${1:-}" in
    start)  start ;;
    stop)   stop ;;
    status) cat /proc/swaps; for d in /sys/block/zram*; do [ -d "$d" ] && echo "$(basename "$d"): disksize=$(cat "$d/disksize" 2>/dev/null) algo=$(cat "$d/comp_algorithm" 2>/dev/null)"; done ;;
    *)      echo "usage: $0 start|stop|status" >&2; exit 2 ;;
esac
