#!/bin/sh
# Build a minimal libsystemd.so.0 stub (musl aarch64) and test AnyDesk with it.
set -u
cd /tmp
apk add --no-cache gcc musl-dev binutils curl tar file >/dev/null 2>&1
if [ ! -f ad.tar.gz ]; then
    curl -fsSL -o ad.tar.gz https://download.anydesk.com/rpi/anydesk-8.1.1-arm64.tar.gz || exit 1
fi
rm -rf ad; mkdir ad; tar xzf ad.tar.gz -C ad
BIN=$(find ad -maxdepth 2 -type f -name anydesk | head -1)

cat > stub.c <<'EOF'
/* Minimal libsystemd stub: AnyDesk only needs these two SD_NOTIFY helpers. */
int sd_listen_fds(int unset_environment) { (void)unset_environment; return 0; }
int sd_is_socket(int fd, int family, int type, int listening) {
    (void)fd; (void)family; (void)type; (void)listening; return 0;
}
EOF
gcc -shared -fPIC -O2 -Wl,-soname,libsystemd.so.0 -o libsystemd.so.0 stub.c || { echo STUB_BUILD_FAIL; exit 1; }
strip libsystemd.so.0 2>/dev/null || true
echo "stub: $(file libsystemd.so.0)"
readelf -d libsystemd.so.0 | grep -E 'SONAME|NEEDED' || true
echo "symbols: $(nm -D --defined-only libsystemd.so.0 2>/dev/null | awk '{print $3}' | tr '\n' ' ')"

apk add --no-cache gcompat gtk+3.0 gdk-pixbuf pango cairo glib libx11 libxcb \
    libxi libxrandr libxtst libxext libxfixes libxdamage libxkbfile libevdev \
    wayland libepoxy eudev-libs fontconfig libxrender polkit libxkbcommon \
    libstdc++ >/dev/null 2>&1

install -m 0755 libsystemd.so.0 /usr/lib/libsystemd.so.0
echo "=== anydesk --version with stub ==="
timeout 20 "$BIN" --version 2>&1 | head -15
echo "rc=$?"
echo "=== anydesk --help with stub ==="
timeout 20 "$BIN" --help 2>&1 | head -25
echo "rc_help=$?"
echo "=== anydesk startup smoke (no X expected to fail; check libs/relocations only) ==="
timeout 15 "$BIN" --service --help 2>&1 | head -15
echo "rc_service_help=$?"
echo "DONE"
