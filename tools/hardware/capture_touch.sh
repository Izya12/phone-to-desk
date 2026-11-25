#!/bin/sh
# GM1901 touchscreen capture. Runs as root; writes only /tmp (tmpfs).
# The S3706B reports through /dev/input/event1 (rmi4 fn12).
OUT=/tmp/gm1901-touch.raw
ERR=/tmp/gm1901-touch.err
CLS=/tmp/gm1901-touch-class
echo ">>> capturing /dev/input/event1 for 45 s"
echo ">>> TOUCH the screen: four corners, then a two-finger pinch"
timeout 45 cat /dev/input/event1 > "$OUT" 2> "$ERR"
chmod 644 "$OUT" "$ERR"
echo ">>> captured $(wc -c < "$OUT") bytes"
echo ">>> stderr: $(cat "$ERR")"
