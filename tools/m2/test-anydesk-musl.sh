#!/bin/sh
# Test whether AnyDesk arm64 can run on musl/Alpine via gcompat (container test).
set -u
cd /tmp
if [ ! -f ad.tar.gz ]; then
    apk add --no-cache curl tar file binutils >/dev/null 2>&1
    curl -fsSL -o ad.tar.gz https://download.anydesk.com/rpi/anydesk-8.1.1-arm64.tar.gz || exit 1
fi
rm -rf ad; mkdir ad; tar xzf ad.tar.gz -C ad
BIN=$(find ad -maxdepth 2 -type f -name anydesk | head -1)
echo "binary=$BIN"

echo "=== install gcompat + musl GUI dependency set ==="
apk add --no-cache gcompat gtk+3.0 gdk-pixbuf pango cairo glib libx11 libxcb \
    libxi libxrandr libxtst libxext libxfixes libxdamage libxkbfile libevdev \
    wayland libepoxy eudev-libs fontconfig libxrender polkit libxkbcommon \
    libstdc++ elogind 2>&1 | tail -5

echo "=== library presence ==="
for l in libsystemd.so.0 libstdc++.so.6 libgtk-3.so.0 libgdk-3.so.0 libX11.so.6 \
         libxkbcommon.so.0 libevdev.so.2 libepoxy.so.0 libudev.so.1 libxkbfile.so.1 \
         libwayland-client.so.0 ld-linux-aarch64.so.1; do
    p=$(../../../usr/lib/$l 2>/dev/null; ls /usr/lib/$l 2>/dev/null; ls /lib/$l 2>/dev/null)
    printf '%-28s %s\n' "$l" "${p:-MISSING}"
done

echo "=== run: anydesk --version (timeout 20) ==="
timeout 20 "$BIN" --version 2>&1 | head -20
echo "rc=$?"
echo "=== run: anydesk --help (timeout 20) ==="
timeout 20 "$BIN" --help 2>&1 | head -20
echo "rc_help=$?"
echo DONE
