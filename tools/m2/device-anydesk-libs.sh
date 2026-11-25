#!/bin/sh
# READ-ONLY: check libraries AnyDesk needs and simulate the desktop package set.
echo "=== TIME ==="; date -u
echo
echo "=== LIBRARIES NEEDED BY ANYDESK (musl side) ==="
for l in libgtk-3.so.0 libgdk-3.so.0 libpangocairo-1.0.so.0 libpango-1.0.so.0 \
         libcairo.so.2 libgdk_pixbuf-2.0.so.0 libgio-2.0.so.0 libgobject-2.0.so.0 \
         libglib-2.0.so.0 libX11-xcb.so.1 libX11.so.6 libxcb.so.1 \
         libpolkit-gobject-1.so.0 libxcb-shm.so.0 libxkbcommon.so.0 libXi.so.6 \
         libXrandr.so.2 libXtst.so.6 libXext.so.6 libXfixes.so.3 libXdamage.so.1 \
         libxkbfile.so.1 libevdev.so.2 libwayland-client.so.0 libepoxy.so.0 \
         libudev.so.1 libfontconfig.so.1 libXrender.so.1 libsystemd.so.0 \
         libstdc++.so.6 libgcc_s.so.1 libc.so.6 ld-linux-aarch64.so.1; do
    found=""
    for d in /usr/lib /lib; do
        [ -e "$d/$l" ] && { found="$d/$l"; break; }
    done
    printf '%-30s %s\n' "$l" "${found:-MISSING}"
done
echo
echo "=== APK SIMULATE: desktop set (download size) ==="
apk add --simulate --no-progress \
    xfce4-terminal mousepad ristretto xfce4-screenshooter xarchiver \
    thunar-archive-plugin unzip zip 7zip unrar-free \
    firefox pavucontrol network-manager-applet blueman polkit-gnome \
    udisks2 gvfs font-dejavu font-noto font-noto-emoji \
    mpv atril galculator xfce4-notifyd xfce4-clipman-plugin \
    xfce4-whiskermenu-plugin xfce4-taskmanager 2>&1 | tail -25
echo
echo "=== APK SIMULATE: anydesk compatibility libs ==="
apk add --simulate --no-progress gcompat libstdc++ libxkbfile libxdamage libxi \
    libxrandr libxtst libxfixes libxext libxrender libepoxy libevdev wayland \
    eudev-libs fontconfig libxkbcommon 2>&1 | tail -12
echo
echo "=== CURRENT SIZE ==="
df -h / | tail -1
apk info -s 2>/dev/null | head -2
echo DONE
