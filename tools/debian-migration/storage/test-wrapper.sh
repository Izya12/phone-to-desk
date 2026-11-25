#!/bin/sh
# =============================================================================
# test-wrapper.sh — offline failure-injection + rollback matrix for /init.debian
#
# Rewritten 2026-11-22 after the owner's host-safety directive: cleanup is now
# based on STRICT RESOURCE OWNERSHIP (see lib-ownership.sh). This script never
# iterates /dev/loop*, never uses `losetup -D`, never uses `umount -a`, and only
# detaches/unmounts the exact resources it recorded. Foreign loop devices and
# mounts are snapshotted before/after every case and must be unchanged.
#
# It runs the SHIPPED initramfs tree (real aarch64 musl binaries: busybox,
# util-linux losetup/blkid/switch_root) as PID 1 inside a privileged arm64
# container, against a fake GPT "userdata" device. No physical device is
# touched, and nothing here is a hardware validation claim.
#
# EXCLUSIVITY GATE: privileged loop/mount tests must not run while the
# `gm1901-rootfs-build` container is active (shared Docker VM kernel). The
# operator sets GM1901_EXCLUSIVE_OK=1 only after confirming the build is idle:
#
#   docker run --rm --privileged --platform linux/arm64 \
#       -e GM1901_EXCLUSIVE_OK=1 -v "HOST:/w" alpine:3.20 \
#       sh /w/tools/debian-migration/storage/run-harness.sh
#
# Scratch budget: 48 MB "userdata" image + 16 MB nested image per case.
# =============================================================================
set -u

W=${W:-/w}
STORAGE="$W/artifacts/debian-migration/storage"
HERE=$(dirname "$0")
T=/test
KR=$(uname -r)
FAIL=0
PASSED=0
BROKEN=0
RESULTS="$T/results.txt"

. "$HERE/lib-ownership.sh" || { echo "cannot load lib-ownership.sh" >&2; exit 90; }

pass() { PASSED=$((PASSED + 1)); printf 'PASS  %s\n' "$*" | tee -a "$RESULTS"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$*" | tee -a "$RESULTS"; }
infra() { BROKEN=$((BROKEN + 1)); printf 'BROKEN/INFRA  %s\n' "$*" | tee -a "$RESULTS"; }
casehdr() { printf '\n=== CASE %s ===\n' "$*" | tee -a "$RESULTS"; }
note() { printf '\n=== %s ===\n' "$*"; }
assert_grep()     { grep -q "$2" "$1" 2>/dev/null && pass "$3" || fail "$3 [missing '$2']"; }
assert_not_grep() { grep -q "$2" "$1" 2>/dev/null && fail "$3 [found '$2']" || pass "$3"; }
assert_artifact() {  # $1 path, $2 expected sha256, $3 label
	local got
	got=$(sha256sum "$1" 2>/dev/null | cut -d' ' -f1)
	[ "$got" = "$2" ] && pass "$3: sha256 matches ($2)" || fail "$3: expected $2, got $got"
}
residual_of() { cat "$T/.cases/$1.residual-loops" 2>/dev/null || echo 0; }

# --- exclusivity gate --------------------------------------------------------
if [ "${GM1901_EXCLUSIVE_OK:-0}" != "1" ]; then
	echo "REFUSING TO RUN: the privileged loop/mount matrix needs exclusive access"
	echo "to the shared Docker VM kernel. Confirm that no gm1901-rootfs-build"
	echo "container is running, then set GM1901_EXCLUSIVE_OK=1." >&2
	exit 77
fi

# --- harness-owned loop devices this run reused across cases -----------------
OUTER=""            # current owned outer container device
CASE_PRE="/dev/null"
CASE_SLUG=""

note "0. environment"
rm -rf "$T"; mkdir -p "$T"
: > "$RESULTS"
busybox | head -1
echo "kernel: $(uname -a)  release: $KR"
[ "$(uname -m)" = "aarch64" ] && pass "arm64 container (runs the shipped aarch64 binaries)" \
	|| fail "not an aarch64 container"
for t in mkfs.ext4 sfdisk cpio zstd losetup; do
	command -v "$t" >/dev/null && pass "$t present" || fail "$t missing"
done

# ownership init: snapshots of the WHOLE RUN (foreign resources must never move)
own_init "$T" "matrix" || { echo "own_init failed"; exit 91; }
# The Docker VM kernel has max_loop=8 and devices left attached by an earlier
# aborted lab run reduce the pool. This lab never detaches a foreign device, so
# it only WARNS and requires at least 4 free slots for the run to be meaningful.
LOOPS_ATTACHED=$(count_lines "$OWN_PRE_LOOPS")
FREE_SLOTS=$((8 - LOOPS_ATTACHED))
echo "loop pool: $LOOPS_ATTACHED attached at run start, $FREE_SLOTS free slot(s) of 8"
[ "$FREE_SLOTS" -ge 4 ] && pass "loop pool has >=4 free slots ($FREE_SLOTS)" \
	|| { infra "loop pool exhausted ($FREE_SLOTS free): aborting before any case"; exit 79; }
own_trap_handlers

# re-mount the owned outer partition if needed so a nested (test-subject) loop
# whose backing file lives on it can flush and be detached by reap_scratch_loops
mount_owned_outer_if_possible() {
	[ -n "$OUTER" ] || return 1
	[ -b "${OUTER}p2" ] || return 1
	mountpoint -q "$T/pmos" 2>/dev/null && return 0
	mount -t ext4 "${OUTER}p2" "$T/pmos" 2>/dev/null && own_mount_add "$T/pmos"
}

# --- helpers -----------------------------------------------------------------
make_part_nodes() {
	# $1 = loop device we own. Creates only its partition nodes (recorded).
	local p n d mj mn
	for p in /sys/class/block/"$(basename "$1")"p*; do
		[ -e "$p/dev" ] || continue
		n=$(basename "$p")
		[ -b "/dev/$n" ] && continue
		d=$(cat "$p/dev"); mj=${d%:*}; mn=${d#*:}
		if mknod "/dev/$n" b "$mj" "$mn" 2>/dev/null; then own_node_add "/dev/$n"; fi
	done
}

new_outer() {
	# Allocate a FRESH owned outer loop over the fake userdata image. The
	# previous outer is OURS, so it is detached explicitly by name (never by
	# scanning /dev) before a new device is allocated - the shared kernel has a
	# small loop pool.
	umount "$T/pmos" 2>/dev/null
	if [ -n "$OUTER" ]; then
		losetup -d "$OUTER" 2>/dev/null
		if snap_loops | grep -q "^$OUTER:"; then
			echo "NOTE: previous owned outer $OUTER is still busy (left recorded for final cleanup)"
		else
			echo "released previous owned outer $OUTER (verified)"
		fi
		OUTER=""
	fi
	OUTER=$(alloc_loop "$T/userdata.img" -P) || {
		case $? in
			2) fail "RACE allocating the fake userdata loop (aborting case)";;
			*) fail "cannot allocate a free loop device for the fake userdata";;
		esac
		OUTER=""
		return 1
	}
	make_part_nodes "$OUTER"
	sleep 0.1
	return 0
}

mount_outer() {
	umount "$T/pmos" 2>/dev/null
	new_outer || return 1
	mount -t ext4 "${OUTER}p2" "$T/pmos" || return 1
	own_mount_add "$T/pmos"
	return 0
}
umount_outer() { umount "$T/pmos" 2>/dev/null; }

# --- per-case foreign-resource evidence --------------------------------------
subject_residual_count() {
	# $1 = loop snapshot file -> number of test-subject loops still attached
	# that this run can attribute to itself (rule a/b/c) and did not own.
	local line dev backing n=0
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		dev="$(device_of_loop_line "$line")"
		backing="$(backing_of_loop_line "$line")"
		in_run_pre_snapshot "$dev" && continue
		is_owned_loop "$dev" && continue
		loop_is_attributable "$dev" "$backing" || continue
		n=$((n + 1))
	done < "$1"
	echo "$n"
}

case_begin() {
	CASE_SLUG="$1"
	CASE_DIR="$T/.cases"
	mkdir -p "$CASE_DIR"
	CASE_PRE="$CASE_DIR/$CASE_SLUG"
	snap_loops  > "$CASE_PRE.pre-loops"
	snap_mounts > "$CASE_PRE.pre-mounts"
	{
		printf '\n--- %s: loops BEFORE the case ---\n' "$CASE_SLUG"
		sed 's/^/  /' "$CASE_PRE.pre-loops"
		printf '%s: total mounts BEFORE the case: %s\n' "$CASE_SLUG" "$(count_lines "$CASE_PRE.pre-mounts")"
	} >> "$RESULTS"
}

case_end() {
	local slug="$1" rc=0
	snap_loops  > "$CASE_PRE.post-loops"
	snap_mounts > "$CASE_PRE.post-mounts"
	{
		printf -- '--- %s: loops AFTER the case ---\n' "$slug"
		sed 's/^/  /' "$CASE_PRE.post-loops"
	} >> "$RESULTS"
	# ACTUAL residual state of the test subject, observed BEFORE reaping.
	# Loop devices are global kernel objects, so they are directly observable
	# here. Mounts made inside the case's private mount namespace die with that
	# namespace, so mount residuals are evidenced by the wrapper's own verified
	# /proc/mounts checks inside the namespace (logged) plus this row.
	CASE_RESIDUAL_LOOPS=$(subject_residual_count "$CASE_PRE.post-loops")
	echo "$CASE_RESIDUAL_LOOPS" > "$CASE_PRE.residual-loops"
	printf '%s: ACTUAL residual test-subject loop devices after the case: %s\n' \
		"$slug" "$CASE_RESIDUAL_LOOPS" | tee -a "$RESULTS"
	foreign_state_unchanged "$slug" "$CASE_PRE.pre-loops" "$CASE_PRE.post-loops" loops \
		&& pass "$slug: foreign loop devices unchanged" \
		|| fail "$slug: a FOREIGN loop device changed or disappeared" | tee -a "$RESULTS"
	foreign_state_unchanged "$slug" "$CASE_PRE.pre-mounts" "$CASE_PRE.post-mounts" mounts \
		&& pass "$slug: foreign mounts unchanged" \
		|| fail "$slug: a FOREIGN mount changed or disappeared" | tee -a "$RESULTS"
	if reap_scratch_loops; then
		pass "$slug: test-subject nested loops reaped (none left behind)"
	else
		infra "$slug: a loop created by the test subject could not be detached (container artefact)"
	fi
	return 0
}

# =============================================================================
note "1. SAFE-1 self-test: a FOREIGN loop device must survive a full case"
# =============================================================================
FOREIGN_IMG=/var/tmp/foreign-loop-selftest.img
FOREIGN_DEV=""
rm -f "$FOREIGN_IMG"
truncate -s 8M "$FOREIGN_IMG"
FOREIGN_DEV=$(losetup --show -f "$FOREIGN_IMG" 2>/dev/null) || FOREIGN_DEV=""
if [ -z "$FOREIGN_DEV" ]; then
	infra "SAFE-1: cannot create the foreign fixture loop device"
else
	echo "SAFE-1 fixture: $FOREIGN_DEV <- $FOREIGN_IMG (NOT registered as owned)"
	FOREIGN_LINE_PRE=$(snap_loops | grep "^$FOREIGN_DEV:")
	echo "SAFE-1 fixture line: $FOREIGN_LINE_PRE"
fi

# a full case needs the shipped initramfs tree; unpack it first
RAMDISK_ZST="$STORAGE/initramfs-debian.cpio.zst"
if [ ! -f "$RAMDISK_ZST" ]; then
	infra "missing $RAMDISK_ZST (run build_boot_image.py --all)"
else
	mkdir -p "$T/rdsrc"
	zstd -d -q -c "$RAMDISK_ZST" > "$T/ramdisk.cpio"
	cpio -idm --quiet -D "$T/rdsrc" < "$T/ramdisk.cpio" \
		&& pass "shipped ramdisk unpacked (cpio accepted by a real cpio parser)" \
		|| fail "cpio unpack failed (malformed archive)"
	WRAPPER_SHA=$(sha256sum "$T/rdsrc/init.debian" | cut -d' ' -f1)
	echo "shipped wrapper sha256: $WRAPPER_SHA"
	grep -q "$WRAPPER_SHA" "$STORAGE/boot-debian-test.build.json" \
		&& pass "wrapper sha256 matches the build manifest" || fail "wrapper sha in manifest mismatch"
	# frozen artifact integrity, asserted BEFORE the matrix runs
	assert_artifact "$W/build/debian-rootfs/boot-debian-test.img" \
		"9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a" "PRE-RUN frozen boot image"
	[ "$(stat -c %s "$W/build/debian-rootfs/boot-debian-test.img" 2>/dev/null)" = "25808896" ] \
		&& pass "PRE-RUN frozen boot image: size 25 808 896 B" || fail "PRE-RUN frozen boot image: wrong size"
	assert_artifact "$RAMDISK_ZST" \
		"dcaa9f492544fdc071cdc2d592df985446160b4f73b98075e9ab395fbbe644d3" "PRE-RUN frozen initramfs"
	assert_artifact "$T/rdsrc/init.debian" \
		"9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe" "PRE-RUN frozen wrapper"
	BADMODES=$(cpio -itv < "$T/ramdisk.cpio" 2>&1 | grep -ci "unknown\|cannot" || true)
	[ "${BADMODES:-0}" = "0" ] && pass "cpio has no unknown-file-type entries" \
		|| fail "cpio reports $BADMODES rejected entries"

	# --- fake userdata image (one file, reused by every case) ----------------
	truncate -s 48M "$T/userdata.img"
	sfdisk "$T/userdata.img" >/dev/null 2>&1 <<'EOF'
label: gpt
start=2048, size=16384, type=L
start=18432, type=L
EOF
	# partition UUIDs are read once via the first owned attach and stay stable
	if new_outer; then
		mkfs.ext2 -q -F "${OUTER}p1" 2>/dev/null
		mkfs.ext4 -q -F "${OUTER}p2" 2>/dev/null
		BOOT_UUID=$(blkid -o value -s UUID "${OUTER}p1")
		ROOT_UUID=$(blkid -o value -s UUID "${OUTER}p2")
		echo "p1 (pmOS boot stand-in) UUID=$BOOT_UUID"
		echo "p2 (pmOS root stand-in) UUID=$ROOT_UUID"
		[ -n "$BOOT_UUID" ] && [ -n "$ROOT_UUID" ] && pass "GPT partition UUIDs readable" || fail "blkid UUID"
	else
		infra "cannot attach the fake userdata device at all; matrix cannot run"
		FAIL=$((FAIL + 1))
	fi
fi

# SAFE-1: run one full failure/rollback case while the foreign fixture exists
if [ -n "$FOREIGN_DEV" ] && [ -n "${BOOT_UUID:-}" ]; then
	casehdr "SAFE-1 foreign loop survival (control case)"
	case_begin safe1
	make_tree "$T/tsafe1" init_stub
	run_wrapper "$T/tsafe1" "quiet splash pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID" "$T/tsafe1.log" 20
	case_end safe1
	FOREIGN_LINE_POST=$(snap_loops | grep "^$FOREIGN_DEV:")
	echo "SAFE-1 fixture line after the case: $FOREIGN_LINE_POST"
	[ -n "$FOREIGN_LINE_PRE" ] && [ "$FOREIGN_LINE_PRE" = "$FOREIGN_LINE_POST" ] \
		&& pass "SAFE-1: the foreign loop device is byte-identical before/after a full case" \
		|| fail "SAFE-1: the foreign loop device was modified or disappeared"
	[ -f "$FOREIGN_IMG" ] && pass "SAFE-1: the foreign backing file still exists" \
		|| fail "SAFE-1: the foreign backing file disappeared"
	assert_grep "$T/tsafe1.log" "ORIGINAL-INIT-REACHED" "SAFE-1: the case really ran (original /init reached)"
	# SAFE-1 fixture is this self-test's own object: detach it explicitly, by name
	losetup -d "$FOREIGN_DEV" 2>/dev/null
	snap_loops | grep -q "^$FOREIGN_DEV:" \
		&& fail "SAFE-1: fixture detach failed" \
		|| pass "SAFE-1: fixture detached explicitly by name (never by scanning /dev)"
	rm -f "$FOREIGN_IMG"
fi

# =============================================================================
note "2. builders and runners"
# =============================================================================
build_inner() {
	# $1 variant: ok|no_init|init_noexec|osrelease_wrong|no_modules
	local v="${1:-ok}" iloop
	umount "$T/inner" 2>/dev/null
	rm -f "$T/inner.img"
	truncate -s 16M "$T/inner.img"
	mkfs.ext4 -q -F -E lazy_itable_init=0 "$T/inner.img"
	iloop=$(alloc_loop "$T/inner.img") || return 1
	mount -t ext4 "$iloop" "$T/inner" || return 1
	own_mount_add "$T/inner"
	mkdir -p "$T/inner/bin" "$T/inner/sbin" "$T/inner/etc" "$T/inner/dev" \
	         "$T/inner/proc" "$T/inner/sys" "$T/inner/run" "$T/inner/mnt" \
	         "$T/inner/tmp" "$T/inner/usr/bin" "$T/inner/usr/lib/systemd" \
	         "$T/inner/var" "$T/inner/lib/aarch64-linux-gnu" "$T/inner/lib/firmware"
	# The fake Debian root has no musl loader, so its /sbin/init must be a
	# STATIC aarch64 busybox (the container's /bin/busybox is dynamically linked).
	local BB="$STORAGE/busybox-pkg/x/bin/busybox.static"
	[ -f "$BB" ] || BB=/bin/busybox
	cp "$BB" "$T/inner/bin/busybox"; chmod 755 "$T/inner/bin/busybox"
	ln -sf busybox "$T/inner/bin/sh"; ln -sf busybox "$T/inner/bin/mount"
	cp "$BB" "$T/inner/usr/lib/systemd/systemd"
	cp "$BB" "$T/inner/lib/ld-linux-aarch64.so.1"
	: > "$T/inner/lib/aarch64-linux-gnu/libc.so.6"
	mkdir -p "$T/inner/lib/modules/$KR"; : > "$T/inner/lib/modules/$KR/placeholder.ko"
	mkdir -p "$T/inner/lib/firmware"; : > "$T/inner/lib/firmware/regulatory.db"
	[ "$v" = "no_modules" ] && rm -rf "$T/inner/lib/modules/$KR"
	case "$v" in
		osrelease_wrong) printf 'PRETTY_NAME="Alpine Linux"\nID=alpine\n' > "$T/inner/etc/os-release" ;;
		*) printf 'PRETTY_NAME="Debian GNU/Linux 13 (trixie) [harness stand-in]"\nID=debian\nVERSION_ID="13"\n' \
			> "$T/inner/etc/os-release" ;;
	esac
	case "$v" in
		no_init) : > "$T/inner/sbin/init"; chmod 755 "$T/inner/sbin/init" ;;
		init_noexec) printf '#!/bin/sh\necho should-not-run\n' > "$T/inner/sbin/init"; chmod 644 "$T/inner/sbin/init" ;;
		*)
			cat > "$T/inner/sbin/init" <<'INITEOF'
#!/bin/sh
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
INITEOF
			chmod 755 "$T/inner/sbin/init" ;;
	esac
	sync
	umount "$T/inner"
	losetup -d "$iloop" 2>/dev/null     # explicit owned device, by name
	return 0
}

install_inner_to_outer() {
	mount_outer || return 1
	mkdir -p "$T/pmos/var/lib/debian"
	cp "$T/inner.img" "$T/pmos/var/lib/debian/debian-root.img"
	sync
	umount "$T/pmos"
	return 0
}

make_tree() {
	local dst="$1"; shift
	rm -rf "$dst"
	cp -al "$T/rdsrc" "$dst" 2>/dev/null || cp -a "$T/rdsrc" "$dst"
	local a p
	for a in "$@"; do
		case "$a" in
			init_stub) rm -f "$dst/init"
				cat > "$dst/init" <<'EOF'
#!/bin/busybox ash
echo "ORIGINAL-INIT-REACHED (stand-in for the proven pmOS /init)"
if grep -q " /proc " /proc/mounts 2>/dev/null; then echo "PROC-WAS-LEFT-MOUNTED=yes"; else echo "PROC-WAS-LEFT-MOUNTED=no"; fi
echo "LOOPS=$(/usr/bin/losetup -a 2>/dev/null | /bin/busybox wc -l)"
exit 0
EOF
				chmod 755 "$dst/init" ;;
			init_noexec) rm -f "$dst/init"
				printf '#!/bin/busybox ash\necho should-not-run\n' > "$dst/init"; chmod 644 "$dst/init" ;;
			mount_fail_pat=*) p="${a#mount_fail_pat=}"; rm -f "$dst/usr/bin/mount"
				cat > "$dst/usr/bin/mount" <<EOF
#!/bin/busybox sh
case "\$*" in *"$p"*) echo "INJECTED-MOUNT-FAILURE: \$*" >&2; exit 32 ;; esac
exec /bin/busybox mount "\$@"
EOF
				chmod 755 "$dst/usr/bin/mount" ;;
			mount_noop_pat=*) p="${a#mount_noop_pat=}"; rm -f "$dst/usr/bin/mount"
				cat > "$dst/usr/bin/mount" <<EOF
#!/bin/busybox sh
case "\$*" in *"$p"*) echo "INJECTED-MOUNT-NOOP: \$*" >&2; exit 0 ;; esac
exec /bin/busybox mount "\$@"
EOF
				chmod 755 "$dst/usr/bin/mount" ;;
			umount_fail_pat=*) p="${a#umount_fail_pat=}"; rm -f "$dst/usr/bin/umount"
				cat > "$dst/usr/bin/umount" <<EOF
#!/bin/busybox sh
case "\$*" in *"$p"*) echo "INJECTED-UMOUNT-FAILURE: \$*" >&2; exit 36 ;; esac
exec /bin/busybox umount "\$@"
EOF
				chmod 755 "$dst/usr/bin/umount" ;;
			losetup_fail_pat=*) p="${a#losetup_fail_pat=}"; rm -f "$dst/usr/bin/losetup.real"
				mv "$dst/usr/bin/losetup" "$dst/usr/bin/losetup.real"
				cat > "$dst/usr/bin/losetup" <<EOF
#!/bin/busybox sh
case "\$*" in *"$p"*) echo "INJECTED-LOSETUP-FAILURE: \$*" >&2; exit 33 ;; esac
exec /usr/bin/losetup.real "\$@"
EOF
				chmod 755 "$dst/usr/bin/losetup" ;;
			losetup_detach_fail_pat=*) p="${a#losetup_detach_fail_pat=}"; rm -f "$dst/usr/bin/losetup.real"
				mv "$dst/usr/bin/losetup" "$dst/usr/bin/losetup.real"
				cat > "$dst/usr/bin/losetup" <<EOF
#!/bin/busybox sh
if [ "\$1" = "-d" ]; then
	case "\$(/usr/bin/losetup.real -a 2>/dev/null | grep "^\$2:")" in
		*"$p"*) echo "INJECTED-DETACH-FAILURE: \$*" >&2; exit 35 ;;
	esac
fi
exec /usr/bin/losetup.real "\$@"
EOF
				chmod 755 "$dst/usr/bin/losetup" ;;
			switch_root_fail) rm -f "$dst/usr/bin/switch_root"
				cat > "$dst/usr/bin/switch_root" <<'EOF'
#!/bin/busybox sh
echo "INJECTED-SWITCH_ROOT-FAILURE: $*" >&2
exit 34
EOF
				chmod 755 "$dst/usr/bin/switch_root" ;;
		esac
	done
}

run_wrapper() {  # $1 tree, $2 cmdline, $3 log, $4 timeout
	umount "$T/pmos" 2>/dev/null
	# fresh owned outer per case: never reuse a device a previous case may hold
	new_outer || { echo "HARNESS: no free loop device for this case" > "$3"; return 1; }
	CL=$(printf '%s' "$2" | sed "s|@OUTER@|$OUTER|g")
	# Run the wrapper from a TMPFS root: util-linux switch_root requires the old
	# root to be ramfs/tmpfs (the real initramfs is rootfs), otherwise it prints
	# "old root filesystem is not an initramfs" and skips the cleanup helper.
	mkdir -p "$1.tmpfsroot"
	env DEBIAN_CMDLINE="$CL" timeout -k 3 "$4" \
	unshare -p -f -m /bin/sh -c '
		mount -t tmpfs -o size=64m tmpfs "'"$1"'.tmpfsroot" 2>/dev/null || exit 70
		cp -a "'"$1"'/." "'"$1"'.tmpfsroot/"
		mount -t devtmpfs dev "'"$1"'.tmpfsroot/dev" 2>/dev/null || mount --bind /dev "'"$1"'.tmpfsroot/dev"
		L=$(command -v losetup)
		echo "HARNESS-CHILD: loops=[$($L -a 2>/dev/null | tr "\n" "|")]" >&2
		echo "HARNESS-CHILD: root is tmpfs, so switch_root treats it as an initramfs" >&2
		exec chroot "'"$1"'.tmpfsroot" /init.debian
	' >"$3" 2>&1
	echo "$?" > "$3.rc"
	return 0
}

D() { printf "debian.boot=1 pmos_boot_uuid=%s pmos_root_uuid=%s debian.outer=@OUTER@" "$BOOT_UUID" "$ROOT_UUID"; }

# =============================================================================
note "3. BASELINE MATRIX (B1-B14) and ROLLBACK MATRIX (RB-1..RB-8)"
# =============================================================================
casehdr "B1 control: no marker -> proven pmOS hand-over, zero side effects"
case_begin b1
make_tree "$T/b1" init_stub
run_wrapper "$T/b1" "quiet splash pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID pmos_rootfsopts=defaults" "$T/b1.log" 20
case_end b1
assert_grep "$T/b1.log" "ORIGINAL-INIT-REACHED" "B1: original /init reached"
assert_grep "$T/b1.log" "PROC-WAS-LEFT-MOUNTED=no" "B1: /proc restored before hand-over"
assert_not_grep "$T/b1.log" "wrapper: mode=debian" "B1: Debian chain not started"

casehdr "B2 explicit debian.fallback -> proven pmOS hand-over"
case_begin b2
make_tree "$T/b2" init_stub
run_wrapper "$T/b2" "$(D) debian.fallback" "$T/b2.log" 20
case_end b2
assert_grep "$T/b2.log" "debian.fallback requested" "B2: diagnostic printed"
assert_grep "$T/b2.log" "ORIGINAL-INIT-REACHED" "B2: original /init reached"
assert_not_grep "$T/b2.log" "FAKE-DEBIAN-INIT-REACHED" "B2: Debian not booted"

casehdr "B3 Debian image absent -> verified rollback + hand-over"
case_begin b3
make_tree "$T/b3" init_stub
run_wrapper "$T/b3" "$(D) debian.image=/var/lib/debian/nope.img" "$T/b3.log" 20
case_end b3
assert_grep "$T/b3.log" "Debian image not found" "B3: diagnosed"
assert_grep "$T/b3.log" "rollback VERIFIED" "B3: rollback verified against /proc/mounts + losetup -a"
assert_grep "$T/b3.log" "ORIGINAL-INIT-REACHED" "B3: original /init reached after verified cleanup"

casehdr "B4 Debian image not ext4 -> verified rollback + hand-over"
case_begin b4
build_inner ok >/dev/null 2>&1
mount_outer; dd if=/dev/zero of="$T/pmos/var/lib/debian/debian-root.img" bs=1M count=2 2>/dev/null
sync; umount "$T/pmos"
make_tree "$T/b4" init_stub
run_wrapper "$T/b4" "$(D)" "$T/b4.log" 20
case_end b4
assert_grep "$T/b4.log" "cannot mount /dev/loop" "B4: mount failure diagnosed"
assert_grep "$T/b4.log" "rollback VERIFIED" "B4: rollback verified"
assert_grep "$T/b4.log" "ORIGINAL-INIT-REACHED" "B4: original /init reached"

casehdr "B5 outer container has no pmOS GPT -> hand-over"
case_begin b5
truncate -s 48M "$T/notgpt.img"
NGC=$(alloc_loop "$T/notgpt.img") || NGC=""
make_tree "$T/b5" init_stub
run_wrapper "$T/b5" "debian.boot=1 debian.outer=$NGC" "$T/b5.log" 20
[ -n "$NGC" ] && { losetup -d "$NGC" 2>/dev/null; }
case_end b5
assert_grep "$T/b5.log" "does not carry the expected pmOS GPT" "B5: diagnosed"
assert_grep "$T/b5.log" "ORIGINAL-INIT-REACHED" "B5: original /init reached"

casehdr "B6 outer mount failure (injected) -> hand-over"
case_begin b6
make_tree "$T/b6" init_stub "mount_fail_pat=/outer"
run_wrapper "$T/b6" "$(D)" "$T/b6.log" 20
case_end b6
assert_grep "$T/b6.log" "INJECTED-MOUNT-FAILURE" "B6: injection hit"
assert_grep "$T/b6.log" "ORIGINAL-INIT-REACHED" "B6: original /init reached"

casehdr "B7 inner losetup failure (injected) -> hand-over"
case_begin b7
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/b7" init_stub "losetup_fail_pat=debian-root.img"
run_wrapper "$T/b7" "$(D)" "$T/b7.log" 20
case_end b7
assert_grep "$T/b7.log" "INJECTED-LOSETUP-FAILURE" "B7: injection hit"
assert_grep "$T/b7.log" "ORIGINAL-INIT-REACHED" "B7: original /init reached"

casehdr "B8 invalid Debian root: /sbin/init missing -> hand-over"
case_begin b8
build_inner no_init >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/b8" init_stub
run_wrapper "$T/b8" "$(D)" "$T/b8.log" 20
case_end b8
assert_grep "$T/b8.log" "sbin/init is missing or not executable" "B8: diagnosed"
assert_grep "$T/b8.log" "ORIGINAL-INIT-REACHED" "B8: original /init reached"

casehdr "B9 invalid Debian root: /sbin/init not executable -> hand-over"
case_begin b9
build_inner init_noexec >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/b9" init_stub
run_wrapper "$T/b9" "$(D)" "$T/b9.log" 20
case_end b9
assert_grep "$T/b9.log" "sbin/init is missing or not executable" "B9: diagnosed"
assert_grep "$T/b9.log" "ORIGINAL-INIT-REACHED" "B9: original /init reached"

casehdr "B10 os-release not Debian -> hand-over"
case_begin b10
build_inner osrelease_wrong >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/b10" init_stub
run_wrapper "$T/b10" "$(D)" "$T/b10.log" 20
case_end b10
assert_grep "$T/b10.log" "does not declare ID=debian" "B10: diagnosed"
assert_grep "$T/b10.log" "ORIGINAL-INIT-REACHED" "B10: original /init reached"

casehdr "B11 module tree for the running kernel missing -> hand-over"
case_begin b11
build_inner no_modules >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/b11" init_stub
run_wrapper "$T/b11" "$(D)" "$T/b11.log" 20
case_end b11
assert_grep "$T/b11.log" "module tree must match the running kernel" "B11: diagnosed"
assert_grep "$T/b11.log" "ORIGINAL-INIT-REACHED" "B11: original /init reached"

casehdr "B12 outer mount --move fails -> abort before switch_root"
case_begin b12
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/b12" init_stub "mount_fail_pat=--move"
run_wrapper "$T/b12" "$(D)" "$T/b12.log" 20
case_end b12
assert_grep "$T/b12.log" "cannot move the outer pmOS mount into the new root" "B12: diagnosed as fatal"
assert_grep "$T/b12.log" "ORIGINAL-INIT-REACHED" "B12: original /init reached"
assert_not_grep "$T/b12.log" "switch_root /newroot" "B12: switch_root never attempted"

casehdr "B13 switch_root fails (injected) -> verified rollback + hand-over"
case_begin b13
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/b13" init_stub switch_root_fail
run_wrapper "$T/b13" "$(D)" "$T/b13.log" 20
case_end b13
assert_grep "$T/b13.log" "INJECTED-SWITCH_ROOT-FAILURE" "B13: injection hit"
assert_grep "$T/b13.log" "rollback VERIFIED" "B13: rollback verified (outer moved back)"
assert_grep "$T/b13.log" "ORIGINAL-INIT-REACHED" "B13: original /init reached"

casehdr "B14 fallback target non-executable -> FATAL, exactly one attempt"
case_begin b14
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/b14" init_noexec switch_root_fail
run_wrapper "$T/b14" "$(D)" "$T/b14.log" 10
case_end b14
assert_grep "$T/b14.log" "FATAL: cannot execute the original /init" "B14: FATAL logged"
[ "$(grep -c 'rolling back before the fallback' "$T/b14.log")" = "1" ] \
	&& pass "B14: exactly one rollback attempt (no retry loop)" || fail "B14: repeated attempts"

casehdr "RB-1 post-move verification catches a lying mount success"
case_begin rb1
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/rb1" init_stub "mount_noop_pat=--move"
run_wrapper "$T/rb1" "$(D)" "$T/rb1.log" 20
case_end rb1
assert_grep "$T/rb1.log" "INJECTED-MOUNT-NOOP" "RB-1: injection hit"
assert_grep "$T/rb1.log" "is not a mount point after mount --move" "RB-1: post-move check caught the lie"
assert_grep "$T/rb1.log" "outer mount moved back to /outer (verified)" "RB-1: reverse move verified"
assert_grep "$T/rb1.log" "rollback VERIFIED" "RB-1: rollback verified"
assert_grep "$T/rb1.log" "rollback verified; handing over to the original /init" "RB-1: hand-over only after verification"
assert_grep "$T/rb1.log" "ORIGINAL-INIT-REACHED" "RB-1: original /init executed"
[ "$(residual_of rb1)" = "0" ] && pass "RB-1: ACTUAL residual state: 0 test-subject loop devices remain" \
	|| fail "RB-1: ACTUAL residual state: $(residual_of rb1) loop device(s) remain"

# ---------------------------------------------------------------------------
# RB-2..RB-6: the rollback itself fails. Each case must (i) demonstrate the
# failure inside the wrapper, (ii) leave REAL residual loop devices attached
# (observed by the harness, kernel-global), (iii) refuse to exec /init, and
# (iv) enter exactly ONE bounded recovery shell with no retry loop.
# RB-2..RB-6 also assert the wrapper's own /proc/mounts-verified residual names
# (the mounts live in the case's private mount namespace, so the authoritative
# observation of them is the wrapper's verified check, logged verbatim).
# ---------------------------------------------------------------------------
rb_residual_checks() {  # $1 case slug, $2 expected residual name, $3 label
	local slug="$1" name="$2" label="$3" n
	assert_grep "$T/$slug.log" "ROLLBACK INCOMPLETE" "$label: rollback reported INCOMPLETE"
	assert_grep "$T/$slug.log" "residual:$name" "$label: $name residual in the wrapper's state check"
	assert_grep "$T/$slug.log" "FATAL: ROLLBACK NOT VERIFIED - refusing to execute the original /init" \
		"$label: refused to exec /init on unverified cleanup"
	assert_not_grep "$T/$slug.log" "rollback verified; handing over to the original /init" \
		"$label: no hand-over was attempted"
	assert_not_grep "$T/$slug.log" "ORIGINAL-INIT-REACHED" "$label: original /init NOT executed"
	n=$(residual_of "$slug")
	[ "${n:-0}" -gt 0 ] \
		&& pass "$label: ACTUAL residual state: $n test-subject loop device(s) still attached (observed by the harness)" \
		|| fail "$label: ACTUAL residual state: expected residual loops, found 0"
	[ "$(grep -c 'recovery shell (mode=' "$T/$slug.log")" = "1" ] \
		&& pass "$label: exactly ONE bounded recovery shell (no retry loop)" \
		|| fail "$label: recovery shell count is not 1"
	assert_grep "$T/$slug.log" "recovery shell exited; stopping here (no automatic retry)" \
		"$label: shell exit stops the boot (no loop)"
}

casehdr "RB-2 reverse mount --move fails -> residual, NO /init"
case_begin rb2
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/rb2" init_stub switch_root_fail "mount_fail_pat=/newroot/mnt/debian-host /outer"
run_wrapper "$T/rb2" "$(D)" "$T/rb2.log" 20
case_end rb2
assert_grep "$T/rb2.log" "INJECTED-MOUNT-FAILURE" "RB-2: injection hit"
assert_grep "$T/rb2.log" "could not reverse the outer mount move" "RB-2: reverse-move failure detected"
rb_residual_checks rb2 "outer-move-not-reversed" "RB-2"

casehdr "RB-3 Debian-root umount fails (EBUSY stand-in) -> residual, NO /init"
case_begin rb3
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/rb3" init_stub switch_root_fail "umount_fail_pat=/newroot"
run_wrapper "$T/rb3" "$(D)" "$T/rb3.log" 20
case_end rb3
assert_grep "$T/rb3.log" "INJECTED-UMOUNT-FAILURE" "RB-3: injection hit"
assert_grep "$T/rb3.log" "is still mounted" "RB-3: EBUSY residual detected inside the wrapper"
rb_residual_checks rb3 "newroot-still-mounted" "RB-3"

casehdr "RB-4 inner loop detach fails -> residual, NO /init"
case_begin rb4
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/rb4" init_stub switch_root_fail "losetup_detach_fail_pat=debian-root.img"
run_wrapper "$T/rb4" "$(D)" "$T/rb4.log" 20
case_end rb4
assert_grep "$T/rb4.log" "INJECTED-DETACH-FAILURE" "RB-4: injection hit"
assert_grep "$T/rb4.log" "is still attached" "RB-4: inner-loop residual detected inside the wrapper"
rb_residual_checks rb4 "inner-loop-attached" "RB-4"

casehdr "RB-5 outer mount umount fails -> residual, NO /init"
case_begin rb5
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/rb5" init_stub switch_root_fail "umount_fail_pat=/outer"
run_wrapper "$T/rb5" "$(D)" "$T/rb5.log" 20
case_end rb5
assert_grep "$T/rb5.log" "INJECTED-UMOUNT-FAILURE" "RB-5: injection hit"
rb_residual_checks rb5 "outer-still-mounted" "RB-5"

casehdr "RB-6 outer loop detach fails -> residual, NO /init"
case_begin rb6
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/rb6" init_stub switch_root_fail "losetup_detach_fail_pat=/dev/loop"
run_wrapper "$T/rb6" "$(D)" "$T/rb6.log" 20
case_end rb6
assert_grep "$T/rb6.log" "INJECTED-DETACH-FAILURE" "RB-6: injection hit"
rb_residual_checks rb6 "outer-loop-attached" "RB-6"

casehdr "RB-7 complete cleanup succeeds -> verified + /init executed"
case_begin rb7
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/rb7" init_stub switch_root_fail
run_wrapper "$T/rb7" "$(D)" "$T/rb7.log" 20
case_end rb7
assert_grep "$T/rb7.log" "rollback VERIFIED: no mount and no loop device from this run remains" \
	"RB-7: rollback VERIFIED against /proc/mounts + losetup -a"
assert_grep "$T/rb7.log" "rollback verified; handing over to the original /init" "RB-7: hand-over after verification"
assert_grep "$T/rb7.log" "ORIGINAL-INIT-REACHED" "RB-7: /init executed after verified cleanup"
[ "$(residual_of rb7)" = "0" ] && pass "RB-7: ACTUAL residual state: 0 test-subject loop devices remain" \
	|| fail "RB-7: ACTUAL residual state: $(residual_of rb7) loop device(s) remain"

casehdr "RB-8 ordering and bounded recovery: verified rollback precedes /init; unverified blocks it"
RLINE=$(grep -n "rollback VERIFIED" "$T/rb7.log" 2>/dev/null | head -1 | cut -d: -f1)
ILINE=$(grep -n "ORIGINAL-INIT-REACHED" "$T/rb7.log" 2>/dev/null | head -1 | cut -d: -f1)
if [ -n "$RLINE" ] && [ -n "$ILINE" ] && [ "$RLINE" -lt "$ILINE" ]; then
	pass "RB-8: 'rollback VERIFIED' line $RLINE precedes '/init' line $ILINE in the success case"
else
	fail "RB-8: ordering not proven in the success case (rollback=$RLINE init=$ILINE)"
fi
[ "$(grep -c 'recovery shell (mode=' "$T/rb3.log")" = "1" ] \
	&& pass "RB-8: the unverified-cleanup case runs exactly one recovery shell (bounded)" \
	|| fail "RB-8: unverified-cleanup case did not run exactly one recovery shell"
[ "$(grep -c 'recovery shell exited; stopping here (no automatic retry)' "$T/rb3.log")" = "1" ] \
	&& pass "RB-8: recovery exit stops the boot with no automatic retry" \
	|| fail "RB-8: recovery exit behaviour is not the documented one"
assert_not_grep "$T/rb3.log" "rollback verified; handing over" "RB-8: no hand-over while cleanup is unverified"
[ "$(residual_of rb3)" -gt 0 ] \
	&& pass "RB-8: ACTUAL residual loop device(s) remain after the refused hand-over" \
	|| fail "RB-8: expected residual loop devices after the refused hand-over"

# =============================================================================
note "4. HAPPY PATH and READ-ONLY / DIAGNOSTIC MODES"
# =============================================================================
casehdr "H1 marker + valid image -> switch_root into Debian, nested rw write"
case_begin h1
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/h1"
run_wrapper "$T/h1" "$(D)" "$T/h1.log" 30
case_end h1
assert_grep "$T/h1.log" "outer pmOS root moved to /mnt/debian-host and verified reachable" "H1: outer moved+verified"
assert_grep "$T/h1.log" "FAKE-DEBIAN-INIT-REACHED" "H1: Debian /sbin/init executed"
assert_grep "$T/h1.log" "ROOT-MOUNTED=yes" "H1: Debian root mounted"
assert_grep "$T/h1.log" "OUTER-MOUNTED=yes" "H1: outer fs reachable at /mnt/debian-host"
assert_grep "$T/h1.log" "OUTER-BACKING-FILE-REACHABLE=yes" "H1: backing image reachable"
assert_grep "$T/h1.log" "DEV-CONSOLE-PRESENT=yes" "H1: /dev moved by switch_root"
assert_grep "$T/h1.log" "INNER-WRITE-OK=yes" "H1: nested rw write succeeded"
assert_grep "$T/h1.log" "FAKE-DEBIAN-INIT-DONE" "H1: init completed"
mount_outer >/dev/null 2>&1
mkdir -p "$T/verify"
VLOOP=$(alloc_loop "$T/pmos/var/lib/debian/debian-root.img") || VLOOP=""
if [ -n "$VLOOP" ] && mount -t ext4 "$VLOOP" "$T/verify" 2>/dev/null; then
	own_mount_add "$T/verify"
	[ -f "$T/verify/PROOF-INNER-WRITE-OK" ] && pass "H1: proof file persisted inside the nested image" \
		|| fail "H1: proof file missing"
	umount "$T/verify"
else
	infra "H1: could not re-mount the nested image to read the proof"
fi
[ -n "$VLOOP" ] && losetup -d "$VLOOP" 2>/dev/null
umount "$T/pmos" 2>/dev/null

casehdr "H2 debian.ro is genuinely READ-ONLY"
case_begin h2
build_inner ok >/dev/null 2>&1; install_inner_to_outer
mount_outer >/dev/null 2>&1
SHA0=$(sha256sum "$T/pmos/var/lib/debian/debian-root.img" | cut -d' ' -f1)
MT0=$(stat -c %Y "$T/pmos/var/lib/debian/debian-root.img")
umount "$T/pmos"
make_tree "$T/h2"
run_wrapper "$T/h2" "$(D) debian.ro" "$T/h2.log" 15
case_end h2
assert_grep "$T/h2.log" "outer pmOS root .* (ro)" "H2: outer mounted ro"
assert_grep "$T/h2.log" "Debian root .* (ro)" "H2: inner mounted ro"
assert_grep "$T/h2.log" "debian.ro verified: outer ro mount, inner ro mount, both loops read-only" "H2: ro asserted"
assert_not_grep "$T/h2.log" " (rw)" "H2: no rw mount in RO mode"
assert_not_grep "$T/h2.log" "FAKE-DEBIAN-INIT-REACHED" "H2: no switch_root in RO mode"
mount_outer >/dev/null 2>&1
SHA1=$(sha256sum "$T/pmos/var/lib/debian/debian-root.img" | cut -d' ' -f1)
MT1=$(stat -c %Y "$T/pmos/var/lib/debian/debian-root.img")
umount "$T/pmos"
[ "$SHA0" = "$SHA1" ] && pass "H2: image sha256 unchanged by the RO run" || fail "H2: image changed"
[ "$MT0" = "$MT1" ] && pass "H2: image mtime unchanged by the RO run" || fail "H2: image mtime changed"

casehdr "H3 debian.diag is the RW diagnostic mode (no switch_root)"
case_begin h3
build_inner ok >/dev/null 2>&1; install_inner_to_outer
make_tree "$T/h3"
run_wrapper "$T/h3" "$(D) debian.diag" "$T/h3.log" 15
case_end h3
assert_grep "$T/h3.log" "debian.diag: read-WRITE mounts validated" "H3: RW diagnostic mode named correctly"
assert_grep "$T/h3.log" " (rw)" "H3: mounts are rw in diag mode"
assert_not_grep "$T/h3.log" "FAKE-DEBIAN-INIT-REACHED" "H3: no switch_root in diag mode"

casehdr "H4 design proof: read-only outer forces a read-only inner"
case_begin h4
build_inner ok >/dev/null 2>&1; install_inner_to_outer
mkdir -p "$T/ro-outer" "$T/ro-inner"
mount_outer >/dev/null 2>&1
umount "$T/pmos"
if mount -t ext4 -o ro "${OUTER}p2" "$T/ro-outer" 2>/dev/null; then
	own_mount_add "$T/ro-outer"
	IRO=$(alloc_loop "$T/ro-outer/var/lib/debian/debian-root.img" -r) || IRO=""
	ROFLAG=$(cat "/sys/block/$(basename "$IRO")/ro" 2>/dev/null)
	[ "${ROFLAG:-0}" = "1" ] && pass "H4: inner loop forced read-only (ro=1)" || fail "H4: inner loop not ro (ro=$ROFLAG)"
	if [ -n "$IRO" ] && mount -t ext4 -o rw "$IRO" "$T/ro-inner" 2>/dev/null; then
		own_mount_add "$T/ro-inner"
		echo x > "$T/ro-inner/proof-write" 2>/dev/null \
			&& fail "H4: write through a ro outer unexpectedly succeeded" \
			|| pass "H4: write through a ro outer failed => production path must mount outer rw"
		umount "$T/ro-inner"
	else
		pass "H4: the read-only inner loop could not be mounted rw at all (stronger result)"
	fi
	[ -n "$IRO" ] && losetup -d "$IRO" 2>/dev/null
	umount "$T/ro-outer"
else
	infra "H4: cannot mount the outer read-only in this container"
fi
case_end h4

# =============================================================================
note "5. FINAL RESOURCE STATE"
# =============================================================================
own_cleanup
assert_no_owned_leaks && pass "SAFE-3: zero owned loop/mount leaks after cleanup" \
	|| fail "SAFE-3: an owned loop/mount leaked"
# artifact integrity again AFTER the run: the tests must not have modified them
assert_artifact "$W/build/debian-rootfs/boot-debian-test.img" \
	"9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a" "POST-RUN frozen boot image"
assert_artifact "$RAMDISK_ZST" \
	"dcaa9f492544fdc071cdc2d592df985446160b4f73b98075e9ab395fbbe644d3" "POST-RUN frozen initramfs"
assert_artifact "$STORAGE/initramfs-debian.cpio" \
	"c84556b949780afac296701f258237049575a7b501c902de680c829699926c66" "POST-RUN frozen cpio"
foreign_state_unchanged "FINAL" "$OWN_PRE_LOOPS" "$OWN_DIR/final-loops.txt" loops \
	&& pass "FINAL: foreign loop devices unchanged over the whole run" \
	|| fail "FINAL: a foreign loop device changed during the run"
foreign_state_unchanged "FINAL" "$OWN_PRE_MOUNTS" "$OWN_DIR/final-mounts.txt" mounts \
	&& pass "FINAL: foreign mounts unchanged over the whole run" \
	|| fail "FINAL: a foreign mount changed during the run"
{
	echo
	echo "--- FINAL loops (all) ---"
	snap_loops | sed 's/^/  /'
	echo "--- FINAL mounts (all) ---"
	snap_mounts | sed 's/^/  /'
	echo "--- owned loops of this run ---"
	sed 's/^/  /' "$OWN_LOOPS"
	echo "--- owned mounts of this run ---"
	sed 's/^/  /' "$OWN_MOUNTS"
} | tee -a "$RESULTS"

mkdir -p "$STORAGE/harness-logs" 2>/dev/null
cp "$T"/*.log "$STORAGE/harness-logs/" 2>/dev/null || true
cp "$RESULTS" "$STORAGE/harness-results.txt" 2>/dev/null || true
cp -r "$OWN_DIR" "$STORAGE/ownership-state" 2>/dev/null || true

printf '\n' | tee -a "$RESULTS"
printf 'assertions passed: %s   failed: %s   broken/infra: %s\n' "$PASSED" "$FAIL" "$BROKEN" | tee -a "$RESULTS"
if [ "$FAIL" -eq 0 ] && [ "$BROKEN" -eq 0 ]; then
	echo "ALL OFFLINE HARNESS CHECKS PASS" | tee -a "$RESULTS"
	exit 0
elif [ "$FAIL" -eq 0 ]; then
	echo "NO ASSERTION FAILURES; $BROKEN CASE(S) BROKEN/INFRA (see rows above)" | tee -a "$RESULTS"
	exit 0
else
	echo "$FAIL OFFLINE HARNESS CHECK(S) FAILED" | tee -a "$RESULTS"
	exit 1
fi
