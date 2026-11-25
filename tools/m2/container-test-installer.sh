#!/bin/sh
# Container test of the generated self-contained installer + uninstaller.
# arm64 Alpine with sudo-rs 0.2.15; does not touch the phone.
set -u

WORK=${WORK:-/work}
OUT="$WORK/artifacts/m2-preflight/container-test"
mkdir -p "$OUT"

echo "=== container ==="
cat /etc/alpine-release 2>/dev/null || true
uname -m

echo "=== prerequisites (mirroring the phone) ==="
apk add --no-cache sudo-rs coreutils >/dev/null 2>&1 || apk add --no-cache sudo-rs >/dev/null 2>&1
sudo -V
id pmos 2>/dev/null || adduser -D -s /bin/sh pmos
install -o root -g root -m 0440 /dev/stdin /etc/sudoers <<'EOF'
## sudoers file (pmOS postmarketos-base template, reproduced for the test)
root ALL=(ALL) ALL
%wheel ALL=(ALL) ALL
Defaults pwfeedback
@includedir /etc/sudoers.d
EOF
install -d -o root -g root -m 0755 /etc/sudoers.d
stat -c '%A %U:%G %n' /etc/sudoers /etc/sudoers.d
for t in install su visudo sudo base64 sha256sum stat grep sed head cat id; do
    printf '%-10s %s\n' "$t" "$(command -v "$t" 2>/dev/null || echo MISSING)"
done

echo "=== run the generated installer (root, as the owner would) ==="
sh "$WORK/tools/m2/install-pstore-helper.sh" > "$OUT/installer-transcript.txt" 2>&1
echo "installer_rc=$?"
cat "$OUT/installer-transcript.txt"

echo "=== post-install state ==="
ls -l /usr/local/sbin/pstore-export-ro /etc/sudoers.d/90-pmos-agent-diagnostics 2>&1
sha256sum /usr/local/sbin/pstore-export-ro /etc/sudoers.d/90-pmos-agent-diagnostics 2>&1 | tee "$OUT/installed-hashes.txt"
echo "--- sudo -n -l as pmos"
su -s /bin/sh pmos -c 'sudo -n -l' 2>&1
echo "--- allowed capture as pmos (container pstore is empty)"
su -s /bin/sh pmos -c 'sudo -n /usr/local/sbin/pstore-export-ro' 2>&1 | head -8
echo "--- argument must be denied"
su -s /bin/sh pmos -c 'sudo -n /usr/local/sbin/pstore-export-ro bad' 2>&1; echo "rc=$?"
echo "--- shell must be denied"
su -s /bin/sh pmos -c 'sudo -n /bin/sh -c id' 2>&1; echo "rc=$?"

echo "=== idempotent re-run (must refuse to clobber but accept identical) ==="
sh "$WORK/tools/m2/install-pstore-helper.sh" > "$OUT/installer-rerun.txt" 2>&1
echo "rerun_rc=$?"
tail -5 "$OUT/installer-rerun.txt"

echo "=== uninstaller ==="
sh "$WORK/tools/m2/uninstall-pstore-helper.sh" > "$OUT/uninstaller-transcript.txt" 2>&1
echo "uninstall_rc=$?"
cat "$OUT/uninstaller-transcript.txt"
ls -l /usr/local/sbin/pstore-export-ro /etc/sudoers.d/90-pmos-agent-diagnostics 2>&1

echo "=== DONE ==="
exit 0
