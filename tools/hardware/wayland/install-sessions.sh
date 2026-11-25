#!/bin/sh
# GM1901: install the phone session (Sxmo on sway) and the desktop session
# (labwc), then remove the X11 stack (XFCE + Xorg).
#
# Run as root from the device console or over SSH:
#   sudo sh /tmp/install-sessions.sh 2>&1 | tee /tmp/install-sessions.log
#
# Nothing here touches partitions; it only changes the installed rootfs with
# apk. Removing Xorg means the installed M2 baseline (which keeps the Adreno
# GPU disabled in its device tree) will no longer have a graphical session
# unless a software renderer is used.
set -e

echo ">>> repositories"
cat /etc/apk/repositories
echo

echo ">>> apk update"
apk update

echo ">>> installing Sxmo (sway UI) and labwc"
apk add postmarketos-ui-sxmo-de-sway labwc

echo ">>> removing XFCE"
# shellcheck disable=SC2046
apk del $(apk info | grep -E '^xfce4' | tr '\n' ' ') 2>/dev/null || true

echo ">>> removing Xorg / xinit"
apk del xorg-server xorg-server-common xinit 2>/dev/null || true

echo ">>> leftover X11 packages:"
apk info | grep -iE '^(xorg|xfce|xinit)' || echo "  (none)"

echo ">>> session entries"
echo "  /usr/share/wayland-sessions:"
ls /usr/share/wayland-sessions/ 2>/dev/null || echo "  (absent)"
echo "  /usr/share/xsessions:"
ls /usr/share/xsessions/ 2>/dev/null || echo "  (absent)"

echo ">>> sxmo entry points"
ls -l /usr/bin/sxmo* 2>/dev/null | head -25 || echo "  (none)"

echo ">>> labwc / sway / Xwayland"
for b in labwc sway Xwayland foot wmenu-run; do
    printf '  %-12s %s\n' "$b" "$(command -v "$b" 2>/dev/null || echo '-')"
done

echo ">>> disk"
df -h / | tail -1

echo "DONE"
