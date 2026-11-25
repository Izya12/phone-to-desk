#!/bin/sh
# READ-ONLY: check which candidate desktop packages exist in the Alpine repos.
for p in xfce4-terminal mousepad ristretto xfce4-screenshooter xarchiver \
         firefox chromium firefox-esr network-manager-applet blueman \
         pavucontrol polkit-gnome xfce-polkit udisks2 gvfs ttf-dejavu \
         font-noto font-noto-emoji mpv atril galculator xfce4-notifyd \
         xfce4-clipman-plugin xfce4-whiskermenu-plugin unzip zip p7zip unrar \
         gcompat x11vnc tigervnc; do
    found=$(apk search -q -e "$p" 2>/dev/null | head -1)
    if [ -n "$found" ]; then printf '%-30s %s\n' "$p" "$found"; else printf '%-30s MISSING\n' "$p"; fi
done
