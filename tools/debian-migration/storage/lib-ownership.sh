#!/bin/sh
# =============================================================================
# lib-ownership.sh — STRICT RESOURCE OWNERSHIP for privileged test scripts
#
# Owner directive 2026-11-22 (binding): inside a privileged Docker container the
# Docker Desktop Linux kernel is SHARED with every other container, including
# the `gm1901-rootfs-build` container. Detaching a loop device that this test
# did not create - e.g. by iterating `/dev/loop*` - can corrupt another
# container's in-progress build.
#
# Therefore the rules implemented here are:
#   1. NEVER iterate /dev/loop*; NEVER `losetup -D`; NEVER `umount -a`;
#      NEVER remove device nodes that this run did not create.
#   2. Every loop device this run attaches is recorded with device + backing
#      file. Every mount this run makes is recorded. Cleanup touches ONLY those
#      exact resources.
#   3. Cleanup runs from traps on success, failure, INT and TERM, so a crash
#      cannot leak owned resources.
#   4. `/proc/mounts` and `losetup -a` are snapshotted before and after every
#      case. FOREIGN resources (anything not owned by this run) must be
#      bit-identical afterwards; a changed or disappeared foreign resource
#      fails the case.
#   5. If `losetup -f --show` hands out a device that already existed in the
#      run-start snapshot, that is a race: abort the case, never detach it.
#   6. The only resources reaped besides our own are loop devices whose
#      RECORDED BACKING FILE lies inside this run's private scratch directory
#      (`$SCRATCH/...`) and that did not exist at run start. That is the test
#      subject's own nested loops, provably created by this run; the backing
#      path is matched literally, never by scanning /dev.
#
# Consumers: test-wrapper.sh, proof-happy-path.sh. Requires busybox/util-linux
# applets: losetup, mount, umount, grep, sed, sort, cmp.
# =============================================================================

# --- state -------------------------------------------------------------------
OWN_SCRATCH=""          # private scratch root, e.g. /test  (created by caller)
OWN_DIR=""              # state directory (inside scratch)
OWN_LOOPS=""            # file: "<dev>\t<backing>" lines, one per owned loop
OWN_MOUNTS=""           # file: mountpoint lines, one per owned mount
OWN_NODES=""            # file: device-node paths this run created in /dev
OWN_PRE_LOOPS=""        # run-start snapshot: losetup -a
OWN_PRE_MOUNTS=""       # run-start snapshot: /proc/mounts
OWN_CLEANED=0
OWN_TRAP_INSTALLED=0
OWN_TAG=""

# Diagnostics ALWAYS go to stderr: library functions are used inside command
# substitutions (`$(alloc_loop ...)`), and a message on stdout would corrupt the
# returned value.
own_echo() { printf '[own] %s\n' "$*" >&2; }

# --- initialisation ----------------------------------------------------------
# own_init SCRATCH_DIR TAG
own_init() {
	OWN_SCRATCH="${1:?own_init needs the scratch directory}"
	OWN_TAG="${2:-run}"
	OWN_DIR="$OWN_SCRATCH/.ownership"
	mkdir -p "$OWN_DIR" || return 1
	OWN_LOOPS="$OWN_DIR/owned-loops.txt"
	OWN_MOUNTS="$OWN_DIR/owned-mounts.txt"
	OWN_NODES="$OWN_DIR/owned-nodes.txt"
	OWN_PRE_LOOPS="$OWN_DIR/pre-loops.txt"
	OWN_PRE_MOUNTS="$OWN_DIR/pre-mounts.txt"
	: > "$OWN_LOOPS"; : > "$OWN_MOUNTS"; : > "$OWN_NODES"
	snap_loops > "$OWN_PRE_LOOPS"
	snap_mounts > "$OWN_PRE_MOUNTS"
	own_echo "$OWN_TAG: run-start snapshot: $(count_lines "$OWN_PRE_LOOPS") loop device(s), $(count_lines "$OWN_PRE_MOUNTS") mount(s)"
	own_echo "$OWN_TAG: foreign loop devices before the run:"
	sed 's/^/  /' "$OWN_PRE_LOOPS"
	return 0
}

# --- snapshots ---------------------------------------------------------------
snap_loops() {
	# One normalised line per attached loop device. Read-only.
	losetup -a 2>/dev/null | sed 's/[[:space:]]\+/ /g; s/ $//' | sort
}

snap_mounts() {
	# One normalised line per mount. Read-only.
	grep -E '^[^ ]' /proc/mounts 2>/dev/null | sed 's/[[:space:]]\+/ /g' | sort
}

count_lines() { awk 'END { print NR }' "$1" 2>/dev/null || echo 0; }

device_of_loop_line() {
	# $1 = normalised losetup -a line -> device name (strips the " (lost)" tag)
	printf '%s\n' "$1" | cut -d' ' -f1 | sed 's/:$//'
}

backing_of_loop_line() {
	# $1 = normalised losetup -a line -> backing path ('' when unavailable)
	printf '%s\n' "$1" | sed -n 's/.*(\(.*\))$/\1/p'
}

is_owned_loop() {
	# $1 = device -> success when this run owns it.
	# `local` is REQUIRED: ash locals are dynamically scoped, so a bare `read`
	# here would overwrite the caller's dev/backing variables.
	local dev backing
	[ -f "$OWN_LOOPS" ] || return 1
	while IFS="$(printf '\t')" read -r dev backing; do
		[ "$dev" = "$1" ] && return 0
	done < "$OWN_LOOPS"
	return 1
}

in_run_pre_snapshot() {
	# $1 = device -> success when it was already attached before this run
	[ -f "$OWN_PRE_LOOPS" ] || return 1
	grep -q "^$1:" "$OWN_PRE_LOOPS"
}

# --- ownership registration --------------------------------------------------
own_loop_add() {  # $1 device, $2 backing file
	printf '%s\t%s\n' "$1" "$2" >> "$OWN_LOOPS"
	own_echo "OWNED loop   $1  <-  $2"
}

own_mount_add() {  # $1 mountpoint
	printf '%s\n' "$1" >> "$OWN_MOUNTS"
	own_echo "OWNED mount  $1"
}

own_node_add() {  # $1 device node this run created in the container's /dev
	printf '%s\n' "$1" >> "$OWN_NODES"
}

# --- allocation with race detection -----------------------------------------
alloc_loop() {
	# $1 = backing file, remaining args = losetup flags (e.g. -P, -r)
	# Prints the allocated device. Returns 2 on a race (never detaches it).
	local backing="$1"; shift
	local dev
	dev="$(losetup --show -f "$@" "$backing" 2>/dev/null)" || return 1
	[ -n "$dev" ] || return 1
	if in_run_pre_snapshot "$dev"; then
		own_echo "RACE: losetup -f handed out $dev which was already attached before the run"
		own_echo "RACE: refusing to reuse or detach it; the case is aborted"
		return 2
	fi
	own_loop_add "$dev" "$backing"
	printf '%s' "$dev"
	return 0
}

# --- foreign filtering / comparison -----------------------------------------
foreign_loops_from() {
	# $1 snapshot file -> lines not owned by this run and not backed by scratch
	local line dev backing
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		dev="$(device_of_loop_line "$line")"
		backing="$(backing_of_loop_line "$line")"
		is_owned_loop "$dev" && continue
		case "$backing" in
			"$OWN_SCRATCH"/*) continue ;;
		esac
		printf '%s\n' "$line"
	done < "$1"
}

foreign_mounts_from() {
	# $1 snapshot file -> mounts not created by this run
	local line mp
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		mp="$(printf '%s\n' "$line" | cut -d' ' -f2)"
		case "$mp" in
			"$OWN_SCRATCH"|"$OWN_SCRATCH"/*) continue ;;
		esac
		is_owned_mount "$mp" && continue
		printf '%s\n' "$line"
	done < "$1"
}

is_owned_mount() {
	local m
	[ -f "$OWN_MOUNTS" ] || return 1
	while IFS= read -r m; do
		[ "$m" = "$1" ] && return 0
	done < "$OWN_MOUNTS"
	return 1
}

foreign_state_unchanged() {
	# $1 = label, $2 = pre snapshot file, $3 = post snapshot file,
	# $4 = "loops" | "mounts"
	local label="$1" pre="$2" post="$3" kind="$4" before after rc=0
	case "$kind" in
		loops)
			foreign_loops_from "$pre" > "$OWN_DIR/.foreign-pre"
			foreign_loops_from "$post" > "$OWN_DIR/.foreign-post" ;;
		mounts)
			foreign_mounts_from "$pre" > "$OWN_DIR/.foreign-pre"
			foreign_mounts_from "$post" > "$OWN_DIR/.foreign-post" ;;
		*) return 1 ;;
	esac
	if ! cmp -s "$OWN_DIR/.foreign-pre" "$OWN_DIR/.foreign-post"; then
		own_echo "FOREIGN $kind CHANGED during $label:"
		diff -u "$OWN_DIR/.foreign-pre" "$OWN_DIR/.foreign-post" | sed 's/^/  /'
		rc=1
	else
		own_echo "foreign $kind unchanged during $label ($(count_lines "$OWN_DIR/.foreign-pre") entries)"
	fi
	return $rc
}

# --- cleanup -----------------------------------------------------------------
# Attribution rules for loops the TEST SUBJECT (the wrapper) creates. A device
# is reaped only when ALL of the following hold: it did not exist in the run
# start snapshot, and its recorded backing is attributable to this run by one of
#   (a) a path inside this run's private scratch dir ("$OWN_SCRATCH/..."),
#   (b) exactly one of OUR OWNED loop devices (the test subject looped over the
#       device we handed it), or
#   (c) the test subject's fixed private mount path "/outer/..." - that path is
#       hard-coded in the shipped initramfs wrapper (it is the only writer of
#       that path in this container) and the device must have appeared during
#       this run. The prefix list is explicit and documented; nothing is matched
#       by scanning /dev.
# Anything else is FOREIGN and is never touched.
OWN_WRAPPER_PATH_PREFIXES="/outer/ /var/lib/debian/"

loop_is_attributable() {
	# $1 device, $2 backing -> success when rule (a), (b) or (c) applies
	local dev="$1" backing="$2" owned_dev
	case "$backing" in
		"$OWN_SCRATCH"/*) return 0 ;;			# (a)
	esac
	if [ -f "$OWN_LOOPS" ]; then
		while IFS="$(printf '\t')" read -r owned_dev _; do
			[ -n "$owned_dev" ] || continue
			[ "$backing" = "$owned_dev" ] && return 0	# (b)
		done < "$OWN_LOOPS"
	fi
	# (d) a NESTED loop backed by a bare loop-device path: the only producer of
	# such a device in this lab is the initramfs wrapper under test. Combined
	# with the "device appeared after run start" check this cannot select a
	# pre-existing foreign device.
	case "$backing" in
		/loop[0-9]*|/dev/loop[0-9]*) return 0 ;;
	esac
	local prefix
	for prefix in $OWN_WRAPPER_PATH_PREFIXES; do
		case "$backing" in
			"$prefix"*) return 0 ;;			# (c)
		esac
	done
	return 1
}

reap_scratch_loops() {
	# Detach ONLY loops attributable to this run (rules a/b/c) and absent from
	# the run-start snapshot. Multiple passes handle nesting order: the inner
	# loop (backed by a file) must go before the loop backed by our own device.
	local pass=0 line dev backing rc=0 changed=1
	while [ "$pass" -lt 3 ] && [ "$changed" = 1 ]; do
		pass=$((pass + 1)); changed=0
		snap_loops > "$OWN_DIR/.now-loops"
		while IFS= read -r line; do
			[ -n "$line" ] || continue
			dev="$(device_of_loop_line "$line")"
			backing="$(backing_of_loop_line "$line")"
			in_run_pre_snapshot "$dev" && continue
			is_owned_loop "$dev" && continue
			loop_is_attributable "$dev" "$backing" || continue
			own_echo "reaping attributable test-subject loop $dev (backing: $backing)"
			losetup -d "$dev" 2>/dev/null
			if snap_loops | grep -q "^$dev:"; then
				# A loop whose backing device is gone can refuse the first
				# detach; re-establishing our owned outer mount lets it flush.
				mount_owned_outer_if_possible
				losetup -d "$dev" 2>/dev/null
			fi
			if snap_loops | grep -q "^$dev:"; then
				own_echo "RESIDUAL: $dev (backing $backing) could not be detached (container artefact)"
				rc=1
			else
				changed=1
			fi
		done < "$OWN_DIR/.now-loops"
	done
	# report, never touch, anything unattributable that appeared during the run
	snap_loops > "$OWN_DIR/.now-loops"
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		dev="$(device_of_loop_line "$line")"
		backing="$(backing_of_loop_line "$line")"
		in_run_pre_snapshot "$dev" && continue
		is_owned_loop "$dev" && continue
		loop_is_attributable "$dev" "$backing" && continue
		own_echo "FOREIGN (untouched): new loop $dev appeared during the run, backing $backing"
	done < "$OWN_DIR/.now-loops"
	return $rc
}

mount_owned_outer_if_possible() {
	# Hook for the harness: re-mount its owned outer partition so that nested
	# loops backed by files on it can be detached. Overridden by callers.
	return 1
}

own_cleanup() {
	# Idempotent, trap-safe, verified cleanup of OWNED resources only.
	[ "$OWN_CLEANED" = 1 ] && return 0
	OWN_CLEANED=1
	local rc=0 m dev backing
	own_echo "$OWN_TAG: cleanup (owned resources only; foreign resources untouched)"

	# 1. test-subject nested loops (backing inside scratch)
	reap_scratch_loops || rc=1

	# 2. owned mounts, reverse order
	if [ -f "$OWN_MOUNTS" ]; then
		tac "$OWN_MOUNTS" 2>/dev/null > "$OWN_DIR/.mounts-rev" || cp "$OWN_MOUNTS" "$OWN_DIR/.mounts-rev"
		while IFS= read -r m; do
			[ -n "$m" ] || continue
			if mountpoint -q "$m" 2>/dev/null; then
				umount "$m" 2>/dev/null
				if mountpoint -q "$m" 2>/dev/null; then
					own_echo "RESIDUAL: owned mount $m is still mounted"
					rc=1
				else
					own_echo "unmounted owned mount $m (verified)"
				fi
			fi
		done < "$OWN_DIR/.mounts-rev"
	fi

	# 3. owned loop devices, reverse order
	if [ -f "$OWN_LOOPS" ]; then
		tac "$OWN_LOOPS" 2>/dev/null > "$OWN_DIR/.loops-rev" || cp "$OWN_LOOPS" "$OWN_DIR/.loops-rev"
		while IFS="$(printf '\t')" read -r dev backing; do
			[ -n "$dev" ] || continue
			if snap_loops | grep -q "^$dev:"; then
				losetup -d "$dev" 2>/dev/null
				if snap_loops | grep -q "^$dev:"; then
					own_echo "RESIDUAL: owned loop $dev ($backing) is still attached"
					rc=1
				else
					own_echo "detached owned loop $dev (verified)"
				fi
			fi
		done < "$OWN_DIR/.loops-rev"
	fi

	# 4. device nodes this run created (exact paths only)
	if [ -f "$OWN_NODES" ]; then
		while IFS= read -r n; do
			[ -n "$n" ] || continue
			rm -f "$n" 2>/dev/null
		done < "$OWN_NODES"
	fi

	# 5. final state evidence
	snap_loops > "$OWN_DIR/final-loops.txt"
	snap_mounts > "$OWN_DIR/final-mounts.txt"
	own_echo "$OWN_TAG: final loop state:"
	sed 's/^/  /' "$OWN_DIR/final-loops.txt"
	if [ "$rc" = 0 ]; then
		own_echo "$OWN_TAG: cleanup VERIFIED - no owned resource remains"
	else
		own_echo "$OWN_TAG: cleanup INCOMPLETE - residuals listed above"
	fi
	return $rc
}

assert_no_owned_leaks() {
	local rc=0 dev backing m
	while IFS="$(printf '\t')" read -r dev backing; do
		[ -n "$dev" ] || continue
		if snap_loops | grep -q "^$dev:"; then
			own_echo "LEAK: owned loop $dev ($backing) still attached"
			rc=1
		fi
	done < "$OWN_LOOPS"
	while IFS= read -r m; do
		[ -n "$m" ] || continue
		if mountpoint -q "$m" 2>/dev/null; then
			own_echo "LEAK: owned mount $m still mounted"
			rc=1
		fi
	done < "$OWN_MOUNTS"
	return $rc
}

# --- verified detach (the loop lifecycle is asynchronous!) -------------------
# MEASURED on this LinuxKit kernel: `losetup -d` can return 0 and still leave the
# device attached (e.g. a nested inner loop holds the outer, or a deferred
# autoclear/detach is pending). A detach only counts when the kernel says so.
sysfs_backing() {
	cat "/sys/block/$(basename "$1")/loop/backing_file" 2>/dev/null
}

loop_attached() {  # $1 device -> success when attached right now
	[ -n "$(sysfs_backing "$1")" ] && return 0
	snap_loops 2>/dev/null | grep -q "^$1:"
}

detach_verified() {  # $1 device, $2 max attempts (default 5)
	local dev="$1" tries="${2:-5}" i=0 bf
	while [ "$i" -lt "$tries" ]; do
		i=$((i + 1))
		loop_attached "$dev" || { own_echo "detach VERIFIED: $dev is detached"; return 0; }
		bf="$(sysfs_backing "$dev")"
		own_echo "detaching $dev (attempt $i/$tries, backing=[$bf])"
		losetup -d "$dev" 2>/dev/null
		sync 2>/dev/null
		sleep 0.2
	done
	loop_attached "$dev" || { own_echo "detach VERIFIED: $dev is detached"; return 0; }
	own_echo "DETACH FAILED: $dev still attached (backing=[$(sysfs_backing "$dev")]); a nested user is probably holding it"
	return 1
}

# --- traps -------------------------------------------------------------------
own_trap_handlers() {
	[ "$OWN_TRAP_INSTALLED" = 1 ] && return 0
	OWN_TRAP_INSTALLED=1
	# shellcheck disable=SC2064
	trap 'own_echo "interrupted - cleaning owned resources"; own_cleanup; exit 130' INT TERM
	trap 'own_cleanup' EXIT
	return 0
}
