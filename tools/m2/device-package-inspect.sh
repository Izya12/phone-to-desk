#!/bin/sh
# READ-ONLY: installed desktop bits, audio stack, repos, network, AnyDesk feasibility.
echo "=== TIME / KERNEL ==="; date -u; uname -r; awk '{print "uptime_s=" $1}' /proc/uptime
echo
echo "=== NETWORK / INTERNET ==="
ip -4 addr show wlan0 2>/dev/null | grep inet
ip route | head -3
echo "--- DNS/HTTP test"
for u in https://dl-cdn.alpinelinux.org/alpine/ https://anydesk.com/; do
  if command -v wget >/dev/null 2>&1; then
    wget -q -O /dev/null --timeout=8 "$u" && echo "OK $u" || echo "FAIL $u"
  fi
done
echo
echo "=== APK REPOS / ARCH ==="
cat /etc/apk/repositories 2>/dev/null
echo "arch: $(apk --print-arch 2>/dev/null)"
echo "alpine: $(cat /etc/alpine-release 2>/dev/null)"
echo "disk: $(df -h / | tail -1)"
echo
echo "=== INSTALLED: desktop / audio / tools ==="
apk list -I 2>/dev/null | awk '{print $1}' | grep -iE '^(xfce4-terminal|thunar|mousepad|ristretto|xfce4-screenshooter|xfce4-notifyd|xfce4-clipman|xfce4-whiskermenu|galculator|xarchiver|file-roller|firefox|chromium|epiphany|midori|netsurf|pipewire|wireplumber|pulseaudio|alsa-|pavucontrol|network-manager-applet|blueman|polkit|udisks2|gvfs|ffmpeg|mpv|vlc|evince|atril|gimp|libreoffice|fonts-|ttf-|noto|dejavu|mesa-|gcompat|libc6-compat|glibc)' | sort
echo
echo "=== BINARIES PRESENT ==="
for b in xfce4-terminal thunar mousepad ristretto xfce4-screenshooter firefox chromium pipewire wireplumber pulseaudio pavucontrol nm-applet blueman-manager polkit-agent-helper-1 udisksctl gvfsd mpv vlc evince xarchiver gcompat anydesk rustdesk Xvnc x11vnc; do
  printf '%-24s %s\n' "$b" "$(command -v $b 2>/dev/null || echo MISSING)"
done
echo
echo "=== AUDIO STACK ==="
ls /dev/snd 2>/dev/null; aplay -l 2>/dev/null | head -8; rc-status default 2>/dev/null | grep -iE 'pipewire|wireplumber|pulse|alsa'
echo "--- sound modules"; lsmod 2>/dev/null | grep -iE 'snd|wcd|q6' | head -10
echo
echo "=== APK SEARCH (if repos reachable) ==="
for q in anydesk rustdesk tigervnc x11vnc xfce4-terminal firefox wget; do
  printf '%-16s ' "$q"; apk search -q "$q" 2>/dev/null | head -3 | tr '\n' ' '; echo
done
echo
echo "=== GCOMPAT / GLIBC ==="
apk info -e gcompat 2>/dev/null && echo "gcompat installed" || echo "gcompat NOT installed"
ls -l /lib/ld-linux-aarch64.so.1 /usr/glibc-compat/lib/ld-linux-aarch64.so.1 2>&1
echo
echo "=== X / SESSION ==="
pgrep -x Xorg >/dev/null && echo Xorg=up; pgrep -x xfce4-session >/dev/null && echo XFCE=up
echo "DONE"
