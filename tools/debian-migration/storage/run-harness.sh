#!/bin/sh
# =============================================================================
# run-harness.sh — entry point for the privileged offline matrix.
#
# HOST-SAFETY MODEL (owner directive 2026-11-22, binding):
#   The Docker Desktop Linux kernel is SHARED with every other container,
#   including `gm1901-rootfs-build`. Detaching loop devices this run did not
#   create can corrupt that build. Therefore:
#     * this script NEVER sweeps /dev/loop*, never uses `losetup -D`,
#       never uses `umount -a`;
#     * all cleanup is ownership-based (lib-ownership.sh): only the devices and
#       mounts recorded by this run are touched;
#     * foreign loop devices/mounts are snapshotted and asserted unchanged;
#     * a hard EXCLUSIVITY GATE requires GM1901_EXCLUSIVE_OK=1, which the
#       operator sets only after confirming that no rootfs build is running.
#
# Usage (on the host, with the build idle):
#   docker run --rm --privileged --platform linux/arm64 \
#       -e GM1901_EXCLUSIVE_OK=1 \
#       -v "C:/AI/phone-to-desk:/w" alpine:3.20 \
#       sh /w/tools/debian-migration/storage/run-harness.sh
#
# The script only installs utility packages (busybox/cpio/zstd/e2fsprogs/
# sfdisk/util-linux) and then execs test-wrapper.sh, which owns all loop/mount
# operations. It creates NO loop device and NO mount itself.
# =============================================================================
set -u

if [ "${GM1901_EXCLUSIVE_OK:-0}" != "1" ]; then
	echo "REFUSING TO RUN: confirm the gm1901-rootfs-build container is idle and" >&2
	echo "pass -e GM1901_EXCLUSIVE_OK=1. The shared Docker VM kernel must not be" >&2
	echo "used for privileged loop/mount tests while a build is running." >&2
	exit 77
fi

echo "installing utility packages (no loop/mount operations here)"
apk add --no-cache e2fsprogs sfdisk cpio zstd util-linux >/dev/null 2>&1 || {
	echo "package installation failed" >&2
	exit 92
}

# Report the kernel-level loop state for the record BEFORE the harness starts.
# Read-only: this never detaches anything.
echo "loop devices attached before the harness:"
losetup -a 2>/dev/null | sed 's/^/  /' || true

exec sh /w/tools/debian-migration/storage/test-wrapper.sh
