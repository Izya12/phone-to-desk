#!/bin/sh
# READ-ONLY verification of the installed restricted pstore helper.
echo "utc=$(date -u)"
echo "boot_id=$(cat /proc/sys/kernel/random/boot_id)"
echo "=== installed files ==="
ls -l /usr/local/sbin/pstore-export-ro /etc/sudoers.d/90-pmos-agent-diagnostics 2>&1
sha256sum /usr/local/sbin/pstore-export-ro /etc/sudoers.d/90-pmos-agent-diagnostics 2>&1
echo "--- parent dirs"
stat -c '%A %U:%G %n' /usr /usr/local /usr/local/sbin 2>&1
echo "--- /etc/sudoers metadata (should be unchanged 0440 503B)"
stat -c '%A %U:%G %s %n' /etc/sudoers 2>&1
echo "=== policy as seen by pmos ==="
sudo -n -l 2>&1
echo "=== positive: allowed helper must run (no password) ==="
sudo -n /usr/local/sbin/pstore-export-ro 2>&1 | head -5
echo "rc=$?"
echo "=== negative tests (all must be denied) ==="
sudo -n /usr/local/sbin/pstore-export-ro extra >/dev/null 2>&1; echo "arg_rc=$?"
sudo -n /bin/sh -c 'id' >/dev/null 2>&1; echo "shell_rc=$?"
sudo -n /bin/cat /etc/shadow >/dev/null 2>&1; echo "cat_rc=$?"
sudo -n /bin/ls /root >/dev/null 2>&1; echo "ls_root_rc=$?"
echo "=== wheel (ALL) ALL must still require a password: sudo -n /bin/true must fail ==="
sudo -n /bin/true >/dev/null 2>&1; echo "root_all_nopasswd_rc=$?"
echo "=== staged installer cleanup ==="
ls -l /tmp/m2-install-*.sh 2>&1
rm -f /tmp/m2-install-*.sh 2>&1
echo "after cleanup:"; ls -l /tmp/m2-install-*.sh 2>&1
echo "DONE"
