#!/bin/sh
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

HELPER_SHA=c347e53baf4adf091bf3aef96e6ea0a5d1e3f23aeab8e732fbc087a7346d188c
SUDOERS_SHA=86f9a8d3950db0eba3653c10a1ca7fa0029a728d79ece66bb09662d51ec908b8
HELPER_DST=/usr/local/sbin/pstore-export-ro
SUDOERS_DST=/etc/sudoers.d/90-pmos-agent-diagnostics
TMPD=

log() { echo "[install] $*"; }
fail() {
    echo "[install] FAILED: $*" >&2
    if [ -n "$TMPD" ] && [ -d "$TMPD" ]; then rm -rf "$TMPD"; fi
    rm -f "$SUDOERS_DST" "$HELPER_DST" 2>/dev/null || true
    visudo -c >/dev/null 2>&1 || true
    echo "[install] ROLLBACK: helper and sudoers drop-in removed; no restricted sudo access remains." >&2
    exit 1
}

[ "$(id -u)" = "0" ] || fail "must run as root"
log "whoami: $(id -un) uid=$(id -u)"

# Root-only work directory (never writable by pmos).
TMPD=/root/.m2-install.$$
rm -rf "$TMPD"
mkdir -m 0700 "$TMPD" || fail "cannot create root temp dir"
trap 'rm -rf "$TMPD"' EXIT HUP INT TERM

log "decoding embedded helper and sudoers policy into $TMPD"
base64 -d > "$TMPD/pstore-export-ro" <<'B64_HELPER_EOF'
IyEvYmluL3NoCiMgcHN0b3JlLWV4cG9ydC1ybyAtLSByZWFkLW9ubHksIG5vLWFyZ3VtZW50IGV4cG9ydCBvZiB0aGUgcHN0b3JlL3JhbW9vcHMgcmVjb3Jkcy4KIwojIEluc3RhbGxlZCBhcyAvdXNyL2xvY2FsL3NiaW4vcHN0b3JlLWV4cG9ydC1ybyAocm9vdDpyb290LCBtb2RlIDA3NTUpLgojIFRoZSByZXN0cmljdGVkIHN1ZG9lcnMgcG9saWN5IGFsbG93cyBleGFjdGx5OgojICAgICBwbW9zIEFMTD0ocm9vdCkgTk9QQVNTV0Q6IC91c3IvbG9jYWwvc2Jpbi9wc3RvcmUtZXhwb3J0LXJvICIiCiMgaS5lLiBvbmx5IHRoaXMgY29tbWFuZCwgb25seSB3aXRoIG5vIGFyZ3VtZW50cy4gIFRoZSBoZWxwZXIgY2Fubm90IHJ1biBhIHNoZWxsLAojIGFjY2VwdCBpbnB1dCwgb3IgcnVuIGFueXRoaW5nIHN1cHBsaWVkIGJ5IHRoZSBjYWxsZXIuCiMKIyBEYXRhLWFjY2VzcyBib3VuZGFyeSAocmV2aWV3ZWQpOgojICAgKiByZWFkcyBvbmx5IC9zeXMvZnMvcHN0b3JlIChyZWNvcmQgYnl0ZXMgKyB0aGVpciBzdGF0IG1ldGFkYXRhKQojICAgKiByZWFkcyB0aGUgd2FsbCBjbG9jayBmb3IgdGhlIGV4cG9ydCB0aW1lc3RhbXAgKC9iaW4vZGF0ZSkKIyAgICogd3JpdGVzIG5vdGhpbmcsIGFueXdoZXJlIChubyB0ZW1wIGZpbGVzLCBubyBsb2dzLCBubyBkZXZpY2Ugd3JpdGVzKQojICAgKiBuZXZlciBkZWxldGVzLCB0cnVuY2F0ZXMgb3IgY2xlYXJzIHBzdG9yZSByZWNvcmRzCiMgICAqIG5ldmVyIGNoYW5nZXMga2VybmVsIHNldHRpbmdzLCBtb3VudHMsIHNlcnZpY2VzIG9yIGNvbmZpZ3VyYXRpb24KIyAgICogaGFzIG5vIGFyZ3VtZW50cyBhbmQgbm8gZW52aXJvbm1lbnQtZGVwZW5kZW50IGJlaGF2aW91ciBiZXlvbmQgUEFUSAojCiMgT3V0cHV0IGZvcm1hdDogIlBTVE9SRS1FWFBPUlQtUk8gdjEiLCBhIGxpbmUtb3JpZW50ZWQgdGV4dCBhcmNoaXZlIHdoZXJlIGV2ZXJ5CiMgcmVjb3JkIGlzIHJlcHJvZHVjZWQgYnl0ZS1leGFjdGx5IGFzIGJhc2U2NCB3aXRoIHNpemUvbW9kZS9tdGltZS9TSEEtMjU2IGluIHRoZQojIGhlYWRlci4gIFJlY29uc3RydWN0IHdpdGg6ICBiYXNlNjQgLWQgIChuZXdsaW5lcyBhcmUgaWdub3JlZCBieSBkZWNvZGVycykuCgpzZXQgLWZ1CgppZiBbICIkIyIgLW5lIDAgXTsgdGhlbgogICAgZWNobyAicHN0b3JlLWV4cG9ydC1ybzogdGhpcyBjb21tYW5kIHRha2VzIG5vIGFyZ3VtZW50cyIgPiYyCiAgICBleGl0IDIKZmkKCiMgRml4ZWQgd29ya2luZyBkaXJlY3RvcnkgYW5kIGVudmlyb25tZW50OiBubyBjYWxsZXIgY3dkLCBubyB1c2VyIFBBVEgsIG5vCiMgcGF0aG5hbWUgZ2xvYmJpbmcgb2YgZGlyZWN0b3J5IGxpc3RpbmdzLCBubyBsb2NhbGUtZGVwZW5kZW50IG91dHB1dC4KY2QgLyB8fCBleGl0IDEKUEFUSD0vYmluOi91c3IvYmluCkxDX0FMTD1DCmV4cG9ydCBQQVRIIExDX0FMTAp1bWFzayAwNzcKClBTVE9SRT0vc3lzL2ZzL3BzdG9yZQpNQUdJQz0nUFNUT1JFLUVYUE9SVC1STyB2MScKCmlmIFsgISAtZCAiJFBTVE9SRSIgXTsgdGhlbgogICAgZWNobyAiRVJST1Igbm8gcHN0b3JlIGRpcmVjdG9yeSBhdCAkUFNUT1JFIgogICAgZXhpdCAxCmZpCgpjb3VudD0wCnRvdGFsPTAKCmVjaG8gIiRNQUdJQyIKZWNobyAiRVhQT1JUX1VUQyAkKC9iaW4vZGF0ZSAtdSAnKyVZLSVtLSVkVCVIOiVNOiVTWicpIgplY2hvICJTT1VSQ0UgJFBTVE9SRSIKCiMgRGlyZWN0b3J5IGxpc3Rpbmcgb2YgdGhlIGtlcm5lbCBwc3RvcmUgZmlsZXN5c3RlbS4gIE5hbWVzIGFyZSBrZXJuZWwtZ2VuZXJhdGVkOwojIGFueXRoaW5nIHRoYXQgaXMgbm90IGEgcGxhaW4gW0EtWmEtejAtOS5fLV0gbmFtZSwgb3Igbm90IGEgcmVndWxhciBmaWxlLCBpcwojIHJlcG9ydGVkIGFuZCBza2lwcGVkIHJhdGhlciB0aGFuIGZvbGxvd2VkLgpmb3IgbmFtZSBpbiAkKC9iaW4vbHMgLTEgIiRQU1RPUkUiIDI+L2Rldi9udWxsIHwgL2Jpbi9zb3J0KTsgZG8KICAgIGNhc2UgIiRuYW1lIiBpbgogICAgICAgICcnfCpbIUEtWmEtejAtOS5fLV0qKQogICAgICAgICAgICBlY2hvICJTS0lQIGludmFsaWQtbmFtZSIKICAgICAgICAgICAgY29udGludWUKICAgICAgICAgICAgOzsKICAgIGVzYWMKICAgIGZpbGU9IiRQU1RPUkUvJG5hbWUiCiAgICBpZiBbIC1oICIkZmlsZSIgXTsgdGhlbgogICAgICAgIGVjaG8gIlNLSVAgc3ltbGluayBuYW1lPSRuYW1lIgogICAgICAgIGNvbnRpbnVlCiAgICBmaQogICAgaWYgWyAhIC1mICIkZmlsZSIgXTsgdGhlbgogICAgICAgIGVjaG8gIlNLSVAgbm90LXJlZ3VsYXIgbmFtZT0kbmFtZSIKICAgICAgICBjb250aW51ZQogICAgZmkKCiAgICAjIEJ5dGUgY291bnQgb2YgdGhlIGFjdHVhbCByZWFkKCkgc3RyZWFtIChub3QgdGhlIHN0YXQgc2l6ZSwgd2hpY2ggbWF5IGJlIDAKICAgICMgb24gc29tZSBwc3RvcmUgaW1wbGVtZW50YXRpb25zKS4KICAgIHNpemU9JCgvYmluL3djIC1jIDwgIiRmaWxlIiAyPi9kZXYvbnVsbCkKICAgIHNldCAtLSAkc2l6ZQogICAgc2l6ZT0kezE6LTB9CgogICAgbW9kZT0kKC9iaW4vc3RhdCAtYyAnJWEnICIkZmlsZSIgMj4vZGV2L251bGwpCiAgICBtdGltZT0kKC9iaW4vc3RhdCAtYyAnJVknICIkZmlsZSIgMj4vZGV2L251bGwpCiAgICBzaGE9JCgvYmluL3NoYTI1NnN1bSA8ICIkZmlsZSIgMj4vZGV2L251bGwpCiAgICBzZXQgLS0gJHNoYQogICAgc2hhPSR7MTotVU5BVkFJTEFCTEV9CgogICAgZWNobyAiLS0tIEZJTEUgbmFtZT0kbmFtZSBzaXplPSRzaXplIG1vZGU9JHttb2RlOi0/fSBtdGltZT0ke210aW1lOi0/fSBzaGEyNTY9JHNoYSAtLS0iCiAgICBpZiBiNjQ9JCgvYmluL2Jhc2U2NCA8ICIkZmlsZSIgMj4vZGV2L251bGwpOyB0aGVuCiAgICAgICAgaWYgWyAtbiAiJGI2NCIgXTsgdGhlbgogICAgICAgICAgICBwcmludGYgJyVzXG4nICIkYjY0IgogICAgICAgIGZpCiAgICBlbHNlCiAgICAgICAgZWNobyAiQkFTRTY0X1JFQURfRVJST1IgbmFtZT0kbmFtZSIKICAgIGZpCiAgICBlY2hvICItLS0gRU5EIEZJTEUgbmFtZT0kbmFtZSAtLS0iCgogICAgY291bnQ9JCgoY291bnQgKyAxKSkKICAgIHRvdGFsPSQoKHRvdGFsICsgc2l6ZSkpCmRvbmUKCmVjaG8gIlRPVEFMX0ZJTEVTICRjb3VudCIKZWNobyAiVE9UQUxfQllURVMgJHRvdGFsIgplY2hvICJFTkQgJE1BR0lDIgpleGl0IDAK
B64_HELPER_EOF
base64 -d > "$TMPD/90-pmos-agent-diagnostics" <<'B64_SUDOERS_EOF'
IyBSZXN0cmljdGVkIGFnZW50IGRpYWdub3N0aWNzIGZvciB1c2VyIHBtb3MgKHByZXBhcmVkIDIwMjYtMTEtMjIpLgojCiMgUHVycG9zZTogYWxsb3cgT05FIHJldmlld2VkLCByb290LW93bmVkLCByZWFkLW9ubHkgcHN0b3JlIGV4cG9ydCBoZWxwZXIgdG8gYmUKIyBydW4gd2l0aG91dCBhbiBpbnRlcmFjdGl2ZSBwYXNzd29yZCwgc28gdW5hdHRlbmRlZCBjcmFzaCBmb3JlbnNpY3MgZG9lcyBub3QKIyBibG9jayBvbiBzdWRvIHByb21wdHMuCiMKIyBCb3VuZGFyeToKIyAgICogb25seSAvdXNyL2xvY2FsL3NiaW4vcHN0b3JlLWV4cG9ydC1ybyBpcyBncmFudGVkOwojICAgKiB0aGUgdHJhaWxpbmcgIiIgbWVhbnMgdGhlIGNvbW1hbmQgbXVzdCBiZSBydW4gd2l0aCBOTyBhcmd1bWVudHMKIyAgICAgKHN1ZG8vc3Vkby1ycyAibm8gYXJndW1lbnRzIGFsbG93ZWQiIG1hcmtlcik7CiMgICAqIG5vIHNoZWxsLCBpbnRlcnByZXRlciwgZWRpdG9yLCBwYWNrYWdlIG1hbmFnZXIsIHNlcnZpY2UgbWFuYWdlciwKIyAgICAgd2lsZGNhcmQsIGRpcmVjdG9yeSwgZW52aXJvbm1lbnQgb3ZlcnJpZGUgb3IgZmlsZXN5c3RlbS1tb2RpZnlpbmcgY29tbWFuZAojICAgICBpcyBncmFudGVkIGFueXdoZXJlIGluIHRoaXMgZmlsZS4KIwojIEluc3RhbGxhdGlvbiBtdXN0IGJlIGFwcHJvdmVkIGJ5IHRoZSBvd25lcjsgcmV2aWV3IHdpdGg6CiMgICB2aXN1ZG8gLWMgLWYgL2V0Yy9zdWRvZXJzLmQvOTAtcG1vcy1hZ2VudC1kaWFnbm9zdGljcwojICAgdmlzdWRvIC1jCnBtb3MgQUxMPShyb290KSBOT1BBU1NXRDogL3Vzci9sb2NhbC9zYmluL3BzdG9yZS1leHBvcnQtcm8gIiIK
B64_SUDOERS_EOF

set -- $(sha256sum "$TMPD/pstore-export-ro"); actual_h=${1:-}
set -- $(sha256sum "$TMPD/90-pmos-agent-diagnostics"); actual_s=${1:-}
[ "$actual_h" = "$HELPER_SHA" ] || fail "embedded helper hash mismatch ($actual_h)"
[ "$actual_s" = "$SUDOERS_SHA" ] || fail "embedded sudoers hash mismatch ($actual_s)"
log "embedded content hashes verified"

# Verify the pmOS sudoers includes the drop-in directory BEFORE installing.
if ! grep -Eq '^[#@]includedir[[:space:]]+/etc/sudoers\.d[[:space:]]*$' /etc/sudoers; then
    fail "/etc/sudoers has no includedir directive for /etc/sudoers.d; refusing to install"
fi
log "/etc/sudoers includes /etc/sudoers.d"

# Refuse to clobber anything unexpected.
if [ -e "$HELPER_DST" ]; then
    set -- $(sha256sum "$HELPER_DST"); existing_h=${1:-}
    [ "$existing_h" = "$HELPER_SHA" ] || fail "existing $HELPER_DST differs; refusing to overwrite"
    log "existing helper is already identical"
fi
if [ -e "$SUDOERS_DST" ]; then
    set -- $(sha256sum "$SUDOERS_DST"); existing_s=${1:-}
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
check_not_world_writable() {
    _dir=$1
    _owner=$(stat -c '%U:%G' "$_dir")
    [ "$_owner" = "root:root" ] || fail "$_dir is not owned by root:root ($_owner)"
    _mode=$(stat -c '%a' "$_dir")
    _mode=${_mode#0}
    case "$_mode" in
        [0-7][0-7][2367]) fail "$_dir is world-writable (mode $_mode)" ;;
    esac
    log "parent dir ok: $_dir (root:root mode $_mode)"
}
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
