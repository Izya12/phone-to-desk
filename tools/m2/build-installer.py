#!/usr/bin/env python3
"""Generate tools/m2/install-pstore-helper.sh from the reviewed source files.

The installer is self-contained: the helper and the sudoers drop-in are embedded
as base64, decoded into a root-owned temporary directory, hash-verified, then
installed.  Nothing is executed from a pmos-writable location, so there is no
TOCTOU window between verification and installation.

Run after editing tools/m2/pstore-export-ro or the sudoers file:
    python tools/m2/build-installer.py
"""
import base64
import hashlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / "tools/m2/pstore-export-ro"
SUDOERS = ROOT / "tools/m2/sudoers/90-pmos-agent-diagnostics"
OUT = ROOT / "tools/m2/install-pstore-helper.sh"


def sha_bytes(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def b64(b: bytes) -> str:
    return base64.b64encode(b).decode("ascii")


def main():
    helper = HELPER.read_bytes()
    sudoers = SUDOERS.read_bytes()
    if b"\r" in helper or b"\r" in sudoers:
        raise SystemExit("source files must use LF line endings")

    hs, ss = sha_bytes(helper), sha_bytes(sudoers)
    script = f"""#!/bin/sh
# GENERATED FILE - do not edit by hand.
# Regenerate with: python tools/m2/build-installer.py
#
# Installs the restricted read-only pstore diagnostic helper:
#   /usr/local/sbin/pstore-export-ro            (root:root 0755)
#   /etc/sudoers.d/90-pmos-agent-diagnostics    (root:root 0440)
# and validates the policy with visudo before enabling it.
#
# Must run as root, normally piped from the owner's host:
#   type tools/m2/install-pstore-helper.sh | ssh -t ... "sudo sh -s"
set -u

HELPER_SHA={hs}
SUDOERS_SHA={ss}
HELPER_DST=/usr/local/sbin/pstore-export-ro
SUDOERS_DST=/etc/sudoers.d/90-pmos-agent-diagnostics
TMPD=

log() {{ echo "[install] $*"; }}
fail() {{
    echo "[install] FAILED: $*" >&2
    if [ -n "$TMPD" ] && [ -d "$TMPD" ]; then rm -rf "$TMPD"; fi
    rm -f "$SUDOERS_DST" "$HELPER_DST" 2>/dev/null || true
    visudo -c >/dev/null 2>&1 || true
    echo "[install] ROLLBACK: helper and sudoers drop-in removed; no restricted sudo access remains." >&2
    exit 1
}}

[ "$(id -u)" = "0" ] || fail "must run as root"
log "whoami: $(id -un) uid=$(id -u)"

# Root-only work directory (never writable by pmos).
TMPD=/root/.m2-install.$$
rm -rf "$TMPD"
mkdir -m 0700 "$TMPD" || fail "cannot create root temp dir"
trap 'rm -rf "$TMPD"' EXIT HUP INT TERM

log "decoding embedded helper and sudoers policy into $TMPD"
base64 -d > "$TMPD/pstore-export-ro" <<'B64_HELPER_EOF'
{b64(helper)}
B64_HELPER_EOF
base64 -d > "$TMPD/90-pmos-agent-diagnostics" <<'B64_SUDOERS_EOF'
{b64(sudoers)}
B64_SUDOERS_EOF

set -- $(sha256sum "$TMPD/pstore-export-ro"); actual_h=${{1:-}}
set -- $(sha256sum "$TMPD/90-pmos-agent-diagnostics"); actual_s=${{1:-}}
[ "$actual_h" = "$HELPER_SHA" ] || fail "embedded helper hash mismatch ($actual_h)"
[ "$actual_s" = "$SUDOERS_SHA" ] || fail "embedded sudoers hash mismatch ($actual_s)"
log "embedded content hashes verified"

# Verify the pmOS sudoers includes the drop-in directory BEFORE installing.
if ! grep -Eq '^[#@]includedir[[:space:]]+/etc/sudoers\\.d[[:space:]]*$' /etc/sudoers; then
    fail "/etc/sudoers has no includedir directive for /etc/sudoers.d; refusing to install"
fi
log "/etc/sudoers includes /etc/sudoers.d"

# Refuse to clobber anything unexpected.
if [ -e "$HELPER_DST" ]; then
    set -- $(sha256sum "$HELPER_DST"); existing_h=${{1:-}}
    [ "$existing_h" = "$HELPER_SHA" ] || fail "existing $HELPER_DST differs; refusing to overwrite"
    log "existing helper is already identical"
fi
if [ -e "$SUDOERS_DST" ]; then
    set -- $(sha256sum "$SUDOERS_DST"); existing_s=${{1:-}}
    [ "$existing_s" = "$SUDOERS_SHA" ] || fail "existing $SUDOERS_DST differs; refusing to overwrite"
    log "existing drop-in is already identical"
fi

log "installing helper and drop-in (root-owned)"
mkdir -p /usr/local/sbin || fail "cannot create /usr/local/sbin"
chown root:root /usr/local/sbin || fail "chown /usr/local/sbin"
chmod 0755 /usr/local/sbin || fail "chmod /usr/local/sbin"
install -o root -g root -m 0755 "$TMPD/pstore-export-ro" "$HELPER_DST" || fail "install helper"
install -o root -g root -m 0440 "$TMPD/90-pmos-agent-diagnostics" "$SUDOERS_DST" || fail "install drop-in"

# Permission audit.
h_meta=$(stat -c '%a %U %G' "$HELPER_DST")
s_meta=$(stat -c '%a %U %G' "$SUDOERS_DST")
log "helper   : $h_meta  $HELPER_DST"
log "drop-in  : $s_meta  $SUDOERS_DST"
[ "$h_meta" = "755 root root" ] || fail "helper permissions are not 755 root root"
[ "$s_meta" = "440 root root" ] || fail "drop-in permissions are not 440 root root"

# The helper and every parent directory must not be writable by other users.
check_not_world_writable() {{
    _dir=$1
    _owner=$(stat -c '%U:%G' "$_dir")
    [ "$_owner" = "root:root" ] || fail "$_dir is not owned by root:root ($_owner)"
    _mode=$(stat -c '%a' "$_dir")
    _mode=${{_mode#0}}
    case "$_mode" in
        [0-7][0-7][2367]) fail "$_dir is world-writable (mode $_mode)" ;;
    esac
    log "parent dir ok: $_dir (root:root mode $_mode)"
}}
check_not_world_writable /usr
check_not_world_writable /usr/local
check_not_world_writable /usr/local/sbin

# Syntax validation with the system's sudo implementation (sudo-rs here).
log "visudo -c -f $SUDOERS_DST"
visudo -c -f "$SUDOERS_DST" || fail "drop-in failed visudo syntax check"
log "visudo -c (whole configuration)"
visudo -c || fail "whole sudoers configuration failed visudo check"

# Functional tests as the unprivileged user, non-interactive, no tty.
log "functional test: allowed command must run"
if su -s /bin/sh pmos -c 'sudo -n /usr/local/sbin/pstore-export-ro' 2>/dev/null | head -c 200 > "$TMPD/selftest.out"; then :; else fail "allowed command did not run"; fi
case "$(cat "$TMPD/selftest.out")" in
    "PSTORE-EXPORT-RO v1"*) log "allowed command executed and produced the expected header" ;;
    *) fail "allowed command produced unexpected output: $(head -c 120 "$TMPD/selftest.out")" ;;
esac

log "functional test: argument must be denied"
if su -s /bin/sh pmos -c 'sudo -n /usr/local/sbin/pstore-export-ro extra' >/dev/null 2>&1; then
    fail "an argument was accepted (policy is too broad)"
fi
log "functional test: shell must be denied"
if su -s /bin/sh pmos -c 'sudo -n /bin/sh -c id' >/dev/null 2>&1; then
    fail "a shell was accepted (policy is too broad)"
fi
log "functional test: file read via sudo must be denied"
if su -s /bin/sh pmos -c 'sudo -n /bin/cat /etc/shadow' >/dev/null 2>&1; then
    fail "arbitrary file read was accepted (policy is too broad)"
fi

log "granted policy (sudo -n -l as pmos):"
su -s /bin/sh pmos -c 'sudo -n -l' 2>&1 | sed 's/^/    /'

rm -rf "$TMPD"
TMPD=
log "SUCCESS: restricted pstore helper installed and validated."
log "capture command (no password needed):"
log "    sudo -n /usr/local/sbin/pstore-export-ro > pstore-capture.txt"
exit 0
"""
    OUT.write_text(script, encoding="ascii", newline="\n")
    print(f"wrote {OUT}")
    print(f"helper  sha256={hs} bytes={len(helper)}")
    print(f"sudoers sha256={ss} bytes={len(sudoers)}")
    inst_sha = sha_bytes(script.encode("ascii"))
    print(f"installer sha256={inst_sha} bytes={len(script)}")

    # Keep the expected-hash table in the host-side installer wrapper in sync.
    ps = ROOT / "tools/m2/install-pstore-helper.ps1"
    if ps.exists():
        text = ps.read_text(encoding="ascii")
        pairs = [
            (r'(tools/m2/install-pstore-helper\.sh"\s*=\s*)"[0-9a-f]{64}"', inst_sha),
            (r'(tools/m2/pstore-export-ro"\s*=\s*)"[0-9a-f]{64}"', hs),
            (r'(tools/m2/sudoers/90-pmos-agent-diagnostics"\s*=\s*)"[0-9a-f]{64}"', ss),
        ]
        for pattern, value in pairs:
            text = re.sub(pattern, lambda m, v=value: m.group(1) + f' "{v}"', text)
        ps.write_text(text, encoding="ascii", newline="\n")
        print(f"updated expected hashes in {ps}")


if __name__ == "__main__":
    main()
