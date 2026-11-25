#!/bin/sh
# Test AnyDesk with gcompat + libsystemd stub + a real D-Bus session (+Xvfb).
set -u
cd /tmp
apk add --no-cache gcc musl-dev binutils curl tar file dbus dbus-x11 xvfb >/dev/null 2>&1
if [ ! -f ad.tar.gz ]; then
    curl -fsSL -o ad.tar.gz https://download.anydesk.com/rpi/anydesk-8.1.1-arm64.tar.gz || exit 1
fi
rm -rf ad; mkdir ad; tar xzf ad.tar.gz -C ad
BIN=$(find ad -maxdepth 2 -type f -name anydesk | head -1)

cat > stub.c <<'EOF'
int sd_listen_fds(int unset_environment) { (void)unset_environment; return 0; }
int sd_is_socket(int fd, int family, int type, int listening) {
    (void)fd; (void)family; (void)type; (void)listening; return 0;
}
EOF
gcc -shared -fPIC -O2 -Wl,-soname,libsystemd.so.0 -o libsystemd.so.0 stub.c && strip libsystemd.so.0

apk add --no-cache gcompat gtk+3.0 gdk-pixbuf pango cairo glib libx11 libxcb \
    libxi libxrandr libxtst libxext libxfixes libxdamage libxkbfile libevdev \
    wayland libepoxy eudev-libs fontconfig libxrender polkit libxkbcommon \
    libstdc++ >/dev/null 2>&1
install -m 0755 libsystemd.so.0 /usr/lib/libsystemd.so.0

echo "=== Xvfb + dbus session: anydesk --version ==="
Xvfb :99 -screen 0 1280x1024x24 >/tmp/xvfb.log 2>&1 &
XVFB_PID=$!
sleep 2
DBUS_SESSION_BUS_ADDRESS="" timeout 30 dbus-run-session -- sh -c '
    echo "bus=$DBUS_SESSION_BUS_ADDRESS"
    export DISPLAY=:99
    timeout 20 "'"$BIN"'" --version 2>&1 | head -10
    echo "rc=$?"
    echo "--- get-id attempt"
    timeout 20 "'"$BIN"'" --get-id 2>&1 | head -5
    echo "rc_getid=$?"
' 2>&1 | head -40
echo "=== local socket check ==="
ls -la /tmp/.X11-unix 2>/dev/null
kill $XVFB_PID 2>/dev/null
echo DONE
