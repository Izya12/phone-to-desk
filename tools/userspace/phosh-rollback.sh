#!/bin/sh
# GM1901 (OnePlus 7) — return the phone from the Phosh session to SXMO/sway.
#
# Run ON THE PHONE as root (no passwordless sudo on this device):
#
#     sudo sh /home/pmos/phosh-rollback.sh
#
# Switches the session selector back (~/.session-mode -> phone), points tinydm
# at the SXMO session again and restarts the display manager. It does not
# remove packages: the Phosh stack stays installed, so the switch is reversible
# in both directions (set ~/.session-mode to "phosh" to go back).
#
# A full package removal is documented in docs/phosh-install-plan.md §7; it is
# a separate, deliberate step (it also reverts the bluez 5.88 pin bump).
set -eu

PHOSH_SESSION=/usr/share/wayland-sessions/phosh.desktop
SXMO_SESSION=/usr/share/wayland-sessions/swmo.desktop
HOME_DIR=/home/pmos

[ "$(id -u)" -eq 0 ] || { echo "run as root: sudo sh $0" >&2; exit 1; }

echo "== selecting the SXMO session (~/.session-mode -> phone)"
printf 'phone\n' > "$HOME_DIR/.session-mode"
chown pmos:pmos "$HOME_DIR/.session-mode"
tinydm-set-session -f -s "$SXMO_SESSION"

echo "== stopping tinydm and the Phosh session processes"
rc-service tinydm stop || true
pkill -TERM -u pmos -x phosh 2>/dev/null || true
pkill -TERM -u pmos -x phoc 2>/dev/null || true
pkill -TERM -u pmos -f '/usr/bin/phosh-session' 2>/dev/null || true
sleep 3
pkill -KILL -u pmos -x phosh 2>/dev/null || true
pkill -KILL -u pmos -x phoc 2>/dev/null || true
sleep 1

echo "== starting tinydm"
rc-service tinydm start

i=0
while [ "$i" -lt 30 ]; do
    if pgrep -x sway >/dev/null 2>&1; then
        echo "== SXMO is running (sway pid $(pgrep -x sway | tr '\n' ' '))"
        exit 0
    fi
    i=$((i + 1))
    sleep 1
done

echo "== SXMO did not come up within 30 s; check /home/pmos/.local/state/tinydm.log" >&2
exit 3
