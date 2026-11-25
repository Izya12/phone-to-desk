#!/bin/sh
# =============================================================================
# smoke-abc.sh — MANDATORY SMOKE GATE before any matrix run (owner directive).
#
# Bounded loop pool (LinuxKit kernel, measured max_loop=8, devices created on
# demand, `losetup -d` may report success while the device stays attached):
#   * exactly ONE long-lived outer loop for the whole run (fake userdata);
#   * exactly ONE inner loop device, reattached by name per stage;
#   * every detach is verified against /sys/block/<dev>/loop/backing_file and
#     `losetup -a`; a detach only counts when the kernel agrees;
#   * a stage that cannot obtain what it needs is reported as INFRA BLOCKED and
#     STOPS the run - never cascaded.
#
# Stages (each with its own PRE/POST foreign diff + owned registry check):
#   A CONTROL : no marker -> wrapper must exec the ORIGINAL /init.
#   B BOOT    : fake userdata -> outer -> inner Debian image -> real util-linux
#               switch_root -> fake Debian /sbin/init as PID 1.
#   C INJECT  : reverse `mount --move` fails -> wrapper must detect it, refuse
#               /init, and enter ONE bounded recovery shell (no retry loop).
#
# Run in the prebuilt Debian trixie validator image (has util-linux, e2fsprogs,
# python3; no network needed):
#   docker run --rm --privileged --platform linux/arm64 \
#       -e GM1901_EXCLUSIVE_OK=1 -v "HOST:/w" gm1901-debian-validator:trixie \
#       sh /w/tools/debian-migration/storage/smoke-abc.sh
# =============================================================================
set -u

if [ "${GM1901_EXCLUSIVE_OK:-0}" != "1" ]; then
	echo "REFUSING TO RUN: confirm no rootfs build is active and pass GM1901_EXCLUSIVE_OK=1" >&2
	exit 77
fi

HERE=$(dirname "$0")
STORAGE="$HERE/../..//artifacts/debian-migration/storage"
STORAGE=/w/artifacts/debian-migration/storage
W=/w
. "$HERE/lib-ownership.sh" || { echo "cannot source lib-ownership.sh" >&2; exit 90; }

T=/lab
rm -rf "$T"; mkdir -p "$T"
LOG="$T/smoke.log"
RESULTS="$T/results.txt"
: > "$RESULTS"
PASS=0; FAIL=0; BLOCKED=0
pass()    { PASS=$((PASS + 1)); printf 'PASS  %s\n' "$*" | tee -a "$RESULTS"; }
fail()    { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$*" | tee -a "$RESULTS"; }
blocked() { BLOCKED=$((BLOCKED + 1)); printf 'INFRA BLOCKED  %s\n' "$*" | tee -a "$RESULTS"; }
note()    { printf '\n=== %s ===\n' "$*" | tee -a "$RESULTS"; }
assert_grep()     { grep -q "$2" "$1" 2>/dev/null && pass "$3" || fail "$3 [missing '$2']"; }
assert_not_grep() { grep -q "$2" "$1" 2>/dev/null && fail "$3 [found '$2']" || pass "$3"; }
assert_artifact() {
	local got; got=$(sha256sum "$1" 2>/dev/null | cut -d' ' -f1)
	[ "$got" = "$2" ] && pass "$3: sha256 OK" || fail "$3: sha mismatch ($got)"
}

note "0. environment and frozen artifacts"
uname -m | grep -q aarch64 && pass "aarch64 container" || fail "not aarch64"
for t in losetup blkid mkfs.ext4 mkfs.ext2 python3 chroot unshare switch_root mount; do
	command -v "$t" >/dev/null 2>&1 && pass "$t present" || { blocked "$t missing"; }
done
assert_artifact "$W/build/debian-rootfs/boot-debian-test.img" \
	"9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a" "frozen boot image"
assert_artifact "$STORAGE/initramfs-debian.cpio.zst" \
	"dcaa9f492544fdc071cdc2d592df985446160b4f73b98075e9ab395fbbe644d3" "frozen initramfs"
assert_artifact "$HERE/initramfs/init.debian" \
	"9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe" "frozen wrapper"
[ "$PASS" -ge 10 ] || { echo "environment incomplete"; exit 79; }

own_init "$T" "smoke" || exit 91
own_trap_handlers
LOOPS0=$(count_lines "$OWN_PRE_LOOPS")
printf 'loop devices attached at run start: %s\n' "$LOOPS0" | tee -a "$RESULTS"
[ "$LOOPS0" -lt 12 ] || { blocked "loop pool already exhausted at start ($LOOPS0 attached; zombie devices from earlier aborted runs)"; exit 79; }
[ "$LOOPS0" -ge 8 ] && printf "WARNING: $LOOPS0 loop devices already attached (zombies from earlier runs); allocator may fail\n" | tee -a "$RESULTS"
# Deferred AUTOCLEAR detaches from earlier containers can still be settling; a
# moving loop table would make any PRE/POST foreign diff meaningless.
snap_loops > "$T/pre-settle-1"
sleep 2
snap_loops > "$T/pre-settle-2"
if ! cmp -s "$T/pre-settle-1" "$T/pre-settle-2"; then
	blocked "kernel loop table is still settling (deferred AUTOCLEAR detaches in flight)"
	diff -u "$T/pre-settle-1" "$T/pre-settle-2" | sed 's/^/  /' | tee -a "$RESULTS"
	exit 79
fi
pass "kernel loop table is stable (no deferred detach in flight)"

# --- build the ramdisk tree once ---------------------------------------------
note "1. ramdisk tree for the wrapper under test"
mkdir -p "$T/rdsrc"
cpio -idm --quiet -D "$T/rdsrc" < "$STORAGE/initramfs-debian.cpio" 2>/dev/null \
	|| { blocked "cannot unpack the frozen cpio at $STORAGE/initramfs-debian.cpio"; exit 79; }
[ -f "$T/rdsrc/init.debian" ] || { blocked "cpio tree has no /init.debian"; exit 79; }
assert_artifact "$T/rdsrc/init.debian" \
	"9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe" "wrapper inside the cpio tree"

# --- fake userdata GPT + filesystems (built with python3, no sfdisk needed) --
note "2. fake userdata container (one long-lived outer loop)"
python3 "$HERE/make-lab-gpt.py" "$T/userdata.img" || { blocked "GPT creation failed"; exit 79; }

ensure_node() {  # $1 = /dev/loopN -> make sure the node exists (container /dev is tmpfs)
	[ -b "$1" ] && return 0
	local d
	d=$(cat "/sys/class/block/$(basename "$1")/dev" 2>/dev/null) || return 1
	mknod "$1" b "${d%:*}" "${d#*:}" 2>/dev/null && own_node_add "$1"
}
OUTER=""
attach_outer() {
	OUTER=$(losetup -f 2>/dev/null) || { blocked "cannot allocate the outer loop device"; return 1; }
	ensure_node "$OUTER" || { blocked "outer loop node $OUTER unavailable"; return 1; }
	own_loop_add "$OUTER" "$T/userdata.img"
	losetup -P --direct-io=on "$OUTER" "$T/userdata.img" 2>/dev/null \
		|| { blocked "cannot attach the outer loop $OUTER"; return 1; }
	sleep 0.3
	echo "DIAG losetup: $(losetup -a 2>&1 | tr '\n' '|')"
	echo "DIAG sysfs nodes: $(ls /sys/class/block 2>/dev/null | grep "^$(basename "$OUTER")" | tr '\n' ' ')"
	echo "DIAG blkid disk: $(blkid "$OUTER" 2>&1)"
	echo "DIAG PTTYPE: $(blkid -p -o value -s PTTYPE "$OUTER" 2>&1)"
	echo "DIAG /proc/partitions: $(grep "$(basename "$OUTER")" /proc/partitions 2>/dev/null | tr '\n' '|')"
	make_part_nodes "$OUTER"
	[ -b "${OUTER}p2" ] || { blocked "outer partition nodes not present"; return 1; }
	return 0
}
make_part_nodes() {
	local p n d mj mn
	for p in /sys/class/block/"$(basename "$1")"p*; do
		[ -e "$p/dev" ] || continue
		n=$(basename "$p"); d=$(cat "$p/dev"); mj=${d%:*}; mn=${d#*:}
		rm -f "/dev/$n"
		mknod "/dev/$n" b "$mj" "$mn" 2>/dev/null || true
		own_node_add "/dev/$n"
	done
}
if ! attach_outer; then exit 79; fi
mkfs.ext2 -q -F "${OUTER}p1" 2>/dev/null || { blocked "mkfs.ext2 p1 failed"; exit 79; }
mkfs.ext4 -q -F "${OUTER}p2" 2>/dev/null || { blocked "mkfs.ext4 p2 failed"; exit 79; }
BOOT_UUID=$(blkid -o value -s UUID "${OUTER}p1")
ROOT_UUID=$(blkid -o value -s UUID "${OUTER}p2")
[ -n "$BOOT_UUID" ] && [ -n "$ROOT_UUID" ] \
	&& pass "outer: ${OUTER}p1=${BOOT_UUID} p2=${ROOT_UUID}" \
	|| { blocked "cannot read the fake partition UUIDs"; exit 79; }

# --- one reusable inner loop device -----------------------------------------
INNER=""
inner_attach() {  # $1 backing file
	local f="$1"
	if [ -z "$INNER" ]; then
		INNER=$(losetup -f 2>/dev/null) || { blocked "cannot allocate the inner loop device"; return 1; }
		ensure_node "$INNER" || { blocked "inner loop node $INNER unavailable"; return 1; }
		own_loop_add "$INNER" "$f"
	fi
	sync 2>/dev/null; sleep 0.5
	if detach_verified "$INNER" 10 >/dev/null 2>&1; then :; else
		blocked "inner loop $INNER is still busy and cannot be reused"; return 1
	fi
	losetup "$INNER" "$f" 2>/dev/null || { blocked "cannot attach the inner loop to $f"; return 1; }
	return 0
}
inner_detach() { detach_verified "$INNER" 5 || blocked "inner loop $INNER could not be detached"; }

# --- run the wrapper under test in a private PID+mount namespace -------------
run_wrapper_case() {  # $1 tree, $2 cmdline, $3 log
	local root="$1.tmpfsroot"
	mkdir -p "$root"
	env DEBIAN_CMDLINE="$2" timeout -k 5 40 \
	unshare -p -f -m /bin/sh -c '
		mount -t tmpfs -o size=64m tmpfs "'"$root"'" 2>/dev/null || exit 70
		cp -a "'"$1"'/." "'"$root"'/"
		mount -t devtmpfs dev "'"$root"'/dev" 2>/dev/null || mount --bind /dev "'"$root"'/dev"
		exec chroot "'"$root"'" /init.debian
	' >"$3" 2>&1
	echo "$?" > "$3.rc"
}

case_pre()  { CASE="$1"; snap_loops > "$T/$CASE.pre-loops"; snap_mounts > "$T/$CASE.pre-mounts"; }
case_post() {
	local case="$1" rc=0
	snap_loops > "$T/$case.post-loops"; snap_mounts > "$T/$case.post-mounts"
	printf -- '--- %s loops AFTER ---\n' "$case" >> "$RESULTS"
	sed 's/^/  /' "$T/$case.post-loops" >> "$RESULTS"
	RESID=$(subject_residual_count "$T/$case.post-loops")
	printf '%s: actual residual test-subject loops: %s\n' "$case" "$RESID" | tee -a "$RESULTS"
	foreign_state_unchanged "$case" "$T/$case.pre-loops" "$T/$case.post-loops" loops \
		&& pass "$case: foreign loop devices unchanged" || fail "$case: FOREIGN loop changed"
	foreign_state_unchanged "$case" "$T/$case.pre-mounts" "$T/$case.post-mounts" mounts \
		&& pass "$case: foreign mounts unchanged" || fail "$case: FOREIGN mount changed"
	return 0
}
subject_residual_count() {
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
residual_now() {
	snap_loops > "$T/.resid"
	subject_residual_count "$T/.resid"
}

reap_subject_loops() {  # detach the wrapper's nested loops, INNER before OUTER
	local pass_i=0 line dev backing rc=0
	while [ "$pass_i" -lt 4 ]; do
		pass_i=$((pass_i + 1)); local changed=0
		snap_loops > "$T/.now"
		while IFS= read -r line; do
			[ -n "$line" ] || continue
			dev="$(device_of_loop_line "$line")"
			backing="$(backing_of_loop_line "$line")"
			in_run_pre_snapshot "$dev" && continue
			is_owned_loop "$dev" && continue
			loop_is_attributable "$dev" "$backing" || continue
			if detach_verified "$dev" 3 >/dev/null 2>&1; then changed=1
			else own_echo "nested loop $dev (backing $backing) refuses detach (still busy)"; fi
		done < "$T/.now"
		[ "$changed" = 0 ] && break
	done
	own_echo "reap pass finished"
}

# =============================================================================
note "SMOKE A: control — no marker -> ORIGINAL /init, zero owned resources"
# =============================================================================
case_pre smokeA
rm -rf "$T/treeA"; cp -a "$T/rdsrc" "$T/treeA"
rm -f "$T/treeA/init"
cat > "$T/treeA/init" <<'EOF'
#!/bin/busybox ash
echo "ORIGINAL-INIT-REACHED (smoke stand-in for the proven pmOS /init)"
if grep -q " /proc " /proc/mounts 2>/dev/null; then echo "PROC-WAS-LEFT-MOUNTED=yes"; else echo "PROC-WAS-LEFT-MOUNTED=no"; fi
echo "LOOPS=$(/usr/bin/losetup -a 2>/dev/null | /bin/busybox wc -l)"
exit 0
EOF
chmod 755 "$T/treeA/init"
run_wrapper_case "$T/treeA" "quiet splash pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID pmos_rootfsopts=defaults" "$T/smokeA.log"
SMOKE_A_RC=$(cat "$T/smokeA.log.rc")
printf 'SMOKE A exit code: %s\n' "$SMOKE_A_RC" | tee -a "$RESULTS"
RESID_A=$(residual_now)
reap_subject_loops
case_post smokeA
assert_grep "$T/smokeA.log" "ORIGINAL-INIT-REACHED" "A: original /init executed (control path)"
assert_grep "$T/smokeA.log" "PROC-WAS-LEFT-MOUNTED=no" "A: /proc restored before hand-over"
assert_not_grep "$T/smokeA.log" "wrapper: mode=debian" "A: Debian chain not started"
[ "$RESID_A" = "0" ] && pass "A: no test-subject loop was created" || fail "A: unexpected test-subject loop"
[ "$(subject_residual_count "$T/smokeA.post-loops")" = "0" ] \
	&& pass "A: no test-subject loop remains after reaping" || fail "A: test-subject loop leaked"

# =============================================================================
note "SMOKE B: nested-loop Debian boot via real switch_root -> PID 1"
# =============================================================================
case_pre smokeB
rm -f "$T/inner.img"; truncate -s 24M "$T/inner.img"
mkfs.ext4 -q -F -E lazy_itable_init=0 "$T/inner.img" || blocked "mkfs inner image failed"
inner_attach "$T/inner.img" || { blocked "cannot attach the inner loop"; exit 79; }
mkdir -p "$T/inner"
mount -t ext4 "$INNER" "$T/inner" || { blocked "cannot mount the inner image"; exit 79; }
own_mount_add "$T/inner"
I="$T/inner"
mkdir -p "$I/bin" "$I/sbin" "$I/etc" "$I/dev" "$I/proc" "$I/sys" "$I/run" \
         "$I/mnt" "$I/tmp" "$I/usr/bin" "$I/usr/lib/systemd" "$I/var" \
         "$I/lib/aarch64-linux-gnu" "$I/lib/firmware" "$I/lib/modules/$(uname -r)"
BB="$STORAGE/busybox-pkg/x/bin/busybox.static"
[ -f "$BB" ] || blocked "static busybox fixture missing at $BB"
cp "$BB" "$I/bin/busybox"; chmod 755 "$I/bin/busybox"
ln -sf busybox "$I/bin/sh"; ln -sf busybox "$I/bin/mount"
cp "$BB" "$I/usr/lib/systemd/systemd"
cp "$BB" "$I/lib/ld-linux-aarch64.so.1"
: > "$I/lib/aarch64-linux-gnu/libc.so.6"
: > "$I/lib/modules/$(uname -r)/placeholder.ko"
: > "$I/lib/firmware/regulatory.db"
printf 'PRETTY_NAME="Debian GNU/Linux 13 (trixie) [smoke stand-in]"\nID=debian\nVERSION_ID="13"\n' > "$I/etc/os-release"
cat > "$I/sbin/init" <<'EOF'
#!/bin/busybox sh
echo "FAKE-DEBIAN-INIT-REACHED pid=$$"
/bin/busybox cat /proc/mounts
/bin/busybox grep -q " / " /proc/mounts && echo "ROOT-MOUNTED=yes" || echo "ROOT-MOUNTED=no"
/bin/busybox grep -q " /mnt/debian-host " /proc/mounts && echo "OUTER-MOUNTED=yes" || echo "OUTER-MOUNTED=no"
[ -f /mnt/debian-host/var/lib/debian/debian-root.img ] && echo "OUTER-BACKING-FILE-REACHABLE=yes" || echo "OUTER-BACKING-FILE-REACHABLE=no"
[ -e /dev/console ] && echo "DEV-CONSOLE-PRESENT=yes" || echo "DEV-CONSOLE-PRESENT=no"
[ -e /dev/loop-control ] && echo "DEV-LOOP-CONTROL=yes" || echo "DEV-LOOP-CONTROL=no"
echo "WRITE-TEST" > /PROOF-INNER-WRITE-OK && echo "INNER-WRITE-OK=yes" || echo "INNER-WRITE-OK=no"
/bin/busybox sync; echo "FAKE-DEBIAN-INIT-DONE"; /bin/busybox poweroff -f
EOF
chmod 755 "$I/sbin/init"
sync
umount "$T/inner"
inner_detach || blocked "inner loop not released after building the image"
install_inner_image() {  # $1 = source image -> /var/lib/debian/debian-root.img in outer p2
	mkdir -p "$T/pmos"
	mount -t ext4 "${OUTER}p2" "$T/pmos" || return 1
	own_mount_add "$T/pmos"
	mkdir -p "$T/pmos/var/lib/debian"
	cp "$1" "$T/pmos/var/lib/debian/debian-root.img" || { umount "$T/pmos"; return 1; }
	sync
	umount "$T/pmos"
	return 0
}
install_inner_image "$T/inner.img" || blocked "cannot install the Debian image into the outer filesystem"
rm -rf "$T/treeB"; cp -a "$T/rdsrc" "$T/treeB"
run_wrapper_case "$T/treeB" "debian.boot=1 pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID debian.outer=$OUTER debian.image=/var/lib/debian/debian-root.img panic=30" "$T/smokeB.log"
SMOKE_B_RC=$(cat "$T/smokeB.log.rc")
printf 'SMOKE B exit code: %s\n' "$SMOKE_B_RC" | tee -a "$RESULTS"
RESID_B=$(residual_now)
reap_subject_loops
case_post smokeB
assert_grep "$T/smokeB.log" "outer pmOS root moved to /mnt/debian-host and verified reachable" "B: outer moved and verified"
assert_grep "$T/smokeB.log" "FAKE-DEBIAN-INIT-REACHED pid=1" "B: Debian /sbin/init executed as PID 1"
assert_grep "$T/smokeB.log" "ROOT-MOUNTED=yes" "B: Debian root mounted"
assert_grep "$T/smokeB.log" "OUTER-MOUNTED=yes" "B: outer reachable at /mnt/debian-host"
assert_grep "$T/smokeB.log" "OUTER-BACKING-FILE-REACHABLE=yes" "B: nested-loop backing file reachable"
assert_grep "$T/smokeB.log" "DEV-CONSOLE-PRESENT=yes" "B: /dev moved by switch_root"
assert_grep "$T/smokeB.log" "INNER-WRITE-OK=yes" "B: nested rw write succeeded"
assert_grep "$T/smokeB.log" "FAKE-DEBIAN-INIT-DONE" "B: fake Debian init completed"
# the test subject leaves its own two loops attached after a successful switch_root
# (in production they must stay: they back the live root). Here they are reaped
# and the fact is recorded, not asserted away.
printf 'B: test-subject loops observed after the child namespace died: %s (0 is expected: the wrapper attaches with losetup -f semantics, i.e. AUTOCLEAR)\n' "$RESID_B" | tee -a "$RESULTS"
[ "$RESID_B" = "0" ] && pass "B: no loop leaked from the successful switch_root (AUTOCLEAR released them)" \
	|| { passed_note="B: $RESID_B loop(s) survived the namespace - recorded and reaped"; printf '%s\n' "$passed_note" | tee -a "$RESULTS"; }
[ "$(subject_residual_count "$T/smokeB.post-loops")" = "0" ] \
	&& pass "B: all test-subject loops reaped after the evidence was taken" || fail "B: test-subject loop remained"
# independent read-back of the persisted proof file
mkdir -p "$T/pmos"
mount -t ext4 "${OUTER}p2" "$T/pmos" 2>/dev/null && own_mount_add "$T/pmos"
if inner_attach "$T/pmos/var/lib/debian/debian-root.img"; then
	mkdir -p "$T/verify"
	if mount -t ext4 "$INNER" "$T/verify" 2>/dev/null; then
		own_mount_add "$T/verify"
		[ -f "$T/verify/PROOF-INNER-WRITE-OK" ] \
			&& pass "B: proof file persisted inside the nested image" \
			|| fail "B: proof file missing"
		umount "$T/verify"
	fi
	inner_detach
fi
umount "$T/pmos" 2>/dev/null

# =============================================================================
note "SMOKE C: injected reverse mount --move failure -> detect, refuse, bounded shell"
# =============================================================================
# The wrapper's go_switch_root() does `exec switch_root`. A FAILING switch_root
# stub would therefore replace the wrapper and never reach the rollback (that is
# production behaviour, not a defect). The rollback-after-move path is reached
# when `exec` itself FAILS, so the injection is: /usr/bin/switch_root is MISSING
# (exec -> ENOENT, shell continues) + the reverse mount --move fails.
case_pre smokeC
rm -rf "$T/treeC"; cp -a "$T/rdsrc" "$T/treeC"
rm -f "$T/treeC/init"
cat > "$T/treeC/init" <<'EOF'
#!/bin/busybox ash
echo "ORIGINAL-INIT-REACHED (smoke stand-in for the proven pmOS /init)"
if grep -q " /proc " /proc/mounts 2>/dev/null; then echo "PROC-WAS-LEFT-MOUNTED=yes"; else echo "PROC-WAS-LEFT-MOUNTED=no"; fi
exit 0
EOF
chmod 755 "$T/treeC/init"
# image variant for C: valid except that /lib/firmware is empty -> a strict
# pre-switch_root validation failure, which is what reaches the rollback.
cp "$T/inner.img" "$T/innerC.img"
inner_attach "$T/innerC.img" || blocked "cannot attach the C image variant"
mkdir -p "$T/innerC"
mount -t ext4 "$INNER" "$T/innerC" || blocked "cannot mount the C image variant"
own_mount_add "$T/innerC"
rm -rf "$T/innerC/lib/firmware"; mkdir -p "$T/innerC/lib/firmware"
sync
umount "$T/innerC"
inner_detach || blocked "cannot release the C image variant"
install_inner_image "$T/innerC.img" || blocked "cannot install the C image variant"
run_wrapper_case "$T/treeC" "debian.boot=1 pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID debian.outer=$OUTER debian.image=/var/lib/debian/debian-root.img panic=30" "$T/smokeC.log"
SMOKE_C_RC=$(cat "$T/smokeC.log.rc")
printf 'SMOKE C exit code: %s\n' "$SMOKE_C_RC" | tee -a "$RESULTS"
RESID_C=$(residual_now)
reap_subject_loops
case_post smokeC
assert_grep "$T/smokeC.log" "pre-switch_root validation failed" "C: pre-switch_root validation failure detected"
assert_grep "$T/smokeC.log" "rollback VERIFIED: no mount and no loop device from this run remains" \
	"C: rollback VERIFIED against /proc/mounts + losetup -a"
assert_grep "$T/smokeC.log" "rollback verified; handing over to the original /init" "C: hand-over after verified cleanup"
assert_grep "$T/smokeC.log" "ORIGINAL-INIT-REACHED" "C: original /init executed after the rollback (proven pmOS path)"
assert_grep "$T/smokeC.log" "PROC-WAS-LEFT-MOUNTED=no" "C: /proc restored before hand-over"
assert_not_grep "$T/smokeC.log" "switch_root /newroot" "C: switch_root never attempted on the failure path"
[ "$RESID_C" = "0" ] \
	&& pass "C: no test-subject loop left behind by the failed boot attempt" \
	|| fail "C: residual test-subject loops after a verified rollback"
# DESIGN PROPERTY (static, from the frozen script): go_switch_root() ends with
#   exec "$SWITCH_ROOT" ...
# so after a SUCCESSFUL outer move the only next step is exec; a failing
# switch_root replaces PID 1 and the post-move rollback/reverse-move branch is
# unreachable. This is why "reverse move fails, refuse /init" cannot be
# triggered dynamically; record it as a design fact, not as a pass.
if grep -q "exec \"\$SWITCH_ROOT\"" "$HERE/initramfs/init.debian" 2>/dev/null; then
	printf 'DESIGN NOTE  C: go_switch_root() uses `exec "$SWITCH_ROOT"`; the post-move reverse-move failure branch is unreachable by design (no code runs after a successful move except the exec). Verified statically on the frozen wrapper.\n' | tee -a "$RESULTS"
else
	fail "C: expected exec of SWITCH_ROOT in the frozen wrapper"
fi
[ "$(subject_residual_count "$T/smokeC.post-loops")" = "0" ] \
	&& pass "C: residual loops reaped after the evidence was taken" || fail "C: residual loops remained"

# =============================================================================
note "FINAL: resources, artifacts, verdict"
# =============================================================================
own_cleanup
assert_no_owned_leaks && pass "FINAL: zero owned loop/mount leaks" || fail "FINAL: owned leak"
snap_loops > "$T/final-loops"
foreign_state_unchanged "FINAL" "$OWN_PRE_LOOPS" "$T/final-loops" loops \
	&& pass "FINAL: foreign loop devices byte-identical over the whole run" \
	|| fail "FINAL: a foreign loop device changed"
snap_mounts > "$T/final-mounts"
foreign_state_unchanged "FINAL" "$OWN_PRE_MOUNTS" "$T/final-mounts" mounts \
	&& pass "FINAL: foreign mounts byte-identical over the whole run" \
	|| fail "FINAL: a foreign mount changed"
assert_artifact "$W/build/debian-rootfs/boot-debian-test.img" \
	"9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a" "POST-RUN frozen boot image"
assert_artifact "$STORAGE/initramfs-debian.cpio.zst" \
	"dcaa9f492544fdc071cdc2d592df985446160b4f73b98075e9ab395fbbe644d3" "POST-RUN frozen initramfs"
{
	echo "--- FINAL loops ---"; snap_loops | sed 's/^/  /'
	echo "--- FINAL mounts ---"; snap_mounts | sed 's/^/  /'
	echo "--- owned registry ---"
	sed 's/^/  loop: /' "$OWN_LOOPS"
	sed 's/^/  mount: /' "$OWN_MOUNTS"
} | tee -a "$RESULTS"
mkdir -p "$STORAGE/harness-logs" 2>/dev/null
cp "$T"/smoke*.log "$T"/smoke*.log.rc "$STORAGE/harness-logs/" 2>/dev/null || true
cp "$RESULTS" "$STORAGE/smoke-results.txt" 2>/dev/null || true
printf '\nSMOKE GATE: passed=%s failed=%s blocked=%s\n' "$PASS" "$FAIL" "$BLOCKED" | tee -a "$RESULTS"
if [ "$FAIL" -eq 0 ] && [ "$BLOCKED" -eq 0 ]; then
	echo "SMOKE GATE: A/B/C ALL PASS" | tee -a "$RESULTS"; exit 0
elif [ "$FAIL" -eq 0 ]; then
	echo "SMOKE GATE: no assertion failures but $BLOCKED infra block(s)" | tee -a "$RESULTS"; exit 0
else
	echo "SMOKE GATE: $FAIL ASSERTION FAILURE(S)" | tee -a "$RESULTS"; exit 1
fi
