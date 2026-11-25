#!/bin/bash
# GM1901 Debian first-boot credential helper (STAGE 1, minimal rootfs).
#
# NO password is stored in the image.  Sudo is NORMAL password-required sudo
# (user 'pmos' is in the sudo group; there is NO NOPASSWD rule anywhere).
# The recommended flow is to set the password OFFLINE before the first boot
# with tools/debian-migration/rootfs-build/set-owner-password.sh, so no
# password ever touches the repository.
#
# This in-image helper stays useful to rotate/change passwords later and to
# confirm the sudo policy.  Run it at the console (after logging in) or over
# SSH:
#
#     sudo /usr/local/sbin/gm1901-firstboot-setup
#
set -u

echo "=================================================================="
echo " GM1901 Debian credential helper (STAGE 1)"
echo " This image stores NO password. Set or rotate one now; it is"
echo " written only to this image's /etc/shadow."
echo "=================================================================="

if ! id pmos >/dev/null 2>&1; then
    echo "ERROR: user 'pmos' does not exist -- run this on the Debian image." >&2
    exit 1
fi

echo
echo ">>> New password for user 'pmos':"
passwd pmos || { echo "ERROR: could not set the pmos password" >&2; exit 1; }

echo
echo ">>> Optional: new password for 'root' (console recovery; empty = keep locked):"
if passwd root; then
    echo "root password set (root SSH login stays disabled by sshd policy)."
else
    echo "root password unchanged / locked."
fi

echo
echo ">>> SSH policy: PUBLIC-KEY ONLY (PasswordAuthentication no, PermitRootLogin no)."
echo "    This password is used for sudo/console locally; it is NOT a remote login path."
echo
echo ">>> Sudo policy check:"
echo "    sudoers NOPASSWD rules: $(grep -R 'NOPASSWD' /etc/sudoers /etc/sudoers.d 2>/dev/null | wc -l) (expected 0)"
echo "    sudo group members:     $(awk -F: '$1=="sudo"{print $4}' /etc/group)"
echo "    sudo now requires the password you just set."

if [ ! -f /etc/ssh/ssh_host_ed25519_key ]; then
    echo
    echo ">>> Regenerating SSH host keys:"
    ssh-keygen -A
fi

echo
echo ">>> Status:"
echo "    ssh:            $(systemctl is-enabled ssh 2>/dev/null || echo unknown)"
echo "    NetworkManager: $(systemctl is-enabled NetworkManager 2>/dev/null || echo unknown)"
echo "    bluetooth:      $(systemctl is-enabled bluetooth 2>/dev/null || echo unknown)"
echo
echo "Reminder: use a SEPARATE known_hosts file for this Debian test, e.g."
echo "  .sshwork/known_hosts.debian-test  (never the pinned pmOS file)."
echo "Done."
