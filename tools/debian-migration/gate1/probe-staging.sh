set -u
echo "--- ownership / fs of candidate staging locations"
ls -ld /home /home/pmos /var/lib /var/lib/debian 2>&1
findmnt -T /home/pmos -o TARGET,SOURCE,FSTYPE,OPTIONS -n 2>&1 || true
findmnt -T /var/lib -o TARGET,SOURCE,FSTYPE,OPTIONS -n 2>&1 || true
echo "--- unprivileged write probes (NO write performed: test -w only)"
for d in /home/pmos /var/lib /var/lib/debian /tmp; do if [ -e "$d" ]; then if [ -w "$d" ]; then echo "$d WRITABLE"; else echo "$d NOT-WRITABLE"; fi; else echo "$d ABSENT"; fi; done
echo "--- install / chown / chmod / mkdir tools"
for t in install chown chmod mkdir rm mv; do printf "%s=" $t; command -v $t || echo MISSING; done
install --help 2>&1 | head -12
echo "--- sshd policy (read-only, via sudo)"
printf '%s\n' pmos | sudo -S -p '' sh -c 'echo "permitrootlogin:"; grep -Ei "^[[:space:]]*PermitRootLogin" /etc/ssh/sshd_config 2>/dev/null; echo "pubkey:"; grep -Ei "^[[:space:]]*PubkeyAuthentication" /etc/ssh/sshd_config 2>/dev/null; echo "passwordauth:"; grep -Ei "^[[:space:]]*PasswordAuthentication" /etc/ssh/sshd_config 2>/dev/null; echo "root_ssh_dir:"; ls -la /root/.ssh 2>&1; echo "passwd_pmos:"; getent passwd pmos; echo "passwd_root:"; getent passwd root' 2>&1
echo "--- /var/lib/debian absent confirmation + free"
ls -la /var/lib/debian 2>&1
df -B1 / | tail -1