#!/bin/bash
# ---------------------------------------------------------------------------
# 05-inspect-prior-rootfs.sh -- read-only inspection of the 103 MB rootfs tar
# produced by a previous session (artifacts/anydesk/debian-rootfs.tar).
# NOT reused as a deliverable; only inspected to record what was already tried.
#
# Runs INSIDE any arm64 Debian container (no network, no installs):
#   docker run --rm --platform linux/arm64 \
#       -v "C:\AI\phone-to-desk:/w:ro" \
#       -v "C:\AI\phone-to-desk\artifacts\debian-migration\desktop:/out" \
#       debian:trixie-slim bash /w/tools/debian-migration/desktop/05-inspect-prior-rootfs.sh
# ---------------------------------------------------------------------------
set -u
TAR="${TAR:-/w/artifacts/anydesk/debian-rootfs.tar}"
OUT="${OUT:-/out}"
WORK=/tmp/ad-prior
rm -rf "$WORK"; mkdir -p "$OUT" "$WORK"
exec > >(tee "$OUT/05-prior-rootfs-inspect.txt") 2>&1

hr() { echo; echo "=============================================================="; echo "== $*"; echo "=============================================================="; }

ls -l "$TAR"; sha256sum "$TAR"

hr "TAR MEMBER SUMMARY"
tar -tf "$TAR" > "$WORK/list.txt" 2>"$WORK/tar.err"; echo "tar rc=$?"
echo "entries: $(wc -l < "$WORK/list.txt")"
echo "--- first 40 entries ---"; head -40 "$WORK/list.txt"
echo "--- top-level layout ---"; awk -F/ '{print $1"/"$2}' "$WORK/list.txt" | sort -u | head -40
echo "--- tar stderr ---"; head -5 "$WORK/tar.err"

hr "IDENTITY FILES"
for f in etc/os-release etc/debian_version etc/apt/sources.list "etc/apt/sources.list.d/debian.sources" etc/hostname etc/fstab; do
  echo; echo "--- $f ---"
  tar -xOf "$TAR" "./$f" 2>/dev/null || tar -xOf "$TAR" "$f" 2>/dev/null || echo "(absent)"
done

hr "WAS THIS A DEBIAN ROOTFS? WHAT WAS INSTALLED?"
tar -xOf "$TAR" ./var/lib/dpkg/status > "$WORK/status" 2>/dev/null || tar -xOf "$TAR" var/lib/dpkg/status > "$WORK/status" 2>/dev/null
if [ -s "$WORK/status" ]; then
  echo "dpkg status size: $(wc -c < "$WORK/status") bytes"
  echo "installed packages: $(grep -c '^Package:' "$WORK/status")"
  echo "--- selected packages relevant to this investigation ---"
  awk '/^Package: /{p=$2} /^Version: /{v=$2} /^Status: /{if ($0 ~ /install ok installed/) printf "%-34s %s\n", p, v}' "$WORK/status" \
    | grep -Ei '^(libc6|libgtk-3|libgdk-3|libglib2|libsystemd|libx11|libxcb|libxdamage|libxfixes|libxrandr|libxi|libxtst|libxext|libxrender|libxkbfile|libevdev|libwayland|libepoxy|libpolkit|xserver-xorg|xorg|xinit|xfce|thunar|lightdm|dbus|systemd|anydesk|fonts-|firefox|chromium|x11vnc|tigervnc|linux-image|initramfs-tools|openssh)' \
    | sort | head -80
  echo
  echo "--- is AnyDesk present in this rootfs? ---"
  awk '/^Package: /{p=$2} /^Status: /{if ($0 ~ /install ok installed/) print p}' "$WORK/status" | grep -i anydesk || echo "  AnyDesk NOT installed"
  echo "--- kernel/bootloader packages present (pitfall evidence) ---"
  awk '/^Package: /{p=$2} /^Status: /{if ($0 ~ /install ok installed/) print p}' "$WORK/status" | grep -Ei '^linux-image|^linux-headers|flash-kernel|grub|u-boot|initramfs' || echo "  NONE"
else
  echo "no dpkg status found -> not a dpkg-based rootfs or tar lacks var/lib/dpkg"
fi

hr "ANYDESK / DESKTOP PAYLOAD PRESENT IN THE TAR?"
echo "--- entries matching anydesk ---"; grep -i anydesk "$WORK/list.txt" | head -20 || echo "  none"
echo "--- entries matching xfce/gtk/xorg ---"; grep -Ei 'xfce|gtk-3|xorg|/Xorg$' "$WORK/list.txt" | head -20 || echo "  none"
echo "--- /usr/bin listing (top 40) ---"; grep -E '^\.?/?usr/bin/[^/]+$' "$WORK/list.txt" | head -40
echo "--- init / pid1 candidates ---"
grep -E '^(\./)?(sbin/init|usr/sbin/init|lib/systemd/systemd|sbin/openrc|bin/busybox)$' "$WORK/list.txt" || echo "  none of the known init paths"

hr "ROOTFS SIZE DISTRIBUTION"
echo "--- largest entries (by member size, from tar -tv) ---"
tar -tvf "$TAR" 2>/dev/null | awk '{print $3, $6}' | sort -rn | head -15
echo "DONE 05-inspect-prior-rootfs"
