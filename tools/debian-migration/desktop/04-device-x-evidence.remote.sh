#!/bin/bash
# ---------------------------------------------------------------------------
# 04-device-x-evidence.remote.sh -- READ-ONLY evidence about the currently
# proven XFCE/Xorg session on the GM1901 (postmarketOS + M2 kernel boot).
#
# It is streamed over SSH via `bash -s` and performs NO writes, NO installs,
# NO reboots and does not change any X/DPMS/screen state (only `xset q` reads).
# ---------------------------------------------------------------------------
set -u
export PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin

hr() { echo; echo "=============================================================="; echo "== $*"; echo "=============================================================="; }

hr "TIME / KERNEL / DEVICE"
date -u
uptime
uname -a
echo "kernel: $(uname -r)"
[ -r /proc/device-tree/model ] && { printf 'model: '; tr -d '\0' < /proc/device-tree/model; echo; }
id
echo "--- relevant cmdline tokens (panel / DRM) ---"
tr ' ' '\n' < /proc/cmdline | grep -E 'dsi_display0|panel_type|msm_drm|androidboot\.project_codename|androidboot\.slot' || true

hr "XORG PROCESSES"
ps aux 2>/dev/null | grep -E '[X]org|[x]fce4-session|[x]fwm4|[x]fsettingsd|[x]fce4-panel|[x]fdesktop|[x]fce4-power-manager|[x]term' | head -20
XPID=$(pgrep -x Xorg 2>/dev/null | head -1)
echo "Xorg pid: ${XPID:-none}"
if [ -n "${XPID:-}" ]; then
  echo "--- Xorg argv ---"
  tr '\0' ' ' < "/proc/$XPID/cmdline"; echo
  echo "--- env of Xorg (non-secret subset) ---"
  tr '\0' '\n' < "/proc/$XPID/environ" 2>/dev/null | grep -E '^(DISPLAY|XAUTHORITY|XDG_SESSION_TYPE|XDG_SEAT|XDG_VTNR)=' || true
  echo "--- libraries mapped into the X server (unique basenames, X/DRM/GL related) ---"
  awk '{print $6}' "/proc/$XPID/maps" 2>/dev/null | grep -E 'lib(X|GL|EGL|gbm|drm|epoxy|xkb|input|pixman|glamor)' | xargs -r -n1 basename 2>/dev/null | sort -u
  echo "--- fd/tty context ---"
  ls -l "/proc/$XPID/fd/0" "/proc/$XPID/fd/1" "/proc/$XPID/fd/2" 2>/dev/null
fi
SPID=$(pgrep -f 'xfce4-session' 2>/dev/null | head -1)
echo "xfce4-session pid: ${SPID:-none}"
if [ -n "${SPID:-}" ]; then
  echo "--- xfce4-session env subset (proves the session bus + DISPLAY) ---"
  tr '\0' '\n' < "/proc/$SPID/environ" 2>/dev/null | grep -E '^(DISPLAY|DBUS_SESSION_BUS_ADDRESS|XDG_SESSION_TYPE|XDG_RUNTIME_DIR|DESKTOP_SESSION|GTK_|XDG_CURRENT_DESKTOP|LANG)=' | sed 's/\(DBUS_SESSION_BUS_ADDRESS=[^;]*\).*/\1/'
fi

hr "LIVE X SERVER STATE (read-only: xset q)"
DISPLAY=:0 xset q 2>&1 | head -60
echo "--- rc=$? ---"
echo
echo "--- X screen dimensions: try every client tool that may exist ---"
for t in xdpyinfo xrandr xwininfo glxinfo xdriinfo xinput xrandr-probe; do
  if command -v "$t" >/dev/null 2>&1; then echo "  $t: PRESENT -> $(command -v "$t")"; else echo "  $t: absent"; fi
done
if command -v xdpyinfo >/dev/null 2>&1; then DISPLAY=:0 xdpyinfo 2>&1 | head -12; fi
if command -v xrandr >/dev/null 2>&1; then DISPLAY=:0 xrandr --current 2>&1; fi
if command -v xwininfo >/dev/null 2>&1; then DISPLAY=:0 xwininfo -root 2>&1 | head -20; fi

hr "XORG LOG (current boot) -- extensions, GLX/DRI, screen layout"
LOG=/var/log/Xorg.0.log
if [ -r "$LOG" ]; then
  echo "log: $LOG ($(stat -c '%s bytes, mtime %y' "$LOG"))"
  echo "--- version / server ---"
  grep -m2 -E 'X.Org X Server|Current Operating System' "$LOG"
  echo "--- all extensions the running server initialized ---"
  grep -E 'Initializing extension' "$LOG"
  echo "--- GLX / DRI / glamor status ---"
  grep -E 'glamor|GLX|DRI2|DRI3|AIGLX|swrast|ShadowFB|modeset\(0\): (Refusing|glamor|Using|Set)' "$LOG" | head -40
  echo "--- screen layout (the multi-head proof) ---"
  grep -E 'Using spanning desktop|using initial mode|Setting screen physical size|DPI set|Output .* (connected|using)' "$LOG"
  echo "--- output modes ---"
  grep -E 'Modeline "(1080x2340|2560x1080)"' "$LOG" | sort -u | head -10
  echo "--- EDID identity lines for both outputs ---"
  grep -E 'EDID for output|Monitor name|Manufacturer:|Digital Display Input' "$LOG" | head -20
  echo "--- error/warning summary ---"
  echo "EE count: $(grep -c '(EE)' "$LOG")   WW count: $(grep -c '(WW)' "$LOG")"
  grep -E '\(EE\)' "$LOG" | head -10
  echo "--- VT / input driver ---"
  grep -E 'using VT number|Using input driver|Module libinput|Module modesetting' "$LOG" | head -10
else
  echo "$LOG not readable"
fi

hr "XORG MODULE INVENTORY ON DEVICE"
echo "--- drivers ---";  ls -l /usr/lib/xorg/modules/drivers/ 2>/dev/null
echo "--- extensions ---"; ls -l /usr/lib/xorg/modules/extensions/ 2>/dev/null
echo "--- input ---";     ls -l /usr/lib/xorg/modules/input/ 2>/dev/null
echo "--- xorg.conf.d ---"; ls -la /etc/X11/xorg.conf.d/ 2>/dev/null || echo "(absent = autoconfig, as proven)"
echo "--- server binary ---"; ls -l /usr/libexec/Xorg /usr/sbin/Xorg 2>/dev/null

hr "DRM CONNECTORS (both outputs, live)"
for c in /sys/class/drm/card*-*; do
  [ -e "$c/status" ] || continue
  n=$(basename "$c")
  case "$n" in *Writeback*) continue;; esac
  printf '%s status=%s enabled=%s dpms=%s mode=%s\n' "$n" \
    "$(cat "$c/status" 2>/dev/null)" "$(cat "$c/enabled" 2>/dev/null)" \
    "$(cat "$c/dpms" 2>/dev/null)" "$(cat "$c/mode" 2>/dev/null)"
done
echo "--- available modes per output (first 4) ---"
for c in /sys/class/drm/card*-DSI-1 /sys/class/drm/card*-DP-1; do
  [ -d "$c" ] || continue
  echo "$(basename "$c"): $(head -4 "$c/modes" 2>/dev/null | tr '\n' ' ')"
done
echo "--- fbdev virtual size (what the kernel console/fb exposes) ---"
for f in /sys/class/graphics/fb0/virtual_size /sys/class/graphics/fb0/stride /sys/class/graphics/fb0/bits_per_pixel /sys/class/graphics/fb0/name; do
  [ -r "$f" ] && printf '%s = %s\n' "$f" "$(cat "$f")"
done

hr "INPUT / SEAT / SESSION (what a remote tool would drive)"
echo "--- /dev/input ---"; ls -l /dev/input/ 2>/dev/null
echo "--- device names ---"
for d in /sys/class/input/input*/name; do [ -r "$d" ] && printf '%s: %s\n' "$(basename "$(dirname "$d")")" "$(cat "$d")"; done
echo "--- uinput (input injection prerequisite) ---"
ls -l /dev/uinput 2>/dev/null || echo "/dev/uinput: absent"
echo "--- DRI nodes ---"; ls -l /dev/dri/ 2>/dev/null
echo "--- loginctl sessions ---"
loginctl list-sessions 2>&1 | head -10
echo "--- seat ---"
loginctl show-seat seat0 2>&1 | head -20
echo "--- busctl user bus (elogind) ---"
busctl --user list 2>&1 | head -5 || echo "(no user bus from this ssh login)"

hr "TOOL / ALTERNATIVE-CHANNEL AVAILABILITY ON THE CURRENT pmOS IMAGE"
for t in anydesk x11vnc Xvnc tigervncserver vncviewer xterm xfce4-terminal weston Xwayland xwd import convert scrot ffmpeg python3 xdotool xinput wayvnc; do
  p=$(command -v "$t" 2>/dev/null || true)
  printf '  %-16s %s\n' "$t" "${p:-ABSENT}"
done
echo "--- glibc/musl marker (re-prove the §7 finding on the live unit) ---"
ls -l /lib/ld-linux-aarch64.so.1 /lib/libc.so.6 /usr/lib/libsystemd.so.0 2>&1
echo "--- musl ---"; ls -l /lib/ld-musl-aarch64.so.1 /lib/libc.musl-aarch64.so.1 2>&1

hr "NETWORK EGRESS RELEVANT TO AN INBOUND ANYDESK SESSION"
echo "--- addresses ---"
ip -4 addr show 2>/dev/null | grep -E 'inet |^[0-9]+: ' | head -20
echo "--- default route ---"
ip route 2>/dev/null | head -5
echo "--- listening sockets (what is reachable inbound today) ---"
ss -tuln 2>/dev/null | head -25 || netstat -tuln 2>/dev/null | head -25
echo "--- AnyDesk rendezvous/relay reachability probes (read-only GET, no login) ---"
for h in boot.net.anydesk.com relay-1.net.anydesk.com anydesk.com; do
  ip=$(getent hosts "$h" 2>/dev/null | awk 'NR==1{print $1}'); [ -z "$ip" ] && ip=$(nslookup "$h" 2>/dev/null | awk '/^Address: /{print $2; exit}')
  printf '  %-26s DNS=%s\n' "$h" "${ip:-FAIL}"
  if [ -n "${ip:-}" ]; then
    wget -q -T 6 -O /dev/null "https://$h/" 2>/dev/null; echo "    https rc=$?"
  fi
done

hr "DISK / MEMORY HEADROOM"
df -h / 2>/dev/null | head -3
free -m 2>/dev/null | head -3
echo "DONE 04-device-x-evidence"
