#!/bin/sh
# Restore autostart .desktop files that were left 0-byte by an interrupted apk
# transaction. apk 3 writes the new content next to the old file as
# <name>.desktop.apk-new; the old file can end up truncated (0 bytes), which
# makes gnome-session log "could not be parsed or references a missing TryExec
# binary" and silently skip every affected component (observed on GM1901:
# all org.gnome.SettingsDaemon.* entries, which broke Settings -> Bluetooth).
#
# Run as root: sh repair-broken-autostart.sh
set -eu
DIR=${1:-/etc/xdg/autostart}
restored=0
for f in "$DIR"/*.apk-new; do
    [ -e "$f" ] || continue
    base=${f%.apk-new}
    if [ -f "$base" ] && [ ! -s "$base" ]; then
        mv -f "$f" "$base"
        echo "restored $(basename "$base")"
        restored=$((restored + 1))
    fi
done
echo "restored $restored file(s)"
echo "still-empty .desktop files:"
find "$DIR" -maxdepth 1 -name '*.desktop' -size 0 -print