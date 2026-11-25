#!/bin/sh
# Uninstall the restricted pstore diagnostic helper and its sudoers drop-in.
# Run as root, normally piped from the owner's host:
#   type tools/m2/uninstall-pstore-helper.sh | ssh -t ... "sudo sh -s"
set -u

HELPER_DST=/usr/local/sbin/pstore-export-ro
SUDOERS_DST=/etc/sudoers.d/90-pmos-agent-diagnostics

[ "$(id -u)" = "0" ] || { echo "[uninstall] FAILED: must run as root" >&2; exit 1; }

echo "[uninstall] removing $SUDOERS_DST and $HELPER_DST"
rm -f "$SUDOERS_DST" "$HELPER_DST"

# The drop-in directory stays (it is part of pmOS); only our file is removed.
echo "[uninstall] validating remaining sudoers configuration"
if ! visudo -c; then
    echo "[uninstall] FAILED: remaining sudoers configuration is invalid" >&2
    exit 1
fi

echo "[uninstall] checking that the grant is gone (must fail)"
if su -s /bin/sh pmos -c 'sudo -n /usr/local/sbin/pstore-export-ro' >/dev/null 2>&1; then
    echo "[uninstall] FAILED: helper is still runnable as pmos" >&2
    exit 1
fi

echo "[uninstall] SUCCESS: helper removed, no restricted sudo grant remains."
echo "[uninstall] rollback target for a full restore: re-run the host-side install procedure."
exit 0
