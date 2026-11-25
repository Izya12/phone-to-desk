#!/bin/sh
# rfkill-unblock.sh — replace the pmOS `rfkill` OpenRC service (restore-on-start)
# Install to: /usr/local/libexec/rfkill-unblock.sh   (mode 0755)
#
# OBSERVED reference state (must be reproduced):
#   rfkill list
#   0: hci0: Bluetooth     Soft blocked: no   Hard blocked: no
#   1: phy0: Wireless LAN  Soft blocked: no   Hard blocked: no
#
# The radios appear asynchronously via udev (hci0 only after hci_uart+btqca bind
# to the serial device, phy0 after ath10k_snoc loads the WCN3990 firmware), so
# wait (bounded) for /sys/class/rfkill/* before unblocking.  Never fatal.
set -u

i=0
while [ "$i" -lt 50 ]; do
    # shellcheck disable=SC2086
    set -- /sys/class/rfkill/rfkill*
    if [ -e "$1" ]; then
        break
    fi
    sleep 0.1 2>/dev/null || sleep 1
    i=$((i + 1))
done

if [ ! -e /sys/class/rfkill/rfkill0 ]; then
    echo "rfkill-unblock: no rfkill switches visible yet — nothing to do (non-fatal)"
    exit 0
fi

if command -v rfkill >/dev/null 2>&1; then
    rfkill unblock all 2>&1 || echo "rfkill-unblock: warning: rfkill unblock returned non-zero"
    rfkill list 2>&1 || true
else
    echo "rfkill-unblock: WARNING: 'rfkill' tool not installed (apt install rfkill) — falling back to sysfs"
    for s in /sys/class/rfkill/rfkill*; do
        [ -e "$s/soft" ] && printf '0' > "$s/soft" 2>/dev/null || true
        echo "$(basename "$s") $(cat "$s/name" 2>/dev/null): soft=$(cat "$s/soft" 2>/dev/null) hard=$(cat "$s/hard" 2>/dev/null)"
    done
fi

exit 0
