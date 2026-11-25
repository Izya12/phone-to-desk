#!/bin/sh
# =============================================================================
# proof-happy-path.sh — isolated full-chain proof for /init.debian (one case)
#
# Proves, in a single privileged arm64 container run, that the shipped wrapper
# really does: outer rw mount -> nested rw mount -> 11 preconditions ->
# mount --move outer into the new root -> util-linux switch_root -> a fake
# Debian /sbin/init running as PID 1 with / and /mnt/debian-host mounted, a
# successful write to the nested root, and the proof file persisted.
#
# HOST-SAFETY (owner directive 2026-11-22): uses lib-ownership.sh. It never
# scans /dev/loop*, never uses `losetup -D` or `umount -a`, records every loop
# device and mount it creates, detaches only those, snapshots foreign loop
# devices/mounts before/after and fails if any of them changed. Exclusivity
# gate: GM1901_EXCLUSIVE_OK=1 (operator confirms no rootfs build is running).
#
#   docker run --rm --privileged --platform linux/arm64 \
#       -e GM1901_EXCLUSIVE_OK=1 -v "HOST:/w" alpine:3.20 \
#       sh /w/tools/debian-migration/storage/proof-happy-path.sh
# =============================================================================
set -u

if [ "${GM1901_EXCLUSIVE_OK:-0}" != "1" ]; then
	echo "REFUSING TO RUN: confirm the gm1901-rootfs-build container is idle and" >&2
	echo "pass -e GM1901_EXCLUSIVE_OK=1." >&2
	exit 77
fi

apk add --no-cache util-linux e2fsprogs sfdisk cpio zstd >/dev/null 2>&1
HERE=$(dirname "$0")
. "$HERE/lib-ownership.sh" || { echo "cannot load lib-ownership.sh" >&2; exit 90; }

T=/proof
rm -rf "$T"; mkdir -p "$T/rdsrc" "$T/pmos" "$T/inner" "$T/verify"
own_init "$T" "happy-path"
own_trap_handlers
FAIL=0
pass() { printf 'PASS  %s\n' "$*"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$*"; }

# --- inputs -----------------------------------------------------------------
zstd -d -q -c /w/artifacts/debian-migration/storage/initramfs-debian.cpio.zst > "$T/ramdisk.cpio"
cpio -idm --quiet -D "$T/rdsrc" < "$T/ramdisk.cpio" || fail "cpio unpack failed"
echo "shipped wrapper sha256: $(sha256sum "$T/rdsrc/init.debian" | cut -d' ' -f1)"

# --- fake userdata: one owned outer loop over a GPT image -------------------
truncate -s 48M "$T/userdata.img"
printf 'label: gpt\nstart=2048, size=16384, type=L\nstart=18432, type=L\n' | sfdisk "$T/userdata.img" >/dev/null 2>&1
OUTER=$(alloc_loop "$T/userdata.img" -P) || { echo "cannot allocate the outer loop"; exit 93; }
for p in /sys/class/block/"$(basename "$OUTER")"p*; do
	[ -e "$p/dev" ] || continue
	n=$(basename "$p"); d=$(cat "$p/dev"); mj=${d%:*}; mn=${d#*:}
	[ -b "/dev/$n" ] || mknod "/dev/$n" b "$mj" "$mn" 2>/dev/null && own_node_add "/dev/$n"
done
sleep 0.2
mkfs.ext2 -q -F "${OUTER}p1"
mkfs.ext4 -q -F "${OUTER}p2"
U1=$(blkid -o value -s UUID "${OUTER}p1")
U2=$(blkid -o value -s UUID "${OUTER}p2")
echo "outer=$OUTER p1 uuid=$U1 p2 uuid=$U2"

# --- nested Debian image with a validation-satisfying fake root -------------
mount -t ext4 "${OUTER}p2" "$T/pmos" || { echo "cannot mount outer p2"; exit 94; }
own_mount_add "$T/pmos"
mkdir -p "$T/pmos/var/lib/debian"
truncate -s 16M "$T/pmos/var/lib/debian/debian-root.img"
mkfs.ext4 -q -F -E lazy_itable_init=0 "$T/pmos/var/lib/debian/debian-root.img"
ILOOP=$(alloc_loop "$T/pmos/var/lib/debian/debian-root.img") || { echo "cannot alloc inner"; exit 95; }
mount -t ext4 "$ILOOP" "$T/inner" || { echo "cannot mount inner"; exit 96; }
own_mount_add "$T/inner"
I="$T/inner"
mkdir -p "$I/bin" "$I/sbin" "$I/etc" "$I/dev" "$I/proc" "$I/sys" "$I/run" \
         "$I/mnt" "$I/tmp" "$I/usr/bin" "$I/usr/lib/systemd" "$I/var" \
         "$I/lib/aarch64-linux-gnu" "$I/lib/firmware" "$I/lib/modules/$(uname -r)"
BB=/w/artifacts/debian-migration/storage/busybox-pkg/x/bin/busybox.static
[ -f "$BB" ] || { echo "missing static busybox $BB"; exit 97; }
cp "$BB" "$I/bin/busybox"; chmod 755 "$I/bin/busybox"
ln -sf busybox "$I/bin/sh"; ln -sf busybox "$I/bin/mount"
cp "$BB" "$I/usr/lib/systemd/systemd"
cp "$BB" "$I/lib/ld-linux-aarch64.so.1"
: > "$I/lib/aarch64-linux-gnu/libc.so.6"
: > "$I/lib/modules/$(uname -r)/placeholder.ko"
: > "$I/lib/firmware/regulatory.db"
printf 'PRETTY_NAME="Debian GNU/Linux 13 (trixie) [proof stand-in]"\nID=debian\nVERSION_ID="13"\n' > "$I/etc/os-release"
cat > "$I/sbin/init" <<'EOF'
#!/bin/busybox sh
echo "FAKE-DEBIAN-INIT-REACHED pid=$$"
/bin/busybox cat /proc/mounts
/bin/busybox grep -q " / " /proc/mounts && echo "ROOT-MOUNTED=yes" || echo "ROOT-MOUNTED=no"
/bin/busybox grep -q " /mnt/debian-host " /proc/mounts && echo "OUTER-MOUNTED=yes" || echo "OUTER-MOUNTED=no"
[ -f /mnt/debian-host/var/lib/debian/debian-root.img ] \
	&& echo "OUTER-BACKING-FILE-REACHABLE=yes" || echo "OUTER-BACKING-FILE-REACHABLE=no"
[ -e /dev/console ] && echo "DEV-CONSOLE-PRESENT=yes" || echo "DEV-CONSOLE-PRESENT=no"
[ -e /dev/loop-control ] && echo "DEV-LOOP-CONTROL=yes" || echo "DEV-LOOP-CONTROL=no"
echo "WRITE-TEST" > /PROOF-INNER-WRITE-OK && echo "INNER-WRITE-OK=yes" || echo "INNER-WRITE-OK=no"
/bin/busybox sync; echo "FAKE-DEBIAN-INIT-DONE"; /bin/busybox poweroff -f
EOF
chmod 755 "$I/sbin/init"
sync; umount "$T/inner"; losetup -d "$ILOOP" 2>/dev/null
umount "$T/pmos"

# --- run the wrapper from a tmpfs root (switch_root requires ramfs/tmpfs) ---
snap_loops  > "$T/pre-loops.txt"
snap_mounts > "$T/pre-mounts.txt"
mkdir -p "$T/tmproot"
echo "===== wrapper run ====="
env DEBIAN_CMDLINE="rdinit=/init.debian debian.boot=1 debian.marker=storage-plan-v1 debian.image=/var/lib/debian/debian-root.img pmos_boot_uuid=$U1 pmos_root_uuid=$U2 debian.outer=$OUTER panic=30" \
unshare -p -f -m /bin/sh -c '
	mount -t tmpfs -o size=64m tmpfs "'"$T"'/tmproot"
	cp -a "'"$T"'/rdsrc/." "'"$T"'/tmproot/"
	mount -t devtmpfs dev "'"$T"'/tmproot/dev" 2>/dev/null || mount --bind /dev "'"$T"'/tmproot/dev"
	exec chroot "'"$T"'/tmproot" /init.debian
' 2>&1 | tee "$T/wrapper.log"

# --- reap anything the test subject left behind, by recorded backing path ---
reap_scratch_loops || echo "NOTE: a test-subject loop could not be detached (container artefact)"

# --- independent read-back of the proof file --------------------------------
mount -t ext4 "${OUTER}p2" "$T/pmos" 2>/dev/null && own_mount_add "$T/pmos"
VLOOP=$(alloc_loop "$T/pmos/var/lib/debian/debian-root.img") || VLOOP=""
if [ -n "$VLOOP" ] && mount -t ext4 "$VLOOP" "$T/verify" 2>/dev/null; then
	own_mount_add "$T/verify"
	if [ -f "$T/verify/PROOF-INNER-WRITE-OK" ]; then
		echo "PROOF-FILE=$(cat "$T/verify/PROOF-INNER-WRITE-OK") => nested rw write persisted"
	else
		echo "PROOF-FILE MISSING"; FAIL=$((FAIL + 1))
	fi
	umount "$T/verify"
fi
[ -n "$VLOOP" ] && losetup -d "$VLOOP" 2>/dev/null
umount "$T/pmos" 2>/dev/null

# --- assertions -------------------------------------------------------------
check() {  # $1 pattern, $2 label
	if grep -q "$1" "$T/wrapper.log" 2>/dev/null; then pass "$2"; else fail "$2"; fi
}
check "outer pmOS root moved to /mnt/debian-host and verified reachable" "outer moved and verified reachable"
check "FAKE-DEBIAN-INIT-REACHED pid=1" "switch_root executed; Debian init runs as PID 1"
check "ROOT-MOUNTED=yes" "Debian root mounted"
check "OUTER-MOUNTED=yes" "outer pmOS fs reachable at /mnt/debian-host"
check "OUTER-BACKING-FILE-REACHABLE=yes" "nested-loop backing file reachable"
check "DEV-CONSOLE-PRESENT=yes" "/dev moved by switch_root"
check "DEV-LOOP-CONTROL=yes" "loop control available after switch_root"
check "INNER-WRITE-OK=yes" "write to the nested root succeeded (rw through both loops)"
check "FAKE-DEBIAN-INIT-DONE" "fake Debian init ran to completion"

# --- foreign-resource assertions -------------------------------------------
snap_loops  > "$T/post-loops.txt"
snap_mounts > "$T/post-mounts.txt"
if [ -f "$T/pre-loops.txt" ]; then
	# the wrapper's nested loops are reaped above; anything left that is not
	# ours must be byte-identical to the pre-run snapshot
	foreign_loops_from "$T/pre-loops.txt"  > "$T/fpre"
	foreign_loops_from "$T/post-loops.txt" > "$T/fpost"
	cmp -s "$T/fpre" "$T/fpost" && pass "foreign loop devices unchanged" \
		|| { fail "a FOREIGN loop device changed"; diff -u "$T/fpre" "$T/fpost" | sed 's/^/  /'; }
	foreign_mounts_from "$T/pre-mounts.txt"  > "$T/mpre"
	foreign_mounts_from "$T/post-mounts.txt" > "$T/mpost"
	cmp -s "$T/mpre" "$T/mpost" && pass "foreign mounts unchanged" \
		|| { fail "a FOREIGN mount changed"; diff -u "$T/mpre" "$T/mpost" | sed 's/^/  /'; }
fi

own_cleanup
assert_no_owned_leaks && pass "zero owned resource leaks" || fail "owned resource leak"
echo "===== summary ====="
if [ "$FAIL" -eq 0 ]; then echo "HAPPY-PATH PROOF: ALL PASS"; else echo "HAPPY-PATH PROOF: $FAIL FAILURE(S)"; fi
exit "$FAIL"
