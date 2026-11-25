#!/bin/sh
# install-desktop-packages.sh -- install the missing desktop applications.
# Run as root (owner, interactive password).
set -u

log() { echo "[pkgs] $*"; }
fail() { echo "[pkgs] FAILED: $*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || fail "must run as root"

PKGS="xfce4-terminal mousepad ristretto xfce4-screenshooter xarchiver \
thunar-archive-plugin unzip zip 7zip unrar-free \
firefox pavucontrol network-manager-applet blueman polkit-gnome \
udisks2 gvfs font-dejavu font-noto font-noto-emoji \
mpv atril galculator xfce4-notifyd xfce4-clipman-plugin \
xfce4-whiskermenu-plugin xfce4-taskmanager x11vnc"

log "installing: $PKGS"
apk add --no-cache $PKGS || fail "apk add failed"
log "done"

echo "--- installed versions"
for p in xfce4-terminal mousepad ristretto xfce4-screenshooter xarchiver firefox \
         pavucontrol network-manager-applet blueman polkit-gnome udisks2 gvfs \
         font-dejavu font-noto font-noto-emoji mpv atril galculator \
         xfce4-notifyd xfce4-clipman-plugin xfce4-whiskermenu-plugin \
         xfce4-taskmanager x11vnc; do
    v=$(apk info -e "$p" 2>/dev/null && apk info -v "$p" 2>/dev/null | head -1)
    printf '%-30s %s\n' "$p" "${v:-MISSING}"
done
echo "--- disk"; df -h / | tail -1
log "SUCCESS"
exit 0
