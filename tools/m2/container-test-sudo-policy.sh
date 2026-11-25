#!/bin/sh
# Container test for the prepared restricted-sudo policy and the pstore helper.
# Runs inside an arm64 Alpine container with sudo-rs 0.2.15 (same as the phone).
# Does not touch the phone.
set -u

WORK=${WORK:-/work}
OUT="$WORK/artifacts/m2-preflight/container-test"
mkdir -p "$OUT"

echo "=== container ==="
cat /etc/alpine-release 2>/dev/null || true
uname -m

echo "=== install sudo-rs ==="
apk add --no-cache sudo-rs >/dev/null 2>&1 || apk add --no-cache sudo >/dev/null 2>&1
sudo -V
echo "binary: $(command -v sudo) / $(command -v visudo)"

# Alpine 3.25 usr-merge: mirror the phone's /bin applet symlinks so the helper's
# fixed /bin/* paths can be tested unchanged.
for t in ls sort wc sha256sum base64 stat cat date uname; do
    if [ ! -e "/bin/$t" ] && [ -e "/usr/bin/$t" ]; then ln -sf "/usr/bin/$t" "/bin/$t"; fi
done

echo "=== reproduce the phone's pmOS /etc/sudoers (0440, active @includedir) ==="
install -o root -g root -m 0440 /dev/stdin /etc/sudoers <<'EOF'
## sudoers file (pmOS postmarketos-base template, reproduced for the test)
root ALL=(ALL) ALL
%wheel ALL=(ALL) ALL
Defaults pwfeedback
@includedir /etc/sudoers.d
EOF
stat -c '%A %U:%G %n' /etc/sudoers
install -d -o root -g root -m 0755 /etc/sudoers.d

echo "=== test user ==="
id pmos 2>/dev/null || adduser -D -s /bin/sh pmos
id pmos

echo "=== install helper + drop-in exactly as the procedure does ==="
install -d -o root -g root -m 0755 /usr/local/sbin
install -o root -g root -m 0755 "$WORK/tools/m2/pstore-export-ro" /usr/local/sbin/pstore-export-ro
install -o root -g root -m 0440 "$WORK/tools/m2/sudoers/90-pmos-agent-diagnostics" \
        /etc/sudoers.d/90-pmos-agent-diagnostics
ls -l /usr/local/sbin/pstore-export-ro /etc/sudoers.d/90-pmos-agent-diagnostics
sha256sum /usr/local/sbin/pstore-export-ro /etc/sudoers.d/90-pmos-agent-diagnostics | tee "$OUT/installed-hashes.txt"

echo "=== sudoers syntax validation ==="
echo "--- visudo -c -f drop-in"
visudo -c -f /etc/sudoers.d/90-pmos-agent-diagnostics; echo "rc=$?"
echo "--- visudo -c (whole config)"
visudo -c; echo "rc=$?"

echo "=== runtime checks as pmos, non-interactive, no tty ==="
echo "--- allowed command (helper runs; container pstore is empty) : expect EXECUTION"
su -s /bin/sh pmos -c 'sudo -n /usr/local/sbin/pstore-export-ro' </dev/null 2>&1; echo "rc=$?"
echo "--- with an argument : must be DENIED"
su -s /bin/sh pmos -c 'sudo -n /usr/local/sbin/pstore-export-ro extra' </dev/null 2>&1; echo "rc=$?"
echo "--- shell : must be DENIED"
su -s /bin/sh pmos -c 'sudo -n /bin/sh -c id' </dev/null 2>&1; echo "rc=$?"
echo "--- cat /etc/shadow : must be DENIED"
su -s /bin/sh pmos -c 'sudo -n /bin/cat /etc/shadow' </dev/null 2>&1; echo "rc=$?"
echo "--- sudo -n -l : granted list"
su -s /bin/sh pmos -c 'sudo -n -l' </dev/null 2>&1; echo "rc=$?"

echo "=== end-to-end helper test with fake pstore records (via sudo) ==="
FAKE=/tmp/fake-pstore
rm -rf "$FAKE"; mkdir -p "$FAKE"
printf 'console record line1\nline2\000binary\377end\n' > "$FAKE/console-ramoops-0"
: > "$FAKE/dmesg-ramoops-0"
head -c 8192 /dev/urandom > "$FAKE/pmsg-ramoops-0"
printf 'x' > "$FAKE/odd name with space"
ln -sf /etc/shadow "$FAKE/evil-symlink"
# Only the PSTORE constant is redirected for the test; the rest of the helper is
# byte-identical to the production file.
sed 's#^PSTORE=/sys/fs/pstore$#PSTORE=/tmp/fake-pstore#' \
    /usr/local/sbin/pstore-export-ro > /tmp/pstore-export-ro-test
install -o root -g root -m 0755 /tmp/pstore-export-ro-test /usr/local/sbin/pstore-export-ro
su -s /bin/sh pmos -c 'sudo -n /usr/local/sbin/pstore-export-ro' </dev/null > "$OUT/fake-capture.txt" 2>"$OUT/fake-capture.err"
echo "rc=$?"
cat "$OUT/fake-capture.err"
head -14 "$OUT/fake-capture.txt"
echo "..."
tail -6 "$OUT/fake-capture.txt"
cp -a "$FAKE/console-ramoops-0" "$FAKE/dmesg-ramoops-0" "$FAKE/pmsg-ramoops-0" "$OUT/"
sha256sum "$OUT/console-ramoops-0" "$OUT/dmesg-ramoops-0" "$OUT/pmsg-ramoops-0" > "$OUT/fake-expected-hashes.txt"
cat "$OUT/fake-expected-hashes.txt"

echo "=== restore the production helper and check hash ==="
install -o root -g root -m 0755 "$WORK/tools/m2/pstore-export-ro" /usr/local/sbin/pstore-export-ro
sha256sum /usr/local/sbin/pstore-export-ro | tee "$OUT/restored-hash.txt"

echo "=== helper direct argument rejection (no sudo) ==="
/usr/local/sbin/pstore-export-ro extra; echo "helper_rc_with_arg=$?"

echo "=== DONE ==="
exit 0
