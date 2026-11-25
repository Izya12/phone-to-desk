#!/usr/bin/env bash
# =============================================================================
# GM1901 Debian STAGE 1 -- interactive, owner-run OFFLINE password helper
# =============================================================================
# Sets (or rotates) the password of user 'pmos' (and optionally root) inside
# build/debian-rootfs/debian-root1.img.
#
# Security properties:
#   * INTERACTIVE ONLY: refuses to run when stdin is not a TTY, so the password
#     can never be fed from a pipe/file/automation.
#   * The password is read by passwd(1) from the terminal and written directly
#     to the image's /etc/shadow.  It is NEVER written to any file, log,
#     artifact or the repository by this script.
#   * The image is mounted read-write only for the duration of the passwd call
#     and unmounted afterwards; nothing else in the image is modified.
#   * Sudo in the image is NORMAL password-required sudo (no NOPASSWD rule).
#
# Exact usage
# -----------
# Windows host (from the repo root; one heavy container, interactive):
#   docker run --rm -it --privileged --platform linux/arm64 \
#     -v C:\AI\phone-to-desk\build\debian-rootfs:/work \
#     -v C:\AI\phone-to-desk\tools\debian-migration\rootfs-build:/tools:ro \
#     debian:trixie bash /tools/set-owner-password.sh
#
# Linux host, as root:
#   sudo bash tools/debian-migration/rootfs-build/set-owner-password.sh \
#        [build/debian-rootfs/debian-root1.img]
# =============================================================================
set -Eeuo pipefail

IMAGE="${1:-/work/debian-root1.img}"
LO=""
MNT=""

die() { echo "FATAL: $*" >&2; exit 1; }

cleanup() {
    if [ -n "$MNT" ] && mountpoint -q "$MNT" 2>/dev/null; then
        umount "$MNT" 2>/dev/null || umount -l "$MNT" 2>/dev/null || true
    fi
    if [ -n "$LO" ]; then losetup -d "$LO" 2>/dev/null || true; fi
    if [ -n "$MNT" ] && [ -d "$MNT" ]; then rmdir "$MNT" 2>/dev/null || true; fi
}
trap cleanup EXIT

[ "$(id -u)" = "0" ] || die "must run as root (use the documented privileged container command)"
[ -t 0 ] || die "no TTY on stdin: this helper is interactive-only; use 'docker run -it' (refusing piped passwords)"
[ -t 1 ] || die "no TTY on stdout: this helper is interactive-only"
[ -f "$IMAGE" ] || die "image not found: $IMAGE (argument 1)"
command -v losetup >/dev/null 2>&1 || die "losetup not available"
command -v chroot  >/dev/null 2>&1 || die "chroot not available"

echo "=================================================================="
echo " GM1901 Debian STAGE 1 -- offline owner password setup"
echo " image: $IMAGE"
echo " Nothing entered here is written to the repository, a log or an"
echo " artifact: the password is stored only in the image's /etc/shadow."
echo "=================================================================="

LO="$(losetup -f --show "$IMAGE")" || die "losetup failed"
echo " loop device: $LO"
MNT="$(mktemp -d)"
mount "$LO" "$MNT" || die "mount failed"
echo " mounted read-write at $MNT"
echo
echo ">>> New password for user 'pmos' (passwd asks twice):"
chroot "$MNT" passwd pmos || die "passwd pmos failed"
echo "   pmos password set."

echo
read -r -p ">>> Also set a root password (console recovery)? [y/N] " ans || ans=n
case "$ans" in
    y|Y)
        chroot "$MNT" passwd root || echo "   root password unchanged (kept locked)."
        ;;
    *)
        echo "   root password left locked."
        ;;
esac

sync
umount "$MNT"; MNT=""
losetup -d "$LO"; LO=""
echo
echo "Done.  The password now lives only in the image /etc/shadow."
echo "Sudo in the image REQUIRES this password (no NOPASSWD rule exists)."
echo
echo "First SSH login (use a SEPARATE known_hosts file so the pinned pmOS file"
echo " .sshwork/known_hosts.displayport is never touched):"
echo "  ssh -i C:\\AI\\phone-to-desk\\.sshwork\\id_ed25519 \\"
echo "      -o UserKnownHostsFile=C:\\AI\\phone-to-desk\\.sshwork\\known_hosts.debian-test \\"
echo "      -o StrictHostKeyChecking=accept-new pmos@<debian-ip>"
