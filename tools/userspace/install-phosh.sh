#!/bin/sh
# GM1901 (OnePlus 7) — install the Phosh desktop on the postmarketOS rootfs.
#
# Run ON THE PHONE as root. The device has no passwordless sudo, so the owner
# runs this one command from an interactive shell (SSH or the tty1 console):
#
#     sudo sh /home/pmos/install-phosh.sh
#
# What it does
#   1. Preflight: no-flash boot guard, DRM card, free space, battery.
#   2. Records the boot_a fingerprint, /boot/boot.img hash, package set and the
#      active session before any change.
#   3. apk update.
#   4. One apk transaction: postmarketos-ui-phosh + GNOME work apps, plus the
#      bluez 5.88 pin bump. gnome-bluetooth (pulled by the Phosh stack) depends
#      on obexd-enhanced 5.88, which needs bluez 5.88; the image ships a stale
#      bluez 5.87 world pin, so without the bump the solver refuses the install
#      (the installed obexd-enhanced is already unsatisfied today).
#   5. Session wiring (see docs/phosh-install-plan.md §4): on this image tty1
#      runs autologin -> tinydm -> tinydm-run-session, which sources ~/.profile;
#      ~/.profile starts the script named by ~/.session-mode. So Phosh becomes
#      a new session mode ("phosh" -> ~/.phosh-session) and ~/.session-mode is
#      switched to it. The tinydm default session is set to Phosh too, and the
#      greetd service (enabled by the pmOS UI package) is kept out of the boot
#      runlevel so it cannot fight tinydm for the seat.
#      wlroots/phoc workarounds for the command-mode DSI panel are applied.
#   6. Restarts the display manager, waits for phosh/phoc, and on failure
#      restores the SXMO session automatically.
#   7. Re-checks boot_a and aborts (without touching the session) if it changed.
#
# Idempotent: re-running converges to the same package set and session.
# Everything is logged under /home/pmos/phosh-install/<UTC-stamp>/.
#
# Exit codes: 0 ok, 1 preflight/usage, 2 boot_a changed, 3 Phosh failed to start
# (SXMO already restored).
set -eu

LOG_ROOT=/home/pmos/phosh-install
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
LOG_DIR="$LOG_ROOT/$STAMP"
LOG="$LOG_DIR/install.log"

HOME_DIR=/home/pmos
PROFILE="$HOME_DIR/.profile"
SESSION_MODE="$HOME_DIR/.session-mode"
PHOSH_SCRIPT="$HOME_DIR/.phosh-session"
PHOSH_SESSION=/usr/share/wayland-sessions/phosh.desktop
SXMO_SESSION=/usr/share/wayland-sessions/swmo.desktop
BOOT_A=/dev/disk/by-partlabel/boot_a
BOOT_A_PREFIX_BYTES=67108864   # 64 MiB fingerprint of the Android boot image

# The exact set validated offline (see docs/phosh-install-plan.md §3).
PKGS="postmarketos-ui-phosh
      gnome-text-editor nautilus gnome-console gnome-calculator
      gnome-calendar gnome-clocks gnome-weather gnome-contacts
      calls callaudiod chatty loupe papers gnome-system-monitor
      gnome-disk-utility seahorse firefox-esr
      gnome-software gnome-software-plugin-apk2"

mkdir -p "$LOG_DIR"
chmod 755 "$LOG_ROOT" "$LOG_DIR" 2>/dev/null || true

# Log every command; progress lines also go to the terminal (fd 3), because
# fd 1/fd 2 are redirected to the log file.
exec 3>&1 1>>"$LOG" 2>&1
cp "$0" "$LOG_DIR/" 2>/dev/null || true

say() { echo "== $*"; echo "== $*" >&3; }
warn() { echo "WARN: $*"; echo "WARN: $*" >&3; }
die() { echo "ABORT: $*"; echo "ABORT: $*" >&3; exit "${2:-1}"; }
run() {
    set +e
    "$@" >>"$LOG" 2>&1
    rc=$?
    set -e
    if [ "$rc" -ne 0 ]; then
        echo "FAILED (rc=$rc): $*" >>"$LOG"
        echo "FAILED (rc=$rc): $*  — see $LOG" >&3
        exit "$rc"
    fi
}

[ "$(id -u)" -eq 0 ] || { echo "run as root: sudo sh $0 [--no-restart]" >&3; exit 1; }

# --no-restart: install and configure only; the current session keeps running
# and Phosh starts on the next display-manager restart or reboot.
RESTART_SESSION=1
for arg in "$@"; do
    case "$arg" in
        --no-restart) RESTART_SESSION=0 ;;
        -h|--help)
            echo "usage: sudo sh $0 [--no-restart]" >&3
            echo "  --no-restart  configure the Phosh session without restarting the display manager" >&3
            exit 0
            ;;
        *) echo "unknown argument: $arg (see --help)" >&3; exit 1 ;;
    esac
done

say "Phosh install on $(hostname) at $(date -u +%FT%TZ)"
say "log: $LOG"

# ---------------------------------------------------------------- preflight --
say "preflight"

grep -q 'deviceinfo_flash_kernel_on_update="false"' /etc/deviceinfo \
    || die "no-flash boot guard missing from /etc/deviceinfo (boot-deploy could flash boot_a)"

[ -c /dev/dri/card0 ] || die "no DRM card /dev/dri/card0"
[ -f "$PROFILE" ] || die "$PROFILE missing (unexpected image layout)"
[ -f "$SXMO_SESSION" ] || die "SXMO fallback session $SXMO_SESSION missing"

avail_kb=$(df -k / | awk 'NR==2 {print $4}')
[ "${avail_kb:-0}" -gt 3145728 ] || die "less than 3 GiB free on / (${avail_kb:-0} KiB)"
say "free on /: $((avail_kb / 1024)) MiB"

capacity=$(cat /sys/class/power_supply/qcom-battery/capacity 2>/dev/null || echo "?")
say "battery: ${capacity}% (no partition write expected; install only)"
[ "${capacity}" = "?" ] || [ "${capacity}" -ge 30 ] || warn "battery below 30%"

# --------------------------------------------------------------- before state --
say "recording before state"

run sh -c "apk list -I 2>/dev/null | sort > '$LOG_DIR/packages-before.txt' || true"
run sh -c "cat /etc/apk/world > '$LOG_DIR/world-before.txt'"
run sh -c "sha256sum /boot/boot.img > '$LOG_DIR/boot-img-before.sha256' 2>/dev/null || true"
run sh -c "stat -c '%n %s %y' /boot/boot.img >> '$LOG_DIR/boot-img-before.sha256' 2>/dev/null || true"
run sh -c "readlink -f /var/lib/tinydm/default-session.desktop > '$LOG_DIR/tinydm-session-before.txt' 2>/dev/null || true"
run sh -c "cat '$SESSION_MODE' > '$LOG_DIR/session-mode-before.txt' 2>/dev/null || true"
run sh -c "cat /proc/sys/kernel/random/boot_id > '$LOG_DIR/boot-id.txt'"
run sh -c "uname -a > '$LOG_DIR/uname.txt'; cat /etc/os-release > '$LOG_DIR/os-release.txt'"
run sh -c "head -c $BOOT_A_PREFIX_BYTES '$BOOT_A' | sha256sum > '$LOG_DIR/boot-a-before.sha256'"

# ------------------------------------------------------------------ packages --
say "apk update"
run apk update

# bluez pin bump: latest repository version of the three pinned bluez packages,
# installed in the same transaction as the Phosh stack.
bluez_ver=$(apk policy bluez 2>/dev/null | awk '$1 ~ /^[0-9]/ {v=$1} END {sub(":", "", v); print v}')
[ -n "$bluez_ver" ] || die "could not determine the repository bluez version"
say "bluez pin bump to $bluez_ver (required by gnome-bluetooth -> obexd-enhanced)"

say "installing Phosh, GNOME apps and bluez $bluez_ver"
# --force-overwrite: postmarketos-ui-phosh ships usr/share/applications/
# mimeapps.list, which sxmo-utils also owns (observed file conflict on the
# first run: "trying to overwrite ... owned by sxmo-utils"). The file holds
# default MIME associations; the Phosh version is intended while Phosh is the
# active UI, and `apk fix sxmo-utils` restores the SXMO one on rollback.
# shellcheck disable=SC2086
run apk add --no-interactive --force-overwrite $PKGS \
    "bluez=$bluez_ver" "bluez-libs=$bluez_ver" "bluez-openrc=$bluez_ver"

# -------------------------------------------------------------- post-install --
say "configuring the session"

# The pmOS Phosh UI package enables greetd. This is a single-seat phone with
# tinydm autologin already validated, so keep tinydm and drop greetd from the
# boot runlevel (greetd would fight tinydm for the seat).
rc-update del greetd default >>"$LOG" 2>&1 || true
rc-update show default | grep -q '^ *tinydm ' || die "tinydm is not in the default runlevel"

# wlroots/phoc workarounds for the command-mode DSI panel: the atomic path
# leaves the panel frozen and the cursor plane renders as a stripe (same
# workarounds as the validated SXMO session). Kept in the tinydm hook directory
# so they also apply if the tinydm default session is used directly.
mkdir -p /etc/tinydm.d/env-wayland.d
cat > /etc/tinydm.d/env-wayland.d/50-guacamoleb-phosh.sh <<'EOF'
# GM1901 command-mode DSI panel: wlroots atomic commit freezes the panel and
# the hardware cursor plane renders as a stripe (see docs/phosh-install-plan.md).
export WLR_DRM_NO_ATOMIC=1
export WLR_NO_HARDWARE_CURSORS=1
# Firefox under the Phosh/Wayland session.
export MOZ_ENABLE_WAYLAND=1
EOF

# The real launcher on this image: ~/.profile (sourced by tinydm-run-session)
# starts the script named by ~/.session-mode. Add a "phosh" mode.
if ! grep -q 'phosh) .*\.phosh-session' "$PROFILE"; then
    awk '
        { print }
        /phone\).*\.sxmo-session/ {
            print "        phosh)         echo \"$HOME/.phosh-session\" ;;"
        }
    ' "$PROFILE" > "$PROFILE.new"
    mv "$PROFILE.new" "$PROFILE"
    chown pmos:pmos "$PROFILE"
    chmod 644 "$PROFILE"
fi
grep -q 'phosh) .*\.phosh-session' "$PROFILE" || die "could not add the phosh case to $PROFILE"

cat > "$PHOSH_SCRIPT" <<'EOF'
#!/bin/sh
# Phosh session for the OnePlus 7 (GM1901). Started by ~/.profile on tty1 when
# ~/.session-mode is "phosh" (or by tinydm via phosh.desktop).
#
# The command-mode DSI panel stays frozen on the wlroots atomic commit path and
# renders the hardware cursor as a stripe, so force the same workarounds the
# validated SXMO session uses. Firefox must run on Wayland.
export WLR_DRM_NO_ATOMIC=1
export WLR_NO_HARDWARE_CURSORS=1
export MOZ_ENABLE_WAYLAND=1
export XDG_CURRENT_DESKTOP=Phosh:GNOME
export XDG_SESSION_TYPE=wayland

# A session that exits is restarted by tinydm; keep its stderr for diagnosis.
exec phosh-session 2> "$HOME/.phosh-session.log"
EOF
chmod 755 "$PHOSH_SCRIPT"
chown pmos:pmos "$PHOSH_SCRIPT"

printf 'phosh\n' > "$SESSION_MODE"
chown pmos:pmos "$SESSION_MODE"

run tinydm-set-session -f -s "$PHOSH_SESSION"
say "session mode: $(cat "$SESSION_MODE")"
say "tinydm session: $(readlink -f /var/lib/tinydm/default-session.desktop)"
say "fallback: set ~/.session-mode to 'phone' or run /home/pmos/phosh-rollback.sh"

# ------------------------------------------------------------- after state --
say "recording after state"

run sh -c "apk list -I 2>/dev/null | sort > '$LOG_DIR/packages-after.txt'"
run sh -c "cat /etc/apk/world > '$LOG_DIR/world-after.txt'"
run sh -c "sha256sum /boot/boot.img > '$LOG_DIR/boot-img-after.sha256' 2>/dev/null || true"
run sh -c "stat -c '%n %s %y' /boot/boot.img >> '$LOG_DIR/boot-img-after.sha256' 2>/dev/null || true"
run sh -c "head -c $BOOT_A_PREFIX_BYTES '$BOOT_A' | sha256sum > '$LOG_DIR/boot-a-after.sha256'"

before_a=$(cut -d' ' -f1 "$LOG_DIR/boot-a-before.sha256")
after_a=$(cut -d' ' -f1 "$LOG_DIR/boot-a-after.sha256")
[ -n "$before_a" ] && [ "$before_a" = "$after_a" ] \
    || die "boot_a fingerprint changed during install ($before_a -> $after_a); session NOT switched. Do not flash; investigate /boot and boot-deploy first." 2
say "boot_a unchanged: $after_a"
say "/boot/boot.img: $(cut -d' ' -f1 "$LOG_DIR/boot-img-after.sha256") (rebuilt in /boot only; no flash)"

# --------------------------------------------------------- session restart --
if [ "$RESTART_SESSION" -eq 0 ]; then
    say "configured for Phosh; NOT restarting the display manager (--no-restart)"
    say "start Phosh now with: sudo rc-service tinydm restart   (or on the next reboot)"
    chown -R pmos:pmos "$LOG_ROOT" 2>/dev/null || true
    exit 0
fi

kill_session_procs() {
    pkill -TERM -u pmos -x phosh 2>/dev/null || true
    pkill -TERM -u pmos -x phoc 2>/dev/null || true
    pkill -TERM -u pmos -f '/usr/bin/phosh-session' 2>/dev/null || true
    pkill -TERM -u pmos -f '/home/pmos/.sxmo-session' 2>/dev/null || true
    pkill -TERM -u pmos -f 'sxmo_swayinit.sh' 2>/dev/null || true
    pkill -TERM -u pmos -f '/home/pmos/.config/sxmo/sway' 2>/dev/null || true
    pkill -TERM -u pmos -x sway 2>/dev/null || true
    pkill -TERM -u pmos -x swaybar 2>/dev/null || true
    pkill -TERM -u pmos -x swaybg 2>/dev/null || true
    pkill -TERM -u pmos -x swayidle 2>/dev/null || true
    pkill -TERM -u pmos -x sxmobar 2>/dev/null || true
    pkill -TERM -u pmos -f 'sxmo_aligned_sleep' 2>/dev/null || true
    sleep 2
    pkill -KILL -u pmos -x phosh 2>/dev/null || true
    pkill -KILL -u pmos -x phoc 2>/dev/null || true
    pkill -KILL -u pmos -f '/home/pmos/.sxmo-session' 2>/dev/null || true
    pkill -KILL -u pmos -f 'sxmo_swayinit.sh' 2>/dev/null || true
    pkill -KILL -u pmos -f '/home/pmos/.config/sxmo/sway' 2>/dev/null || true
    pkill -KILL -u pmos -x sway 2>/dev/null || true
    sleep 1
}

start_session() {
    rc-service tinydm stop >>"$LOG" 2>&1 || true
    kill_session_procs
    rc-service tinydm start >>"$LOG" 2>&1 || true
}

say "restarting the display manager into Phosh"
start_session

i=0
while [ "$i" -lt 60 ]; do
    if pgrep -x phosh >/dev/null 2>&1 && pgrep -x phoc >/dev/null 2>&1; then
        break
    fi
    i=$((i + 1))
    sleep 1
done

if pgrep -x phosh >/dev/null 2>&1; then
    say "Phosh is running: phosh=$(pgrep -x phosh | tr '\n' ' ') phoc=$(pgrep -x phoc | tr '\n' ' ')"
    rc-status default 2>/dev/null | sed -n '1,40p' >>"$LOG" || true
    say "installed packages: $(apk list -I 2>/dev/null | wc -l)"
    say "DONE — Phosh session active; SXMO stays available as the fallback."
    chown -R pmos:pmos "$LOG_ROOT" 2>/dev/null || true
    exit 0
fi

# --------------------------------------------------------------- fallback --
say "Phosh did not start within 60 s — restoring the SXMO session"
printf 'phone\n' > "$SESSION_MODE"
chown pmos:pmos "$SESSION_MODE"
run tinydm-set-session -f -s "$SXMO_SESSION"
start_session
cp "$HOME_DIR/.local/state/tinydm.log.old" "$LOG_DIR/tinydm-phosh-attempt.log" 2>/dev/null || true
cp "$HOME_DIR/.local/state/tinydm.log" "$LOG_DIR/tinydm.log" 2>/dev/null || true
cp "$HOME_DIR/.phosh-session.log" "$LOG_DIR/" 2>/dev/null || true

i=0
while [ "$i" -lt 30 ]; do
    pgrep -x sway >/dev/null 2>&1 && break
    i=$((i + 1))
    sleep 1
done
if pgrep -x sway >/dev/null 2>&1; then
    say "SXMO restored: sway pid $(pgrep -x sway | tr '\n' ' ')"
else
    say "WARNING: SXMO did not come up within 30 s; see $LOG_DIR/tinydm.log"
fi
say "Phosh attempt log: $LOG_DIR/tinydm-phosh-attempt.log"
chown -R pmos:pmos "$LOG_ROOT" 2>/dev/null || true
exit 3
