#!/bin/sh
# install-xfce-autostart-root.sh -- enable XFCE autostart on the local console.
#
# Run as root (piped through sudo from the host by the owner):
#   type tools/m2/install-xfce-autostart-root.sh | ssh -t ... "sudo sh -s"
#
# Change: /etc/inittab tty1 getty -> util-linux agetty with autologin for pmos.
# The user-side files (~/.profile, ~/.xinitrc, ~/.xfce-session) start X and
# XFCE for tty1 only; SSH logins are unaffected.
#
# Safety: backs up /etc/inittab, validates the result, reloads busybox init with
# SIGHUP, and rolls back automatically if any check fails. Idempotent.
set -u

INITTAB=/etc/inittab
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP="$INITTAB.bak-xfce-$STAMP"
BACKUP_DONE=0

log() { echo "[xfce-autostart] $*"; }
fail() {
    echo "[xfce-autostart] FAILED: $*" >&2
    if [ "$BACKUP_DONE" = "1" ] && [ -f "$BACKUP" ]; then
        cp -p "$BACKUP" "$INITTAB" && echo "[xfce-autostart] ROLLBACK: $INITTAB restored from $BACKUP" >&2
        kill -HUP 1 2>/dev/null || true
    fi
    exit 1
}

[ "$(id -u)" = "0" ] || fail "must run as root"

# --- preconditions -----------------------------------------------------------
[ -f "$INITTAB" ] || fail "missing $INITTAB"
[ -x /sbin/agetty ] || fail "missing /sbin/agetty (util-linux)"
[ -f /home/pmos/.profile ] || fail "missing /home/pmos/.profile (run deploy-xfce-user-files.ps1)"
[ -x /home/pmos/.xinitrc ] || fail "missing /home/pmos/.xinitrc"
[ -x /home/pmos/.xfce-session ] || fail "missing /home/pmos/.xfce-session"
[ -x /usr/sbin/xterm ] || fail "missing xterm"

if grep -q '^tty1::respawn:/sbin/agetty -a pmos -J tty1 38400 linux$' "$INITTAB"; then
    log "already configured; nothing to change"
    exit 0
fi
grep -q '^tty1::respawn:/sbin/getty 38400 tty1$' "$INITTAB" || \
    fail "unexpected tty1 line: $(grep '^tty1::' "$INITTAB" | head -1)"

# --- apply -------------------------------------------------------------------
cp -p "$INITTAB" "$BACKUP" || fail "cannot back up $INITTAB"
BACKUP_DONE=1
log "backup: $BACKUP"

sed -i 's|^tty1::respawn:/sbin/getty 38400 tty1$|tty1::respawn:/sbin/agetty -a pmos -J tty1 38400 linux|' "$INITTAB" || \
    fail "sed failed"

# --- validate ----------------------------------------------------------------
[ "$(grep -c '^tty1::respawn:' "$INITTAB")" = "1" ] || fail "tty1 entry count is not 1"
grep -q '^tty1::respawn:/sbin/agetty -a pmos -J tty1 38400 linux$' "$INITTAB" || fail "tty1 entry not as expected"
for t in 2 3 4 5 6; do
    grep -q "^tty$t::respawn:/sbin/getty 38400 tty$t$" "$INITTAB" || fail "tty$t entry changed"
done
grep -q '^::sysinit:/sbin/openrc sysinit$' "$INITTAB" || fail "sysinit entry changed"
grep -q '^::wait:/sbin/openrc default$' "$INITTAB" || fail "default runlevel entry changed"
grep -q '^::shutdown:/sbin/openrc shutdown$' "$INITTAB" || fail "shutdown entry changed"
log "inittab validated"

# --- reload busybox init -----------------------------------------------------
kill -HUP 1 || fail "cannot signal init"
log "init reloaded (SIGHUP); agetty autologin will start XFCE on tty1"
log "rollback: cp -p $BACKUP $INITTAB && kill -HUP 1"
log "DONE"
exit 0
