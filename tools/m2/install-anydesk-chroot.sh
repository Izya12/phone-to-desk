#!/bin/sh
# install-anydesk-chroot.sh -- install AnyDesk inside a Debian arm64 chroot.
#
# AnyDesk ships only glibc builds; Alpine/musl cannot run it natively (verified:
# gcompat + libsystemd stub loads the binary but GLib/GIO aborts). A minimal
# Debian rootfs is used as a glibc environment; AnyDesk runs as user pmos
# against the host X server (:0) and the live XFCE session.
#
# Run as root (owner, interactive password). Expects the staged payload:
#   /tmp/anydesk-bundle/anydesk
#   /tmp/anydesk-bundle/debian-rootfs.tar.gz
set -u

BUNDLE=/tmp/anydesk-bundle
ROOT=/opt/debian
log() { echo "[anydesk] $*"; }
fail() { echo "[anydesk] FAILED: $*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || fail "must run as root"
[ -f "$BUNDLE/anydesk" ] || fail "missing $BUNDLE/anydesk"
[ -f "$BUNDLE/debian-rootfs.tar.gz" ] || fail "missing $BUNDLE/debian-rootfs.tar.gz"

# --- Debian rootfs -----------------------------------------------------------
if [ -x "$ROOT/bin/sh" ]; then
    log "Debian rootfs already present at $ROOT (reusing)"
else
    log "extracting Debian arm64 rootfs to $ROOT (about 100 MB)"
    mkdir -p "$ROOT"
    tar xzf "$BUNDLE/debian-rootfs.tar.gz" -C "$ROOT" || fail "rootfs extraction failed"
    [ -x "$ROOT/bin/sh" ] || fail "extracted rootfs has no /bin/sh"
fi

# pmos user inside the chroot (same uid/gid as the host user)
grep -q '^pmos:' "$ROOT/etc/passwd" 2>/dev/null || \
    echo 'pmos:x:10000:10000:pmos:/home/pmos:/bin/sh' >> "$ROOT/etc/passwd"
grep -q '^pmos:' "$ROOT/etc/group" 2>/dev/null || \
    echo 'pmos:x:10000:' >> "$ROOT/etc/group"

cp /etc/resolv.conf "$ROOT/etc/resolv.conf" 2>/dev/null || true

# --- bind mounts -------------------------------------------------------------
for d in proc sys dev dev/pts run tmp home; do mkdir -p "$ROOT/$d"; done
mountpoint -q "$ROOT/proc"   || mount -t proc proc "$ROOT/proc"            2>/dev/null
mountpoint -q "$ROOT/sys"    || mount --bind /sys "$ROOT/sys"              2>/dev/null
mountpoint -q "$ROOT/dev"    || mount --bind /dev "$ROOT/dev"              2>/dev/null
mountpoint -q "$ROOT/dev/pts"|| mount --bind /dev/pts "$ROOT/dev/pts"      2>/dev/null
mountpoint -q "$ROOT/run"    || mount --bind /run "$ROOT/run"              2>/dev/null
mountpoint -q "$ROOT/tmp"    || mount --bind /tmp "$ROOT/tmp"              2>/dev/null
mountpoint -q "$ROOT/home"   || mount --bind /home "$ROOT/home"            2>/dev/null
log "chroot bind mounts ready"

# --- Debian dependency set for the AnyDesk binary ----------------------------
log "installing Debian glibc/GTK dependencies (network, a few minutes)"
chroot "$ROOT" /bin/sh -c '
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq || exit 1
apt-get install -y -qq --no-install-recommends \
    libgtk-3-0t64 libgdk-pixbuf-2.0-0 libpangocairo-1.0-0 libpango-1.0-0 \
    libcairo2 libglib2.0-0t64 libx11-6 libx11-xcb1 libxcb1 libxcb-shm0 \
    libpolkit-gobject-1-0 libxkbcommon0 libxi6 libxrandr2 libxtst6 libxext6 \
    libxfixes3 libxdamage1 libxkbfile1 libevdev2 libwayland-client0 libepoxy0 \
    libudev1 libfontconfig1 libxrender1 libsystemd0 libstdc++6 libgcc-s1 \
    util-linux ca-certificates || exit 1
' || fail "apt dependency install failed"

# --- AnyDesk binary ----------------------------------------------------------
install -d -m 0755 "$ROOT/opt/anydesk"
install -m 0755 "$BUNDLE/anydesk" "$ROOT/opt/anydesk/anydesk" || fail "cannot install AnyDesk binary"
log "AnyDesk binary installed: $ROOT/opt/anydesk/anydesk"

# --- launcher (root service; drops to pmos against the live X session) -------
cat > /usr/local/sbin/anydesk-start <<'LAUNCHER'
#!/bin/sh
# Start AnyDesk from the Debian chroot inside the active XFCE session (pmos).
set -u
ROOT=/opt/debian
[ -x "$ROOT/opt/anydesk/anydesk" ] || exit 1

for d in proc sys dev dev/pts run tmp home; do mkdir -p "$ROOT/$d"; done
mountpoint -q "$ROOT/proc"    || mount -t proc proc "$ROOT/proc"        2>/dev/null
mountpoint -q "$ROOT/sys"     || mount --bind /sys "$ROOT/sys"          2>/dev/null
mountpoint -q "$ROOT/dev"     || mount --bind /dev "$ROOT/dev"          2>/dev/null
mountpoint -q "$ROOT/dev/pts" || mount --bind /dev/pts "$ROOT/dev/pts"  2>/dev/null
mountpoint -q "$ROOT/run"     || mount --bind /run "$ROOT/run"          2>/dev/null
mountpoint -q "$ROOT/tmp"     || mount --bind /tmp "$ROOT/tmp"          2>/dev/null
mountpoint -q "$ROOT/home"    || mount --bind /home "$ROOT/home"        2>/dev/null

# wait up to 180 s for the XFCE session's X server
i=0
while [ "$i" -lt 180 ]; do
    [ -S /tmp/.X11-unix/X0 ] && pgrep -u 10000 -f xfce4-session >/dev/null 2>&1 && break
    i=$((i + 1)); sleep 1
done
[ -S /tmp/.X11-unix/X0 ] || { echo "[anydesk-start] no X display" >&2; exit 1; }

# inherit the session's XAUTHORITY / D-Bus address from xfce4-session
SESSION_PID=$(pgrep -u 10000 -f xfce4-session 2>/dev/null | head -1)
XAUTH="/home/pmos/.Xauthority"
DBUS=""
if [ -n "${SESSION_PID:-}" ]; then
    XAUTH=$(tr '\0' '\n' < "/proc/$SESSION_PID/environ" 2>/dev/null | sed -n 's/^XAUTHORITY=//p' | head -1)
    DBUS=$(tr '\0' '\n' < "/proc/$SESSION_PID/environ" 2>/dev/null | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p' | head -1)
    [ -n "$XAUTH" ] || XAUTH="/home/pmos/.Xauthority"
fi

export DISPLAY=:0 XAUTHORITY="$XAUTH" HOME=/home/pmos USER=pmos LOGNAME=pmos
export XDG_RUNTIME_DIR=/run/user/10000
[ -n "$DBUS" ] && export DBUS_SESSION_BUS_ADDRESS="$DBUS"

exec chroot "$ROOT" /usr/bin/setpriv --reuid=10000 --regid=10000 --init-groups \
    /opt/anydesk/anydesk
LAUNCHER
chmod 0755 /usr/local/sbin/anydesk-start
log "launcher installed: /usr/local/sbin/anydesk-start"

# --- autostart at boot (OpenRC local.d) -------------------------------------
cat > /etc/local.d/anydesk.start <<'AUTOSTART'
#!/bin/sh
# Start AnyDesk in the user session once X is up (background, optional).
/usr/local/sbin/anydesk-start >/var/log/anydesk-start.log 2>&1 &
exit 0
AUTOSTART
chmod 0755 /etc/local.d/anydesk.start
log "boot autostart installed: /etc/local.d/anydesk.start"

# --- headless smoke test inside the chroot ----------------------------------
log "smoke test: anydesk --version (headless, glibc)"
chroot "$ROOT" /opt/anydesk/anydesk --version 2>&1 | head -5 || true

log "SUCCESS: AnyDesk chroot installed."
log "start now:   sudo /usr/local/sbin/anydesk-start &"
log "stop:        pkill -f /opt/anydesk/anydesk"
log "uninstall:   rm -f /usr/local/sbin/anydesk-start /etc/local.d/anydesk.start; rm -rf /opt/debian"
exit 0
