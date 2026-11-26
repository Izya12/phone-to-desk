#!/bin/sh
# Debug helper: capture a hexagonrpcd backtrace when it crashes while serving
# the SSC sensor DSP (guacamoleb).
#
# Run on the device (as root) after the M2-based subsystem candidate boot:
#   sh /tmp/debug-hexagonrpcd-backtrace.sh
# The script replaces the OpenRC-supervised daemon with one run under gdb,
# feeds it the same arguments as /etc/init.d/hexagonrpcd-sdsp, and prints a
# full backtrace on SIGSEGV/SIGABRT. It never touches firmware or partitions.
set -u

OUT=/tmp/hexagonrpcd-gdb.log
ROOT=/usr/share/qcom/sm8150/oneplus/guacamoleb

if ! command -v gdb >/dev/null 2>&1; then
	echo "gdb is not installed (apk add gdb)" >&2
	exit 1
fi
if [ ! -c /dev/fastrpc-sdsp ]; then
	echo "/dev/fastrpc-sdsp is missing - is the SLPI/SSC PD up?" >&2
	exit 1
fi

# Stop the supervised daemon; it would otherwise restart while gdb runs.
rc-service hexagonrpcd-sdsp stop >/dev/null 2>&1 || true
pkill -f 'hexagonrpcd -f /dev/fastrpc-sdsp' >/dev/null 2>&1 || true
sleep 1

echo "=== running hexagonrpcd under gdb (root=$ROOT) ==="
gdb -q -batch \
	-ex 'set pagination off' \
	-ex 'set confirm off' \
	-ex 'handle SIGSEGV stop print' \
	-ex 'run' \
	-ex 'echo \n=== BACKTRACE ===\n' \
	-ex 'bt full' \
	-ex 'echo \n=== REGISTERS ===\n' \
	-ex 'info registers' \
	-ex 'echo \n=== THREADS ===\n' \
	-ex 'thread apply all bt' \
	--args /usr/bin/hexagonrpcd -f /dev/fastrpc-sdsp -d sdsp -s -R "$ROOT" \
	2>&1 | tee "$OUT"

echo
echo "=== log written to $OUT ==="
echo "=== last service state ==="
rc-service hexagonrpcd-sdsp status 2>&1 | head -2
