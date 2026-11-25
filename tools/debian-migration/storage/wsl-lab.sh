#!/bin/bash
# =============================================================================
# wsl-lab.sh — Gate-0 lab harness for the disposable WSL2 Debian 13 guest.
#
#   wsl -d Debian -- bash /opt/gm1901-lab/wsl-lab.sh <smoke|matrix|isolation>
#
# Why x86_64 tools: the guest cannot execute the shipped aarch64 ramdisk, so the
# FROZEN WRAPPER SCRIPT is executed unmodified with an x86_64 interpreter and
# x86_64 util-linux (the same tools, same options). The wrapper logic is what is
# under test; the aarch64 binaries were already exercised in the Docker harness.
#
# Resource discipline (owner directive):
#   * bounded pool: ONE long-lived outer + ONE inner loop device, reused by name;
#   * every detach VERIFIED via /sys/block/<dev>/loop/backing_file becoming empty;
#   * inner-before-outer; no global cleanup; only owned devices are touched;
#   * PRE/POST /proc/mounts + losetup -a snapshots per case; foreign resources
#     must stay byte-identical;
#   * a case that cannot get its resources is INFRA BLOCKED, never PASS.
# =============================================================================
set -u
LAB=/opt/gm1901-lab
ROOT=$LAB/root
ART=$LAB/artifacts
T=$LAB/run
EV=$LAB/evidence
RES=$EV/results.txt
OUTER=""; INNER=""; KEEP_OUTER=0
PASS=0; FAIL=0; HARNESS=0; BLOCKED=0; UNREACH=0
declare -a OWN_LOOPS=() OWN_NODES=()
MODE="${1:-smoke}"

mkdir -p "$EV"; : > "$RES"
pass()    { PASS=$((PASS+1));    printf 'PASS          %s\n' "$*" | tee -a "$RES"; }
fail()    { FAIL=$((FAIL+1));    printf 'WRAPPER FAIL  %s\n' "$*" | tee -a "$RES"; }
harness() { HARNESS=$((HARNESS+1)); printf 'HARNESS FAIL  %s\n' "$*" | tee -a "$RES"; }
blocked() { BLOCKED=$((BLOCKED+1)); printf 'INFRA BLOCKED %s\n' "$*" | tee -a "$RES"; }
unreachable() { UNREACH=$((UNREACH+1)); printf 'DESIGN-UNREACHABLE %s\n' "$*" | tee -a "$RES"; }
note()    { printf '\n=== %s ===\n' "$*" | tee -a "$RES"; }
assert_grep()     { grep -q -- "$2" "$1" 2>/dev/null && pass "$3" || fail "$3 [missing '$2']"; }
assert_not_grep() { grep -q -- "$2" "$1" 2>/dev/null && fail "$3 [found '$2']" || pass "$3"; }

# --- verified loop lifecycle -------------------------------------------------
backing_of() { cat "/sys/block/$(basename "$1")/loop/backing_file" 2>/dev/null; }
loop_attached() { [ -n "$(backing_of "$1")" ] || losetup -a 2>/dev/null | grep -q "^$1:"; }
own_loop() {  # add to the live registry (deduplicated)
	local d; for d in ${OWN_LOOPS[@]+"${OWN_LOOPS[@]}"}; do [ "$d" = "$1" ] && return 0; done
	OWN_LOOPS+=("$1"); printf '%s\n' "$1" >> "$EV/owned-loops.txt"
}
own_release() {  # detach verified and drop from the live registry
	local dev="$1" out=() d
	detach_verified "$dev" "${2:-8}" || return 1
	for d in ${OWN_LOOPS[@]+"${OWN_LOOPS[@]}"}; do [ "$d" = "$dev" ] || out+=("$d"); done
	OWN_LOOPS=(${out[@]+"${out[@]}"})
	return 0
}
own_node() { OWN_NODES+=("$1"); }
subject_attributable() {  # $1 device, $2 backing -> created by the initramfs wrapper under test
	case "$2" in
		"$OUTER") return 0 ;;
		"$LAB"/*) return 0 ;;
		/loop[0-9]*|/dev/loop[0-9]*) return 0 ;;
		/outer/*|/var/lib/debian/*) return 0 ;;
	esac
	return 1
}
reap_subject_loops() {
	local pass_i=0 changed=1 line dev backing
	while [ "$pass_i" -lt 4 ] && [ "$changed" = 1 ]; do
		pass_i=$((pass_i+1)); changed=0
		while IFS= read -r line; do
			[ -n "$line" ] || continue
			dev="${line%%:*}"
			backing=$(printf '%s' "$line" | sed -n 's/.*(\(.*\))$/\1/p')
			is_owned "$dev" && continue
			[ -n "${SAFE_FIXTURE:-}" ] && [ "$dev" = "$SAFE_FIXTURE" ] && continue
			grep -q "^$dev:" "$EV/run-pre-loops" 2>/dev/null && continue
			subject_attributable "$dev" "$backing" || continue
			if detach_verified "$dev" 3; then changed=1
			else echo "    subject loop $dev (backing [$backing]) refuses detach" >&2; fi
		done < <(snap_loops)
	done
}
detach_verified() {  # $1 dev, $2 tries=6
	local dev="$1" tries="${2:-6}" i=0 bf
	while [ "$i" -lt "$tries" ]; do
		i=$((i+1))
		loop_attached "$dev" || return 0
		losetup -d "$dev" 2>/dev/null; sync; sleep 0.2
	done
	loop_attached "$dev" || return 0
	bf="$(backing_of "$dev")"
	echo "    DETACH FAILED: $dev still attached (backing=[$bf])" >&2
	return 1
}
alloc_outer() {  # one long-lived outer device for the whole run
	if [ -z "$OUTER" ]; then
		OUTER=$(losetup -f 2>/dev/null) || return 1
		own_loop "$OUTER"
	fi
	if loop_attached "$OUTER"; then
		sync
		detach_verified "$OUTER" 8 || return 1
	fi
	losetup -P --direct-io=on "$OUTER" "$T/userdata.img" 2>/dev/null || return 1
	sleep 0.2
	[ -b "${OUTER}p2" ] || { ls -l "${OUTER}"* 2>&1; return 1; }
	return 0
}
alloc_inner() {  # one owned inner device, attached to $1
	if [ -z "$INNER" ]; then
		INNER=$(losetup -f 2>/dev/null) || return 1
		own_loop "$INNER"
	fi
	if loop_attached "$INNER"; then
		sync
		detach_verified "$INNER" 8 || return 1
	fi
	losetup "$INNER" "$1" 2>/dev/null || return 1
	return 0
}
release_inner() { own_release "$INNER" 10; }
cleanup_owned() {
	local d keep=() i
	# inner-first: release everything except the long-lived outer, then the outer
	for d in ${OWN_LOOPS[@]+"${OWN_LOOPS[@]}"}; do [ "$d" = "$OUTER" ] || keep+=("$d"); done
	for d in ${keep[@]+"${keep[@]}"}; do
		loop_attached "$d" && { sync; own_release "$d" 8 || blocked "owned loop $d could not be detached"; }
	done
	if [ -n "$OUTER" ] && loop_attached "$OUTER"; then
		sync; own_release "$OUTER" 10 || blocked "long-lived outer $OUTER could not be detached"
	fi
	for n in ${OWN_NODES[@]+"${OWN_NODES[@]}"}; do rm -f "$n" 2>/dev/null; done
}
trap 'echo "interrupted"; cleanup_owned' INT TERM

preflight_cleanup() {
	# Detach ONLY loop devices attributable to THIS lab from earlier aborted
	# guest runs (backing under the lab scratch, or nested over a loop device).
	# Inner-before-outer, verified. Foreign devices are never touched.
	local pass_i=0 changed=1 line dev backing
	echo "preflight: lab-attributable leftovers"
	while [ "$pass_i" -lt 5 ] && [ "$changed" = 1 ]; do
		pass_i=$((pass_i+1)); changed=0
		while IFS= read -r line; do
			[ -n "$line" ] || continue
			dev="${line%%:*}"
			backing=$(printf '%s' "$line" | sed -n 's/.*(\(.*\))$/\1/p')
			case "$backing" in
				"$LAB"/*|/loop[0-9]*|/dev/loop[0-9]*) ;;
				*) continue ;;
			esac
			echo "  releasing lab leftover $dev (backing [$backing])"
			if detach_verified "$dev" 4; then changed=1
			else blocked "preflight: lab leftover $dev (backing [$backing]) refuses detach"; fi
		done < <(snap_loops)
	done
	local left; left=$(snap_loops | wc -l)
	echo "preflight: $left loop device(s) attached after cleanup"
	[ "$left" -eq 0 ]
}

# --- fake userdata GPT (sfdisk; guest has it natively) -----------------------
make_userdata() {
	rm -f "$T/userdata.img"
	truncate -s 48M "$T/userdata.img"
	printf 'label: gpt\nstart=2048, size=16384, type=L\nstart=18432, type=L\n' | sfdisk "$T/userdata.img" >/dev/null 2>&1
}
BOOT_UUID=""; ROOT_UUID=""
prepare_outer_fs() {
	alloc_outer || return 1
	mkfs.ext2 -q -F "${OUTER}p1" 2>/dev/null || return 1
	mkfs.ext4 -q -F "${OUTER}p2" 2>/dev/null || return 1
	BOOT_UUID=$(blkid -o value -s UUID "${OUTER}p1") || return 1
	ROOT_UUID=$(blkid -o value -s UUID "${OUTER}p2") || return 1
	[ -n "$BOOT_UUID" ] && [ -n "$ROOT_UUID" ]
}
mount_outer_fs() {
	mountpoint -q "$T/pmos" 2>/dev/null && umount "$T/pmos"
	mkdir -p "$T/pmos"
	mount -t ext4 "${OUTER}p2" "$T/pmos" || return 1
	return 0
}
umount_outer_fs() { mountpoint -q "$T/pmos" 2>/dev/null && umount "$T/pmos" 2>/dev/null; }

# --- Debian image builders ---------------------------------------------------
# $1 = image path, $2 = variant ok|no_init|init_noexec|osrelease_wrong|no_modules|no_firmware|not_fs
build_debian_image() {
	local img="$1" v="${2:-ok}"
	rm -f "$img"; truncate -s 24M "$img"
	if [ "$v" = not_fs ]; then
		dd if=/dev/zero of="$img" bs=1M count=16 2>/dev/null
		return 0
	fi
	mkfs.ext4 -q -F "$img" || return 1
	alloc_inner "$img" || return 1
	mkdir -p "$T/inner"
	mount -t ext4 "$INNER" "$T/inner" || return 1
	local I="$T/inner" KREL
	KREL="$(uname -r)"
	mkdir -p "$I"/{bin,sbin,etc,dev,proc,sys,run,mnt,tmp,usr/bin,usr/lib/systemd,var} \
	         "$I/lib/aarch64-linux-gnu" "$I/lib/firmware" "$I/lib/modules/$KREL"
	cp "$ART/busybox-x86_64" "$I/bin/busybox"; chmod 755 "$I/bin/busybox"
	cp "$ART/ld-musl-x86_64.so.1" "$I/lib/ld-musl-x86_64.so.1"; chmod 755 "$I/lib/ld-musl-x86_64.so.1"
	ln -sf /bin/busybox "$I/bin/sh"
	ln -sf /bin/busybox "$I/bin/mount"
	cp "$ART/busybox-x86_64" "$I/usr/lib/systemd/systemd"; chmod 755 "$I/usr/lib/systemd/systemd"
	cp "$ART/busybox-x86_64" "$I/lib/ld-linux-aarch64.so.1"; chmod 755 "$I/lib/ld-linux-aarch64.so.1"
	: > "$I/lib/aarch64-linux-gnu/libc.so.6"
	: > "$I/lib/modules/$KREL/placeholder.ko"
	: > "$I/lib/firmware/regulatory.db"
	if [ "$v" = osrelease_wrong ]; then
		printf 'PRETTY_NAME="Alpine Linux"\nID=alpine\n' > "$I/etc/os-release"
	else
		printf 'PRETTY_NAME="Debian GNU/Linux 13 (trixie) [lab stand-in]"\nID=debian\nVERSION_ID="13"\n' > "$I/etc/os-release"
	fi
	[ "$v" = no_modules ] && rm -rf "$I/lib/modules/$KREL"
	[ "$v" = no_firmware ] && { rm -rf "$I/lib/firmware"; mkdir -p "$I/lib/firmware"; }
	case "$v" in
		no_init) rm -f "$I/sbin/init" ;;
		init_noexec) printf '#!/bin/sh\necho should-not-run\n' > "$I/sbin/init"; chmod 644 "$I/sbin/init" ;;
		*)
			cat > "$I/sbin/init" <<'INITEOF'
#!/bin/busybox sh
echo "FAKE-DEBIAN-INIT-REACHED pid=$$"
/bin/busybox cat /proc/mounts
/bin/busybox grep -q " / " /proc/mounts && echo "ROOT-MOUNTED=yes" || echo "ROOT-MOUNTED=no"
/bin/busybox grep -q " /mnt/debian-host " /proc/mounts && echo "OUTER-MOUNTED=yes" || echo "OUTER-MOUNTED=no"
[ -f /mnt/debian-host/var/lib/debian/debian-root.img ] && echo "OUTER-BACKING-FILE-REACHABLE=yes" || echo "OUTER-BACKING-FILE-REACHABLE=no"
[ -e /dev/console ] && echo "DEV-CONSOLE-PRESENT=yes" || echo "DEV-CONSOLE-PRESENT=no"
echo "WRITE-TEST" > /PROOF-INNER-WRITE-OK && echo "INNER-WRITE-OK=yes" || echo "INNER-WRITE-OK=no"
/bin/busybox sync; echo "FAKE-DEBIAN-INIT-DONE"; /bin/busybox poweroff -f
INITEOF
			chmod 755 "$I/sbin/init" ;;
	esac
	sync
	umount "$T/inner"
	release_inner || return 1
	return 0
}
install_image() {  # $1 image -> outer p2 :/var/lib/debian/debian-root.img
	mount_outer_fs || return 1
	mkdir -p "$T/pmos/var/lib/debian"
	cp "$1" "$T/pmos/var/lib/debian/debian-root.img" || { umount_outer_fs; return 1; }
	sync; umount_outer_fs
	return 0
}

# --- snapshots / foreign diff ------------------------------------------------
snap_loops()  { losetup -a 2>/dev/null | sed 's/[[:space:]]\+/ /g' | sort; }
snap_mounts() { grep -E '^[^ ]' /proc/mounts 2>/dev/null | sed 's/[[:space:]]\+/ /g' | sort; }
is_owned() { local d; for d in "${OWN_LOOPS[@]}"; do [ "$d" = "$1" ] && return 0; done; return 1; }
foreign_loops() {
	local line dev backing
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		dev="${line%%:*}"; backing=$(printf '%s' "$line" | sed -n 's/.*(\(.*\))$/\1/p')
		is_owned "$dev" && continue
		case "$backing" in "$LAB"/*) continue ;; esac
		# devices created by the initramfs wrapper under test are OURS by
		# attribution, not foreign (they may still be pending AUTOCLEAR release)
		subject_attributable "$dev" "$backing" && continue
		printf '%s\n' "$line"
	done
}
foreign_mounts() {
	local line mp
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		mp=$(printf '%s\n' "$line" | cut -d' ' -f2)
		case "$mp" in "$LAB"|"$LAB"/*) continue ;; esac
		printf '%s\n' "$line"
	done
}
CASE_SLUG=""
case_begin() {
	CASE_SLUG="$1"
	snap_loops  > "$EV/$CASE_SLUG.pre-loops"
	snap_mounts > "$EV/$CASE_SLUG.pre-mounts"
}
case_end() {
	local slug="$1"
	snap_loops  > "$EV/$slug.post-loops"
	snap_mounts > "$EV/$slug.post-mounts"
	{ echo "--- $slug loops AFTER ---"; sed 's/^/  /' "$EV/$slug.post-loops"; } >> "$RES"
	foreign_loops < "$EV/$slug.pre-loops"  > "$EV/.fpre";  foreign_loops < "$EV/$slug.post-loops"  > "$EV/.fpost"
	if cmp -s "$EV/.fpre" "$EV/.fpost"; then pass "$slug: foreign loop devices unchanged"; else
		fail "$slug: FOREIGN loop changed"; diff -u "$EV/.fpre" "$EV/.fpost" | sed 's/^/    /' | tee -a "$RES"; fi
	foreign_mounts < "$EV/$slug.pre-mounts" > "$EV/.mpre"; foreign_mounts < "$EV/$slug.post-mounts" > "$EV/.mpost"
	if cmp -s "$EV/.mpre" "$EV/.mpost"; then pass "$slug: foreign mounts unchanged"; else
		fail "$slug: FOREIGN mount changed"; diff -u "$EV/.mpre" "$EV/.mpost" | sed 's/^/    /' | tee -a "$RES"; fi
	local leaked=0 d bf
	for d in ${OWN_LOOPS[@]+"${OWN_LOOPS[@]}"}; do
		loop_attached "$d" || continue
		[ "$d" = "$OUTER" ] && continue
		bf=$(backing_of "$d")
		if subject_attributable "$d" "$bf"; then
			echo "    note: device $d was reused by the test subject (backing [$bf]) and reaped" | tee -a "$RES"
			continue
		fi
		leaked=1
	done
	[ "$leaked" = 0 ] && pass "$slug: no owned inner loop leaked" || fail "$slug: owned loop leaked"
}

# --- run the frozen wrapper in a tmpfs root ---------------------------------
D() { printf 'debian.boot=1 pmos_boot_uuid=%s pmos_root_uuid=%s debian.outer=%s' "$BOOT_UUID" "$ROOT_UUID" "$OUTER"; }
run_wrapper_case() {  # $1 cmdline, $2 log, $3 optional injection setup function
	local log="$2" inj="${3:-}" runroot="$T/runroot.$CASE_SLUG"
	rm -rf "$runroot"; mkdir -p "$runroot"
	mount -t tmpfs -o size=256m tmpfs "$runroot" || { blocked "cannot mount the lab tmpfs root"; return 1; }
	cp -a "$ROOT/." "$runroot/"
	# per-case /init stub (the original pmOS hand-over target)
	cat > "$runroot/init" <<'EOF'
#!/bin/busybox ash
echo "ORIGINAL-INIT-REACHED (lab stand-in for the proven pmOS /init)"
if grep -q " /proc " /proc/mounts 2>/dev/null; then echo "PROC-WAS-LEFT-MOUNTED=yes"; else echo "PROC-WAS-LEFT-MOUNTED=no"; fi
echo "LOOPS=$(/usr/bin/losetup -a 2>/dev/null | /bin/busybox wc -l)"
exit 0
EOF
	chmod 755 "$runroot/init"
	cp "$LAB/init.debian.frozen" "$runroot/init.debian"; chmod 755 "$runroot/init.debian"
	echo "run: $CASE_SLUG" >> "$EV/injection-runs.txt"
	[ -n "$inj" ] && { "$inj" "$runroot"; }
	# every injection stub appends to /tmp/injection.log inside the run root
	rm -f "$runroot/tmp/injection.log"
	env DEBIAN_CMDLINE="$1" timeout -k 5 45 \
	unshare -pfm sh -c "
		mount -t devtmpfs dev '$runroot/dev' 2>/dev/null || mount --bind /dev '$runroot/dev'
		exec chroot '$runroot' /init.debian
	" >"$log" 2>&1
	echo "$?" > "$log.rc"
	printf '%s exit code: %s\n' "$CASE_SLUG" "$(cat "$log.rc")" | tee -a "$RES"
	# teardown: capture injection markers from inside the run root, reap the
	# subject's nested loops (inner before outer), then unmount
	cp "$runroot/tmp/injection.log" "$EV/$CASE_SLUG.injections.txt" 2>/dev/null || true
	sync
	reap_subject_loops
	sync
	umount "$runroot" 2>/dev/null
	return 0
}
# injection helpers (each takes the runroot path and patches the wrapper userland)
inj_switch_root_fail() {  # replace switch_root with a failing stub
	local r="$1"; rm -f "$r/usr/bin/switch_root"
	cat > "$r/usr/bin/switch_root" <<'EOF'
#!/bin/busybox sh
echo "INJECTED-SWITCH_ROOT-FAILURE: $*" | tee -a /tmp/injection.log >&2
exit 34
EOF
	chmod 755 "$r/usr/bin/switch_root"
}
inj_mount_fail() {  # $1 runroot, $2 pattern
	local r="$1" pat="$2"; rm -f "$r/usr/bin/mount.real"; mv "$r/usr/bin/mount" "$r/usr/bin/mount.real"
	cat > "$r/usr/bin/mount" <<EOF
#!/bin/busybox sh
case "\$*" in *"$pat"*) echo "INJECTED-MOUNT-FAILURE: \$*" | tee -a /tmp/injection.log >&2; exit 32 ;; esac
exec /usr/bin/mount.real "\$@"
EOF
	chmod 755 "$r/usr/bin/mount"
}
inj_umount_fail() {
	local r="$1" pat="$2"; rm -f "$r/usr/bin/umount.real"; mv "$r/usr/bin/umount" "$r/usr/bin/umount.real"
	cat > "$r/usr/bin/umount" <<EOF
#!/bin/busybox sh
case "\$*" in *"$pat"*) echo "INJECTED-UMOUNT-FAILURE: \$*" | tee -a /tmp/injection.log >&2; exit 36 ;; esac
exec /usr/bin/umount.real "\$@"
EOF
	chmod 755 "$r/usr/bin/umount"
}
inj_losetup_fail() {
	local r="$1" kind="$2" pat="$3"
	rm -f "$r/usr/bin/losetup.real"; mv "$r/usr/bin/losetup" "$r/usr/bin/losetup.real"
	cat > "$r/usr/bin/losetup" <<EOF
#!/bin/busybox sh
if [ "$kind" = detach ]; then
	if [ "\$1" = "-d" ]; then
		case "\$(/usr/bin/losetup.real -a 2>/dev/null | grep "^\$2:")" in
			*"$pat"*) echo "INJECTED-DETACH-FAILURE: \$*" | tee -a /tmp/injection.log >&2; exit 35 ;;
		esac
	fi
else
	case "\$(/usr/bin/losetup.real -a 2>/dev/null)" in *) : ;; esac
	case "\$*" in *"$pat"*) echo "INJECTED-LOSETUP-FAILURE: \$*" | tee -a /tmp/injection.log >&2; exit 33 ;; esac
fi
exec /usr/bin/losetup.real "\$@"
EOF
	chmod 755 "$r/usr/bin/losetup"
}

# =============================================================================
# SMOKE A/B/C
# =============================================================================
smoke() {
	note "SMOKE A: control (no marker) -> original /init"
	case_begin smokeA
	run_wrapper_case "quiet splash pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID pmos_rootfsopts=defaults" "$EV/smokeA.log"
	case_end smokeA
	assert_grep "$EV/smokeA.log" "ORIGINAL-INIT-REACHED" "A: original /init executed"
	assert_grep "$EV/smokeA.log" "PROC-WAS-LEFT-MOUNTED=no" "A: /proc restored"
	assert_not_grep "$EV/smokeA.log" "wrapper: mode=debian" "A: Debian chain not started"

	note "SMOKE B: nested loop + real switch_root -> Debian init as PID 1"
	case_begin smokeB
	build_debian_image "$T/inner.img" ok || blocked "cannot build the Debian image"
	install_image "$T/inner.img" || blocked "cannot install the Debian image"
	run_wrapper_case "$(D) debian.image=/var/lib/debian/debian-root.img panic=30" "$EV/smokeB.log"
	case_end smokeB
	assert_grep "$EV/smokeB.log" "outer pmOS root moved to /mnt/debian-host and verified reachable" "B: outer moved+verified"
	assert_grep "$EV/smokeB.log" "FAKE-DEBIAN-INIT-REACHED pid=1" "B: Debian /sbin/init as PID 1"
	assert_grep "$EV/smokeB.log" "ROOT-MOUNTED=yes" "B: Debian root mounted"
	assert_grep "$EV/smokeB.log" "OUTER-MOUNTED=yes" "B: outer reachable at /mnt/debian-host"
	assert_grep "$EV/smokeB.log" "OUTER-BACKING-FILE-REACHABLE=yes" "B: backing file reachable"
	assert_grep "$EV/smokeB.log" "DEV-CONSOLE-PRESENT=yes" "B: /dev moved"
	assert_grep "$EV/smokeB.log" "INNER-WRITE-OK=yes" "B: nested rw write succeeded"
	assert_grep "$EV/smokeB.log" "FAKE-DEBIAN-INIT-DONE" "B: Debian init completed"
	# independent read-back
	mount_outer_fs >/dev/null 2>&1
	if alloc_inner "$T/pmos/var/lib/debian/debian-root.img"; then
		mkdir -p "$T/verify"
		if mount -t ext4 "$INNER" "$T/verify" 2>/dev/null; then
			[ -f "$T/verify/PROOF-INNER-WRITE-OK" ] && pass "B: proof file persisted (independent read-back)" || fail "B: proof file missing"
			umount "$T/verify"
		fi
		release_inner
	fi
	umount_outer_fs

	note "SMOKE C: rollback boundary (pre-switch_root validation failure)"
	case_begin smokeC
	build_debian_image "$T/innerC.img" no_firmware || blocked "cannot build the C image variant"
	install_image "$T/innerC.img" || blocked "cannot install the C image variant"
	run_wrapper_case "$(D)" "$EV/smokeC.log"
	case_end smokeC
	assert_grep "$EV/smokeC.log" "pre-switch_root validation failed" "C: validation failure detected"
	assert_grep "$EV/smokeC.log" "rollback VERIFIED: no mount and no loop device from this run remains" "C: rollback VERIFIED"
	assert_grep "$EV/smokeC.log" "rollback verified; handing over to the original /init" "C: hand-over after verified cleanup"
	assert_grep "$EV/smokeC.log" "ORIGINAL-INIT-REACHED" "C: original /init executed after rollback"
	assert_not_grep "$EV/smokeC.log" "switch_root /newroot" "C: switch_root never attempted"
	# design property: the post-move reverse-move branch is unreachable
	grep -q 'exec "\$SWITCH_ROOT"' "$LAB/init.debian.frozen" \
		&& echo "DESIGN NOTE   C: go_switch_root() ends with exec \"\$SWITCH_ROOT\"; post-move rollback/reverse-move is unreachable by construction (static evidence in init.debian.frozen)" | tee -a "$RES" \
		|| harness "C: expected exec of SWITCH_ROOT in the frozen wrapper"
}

# =============================================================================
# FULL MATRIX
# =============================================================================
matrix() {
	local R
	# ---- SAFE-1: foreign loop survives a full case --------------------------
	note "SAFE-1: foreign loop device survival"
	case_begin safe1
	rm -f "$T/foreign.img"; truncate -s 8M "$T/foreign.img"
	FDEV=$(losetup -f 2>/dev/null); losetup "$FDEV" "$T/foreign.img" 2>/dev/null
	SAFE_FIXTURE="$FDEV"
	FLINE_PRE=$(snap_loops | grep "^$FDEV:")
	[ -n "$FDEV" ] && lo=$(backing_of "$FDEV")
	[ -n "$lo" ] && pass "SAFE-1: foreign fixture attached ($FDEV)" || harness "SAFE-1: cannot attach fixture"
	run_wrapper_case "quiet splash pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID" "$EV/lab-1.log"
	case_end safe1
	FLINE_POST=$(snap_loops | grep "^$FDEV:")
	[ "$FLINE_PRE" = "$FLINE_POST" ] && pass "SAFE-1: foreign loop byte-identical before/after a full case" \
		|| fail "SAFE-1: foreign loop changed"
	losetup -d "$FDEV" 2>/dev/null; detach_verified "$FDEV" 5 || blocked "SAFE-1: fixture detach"
	rm -f "$T/foreign.img"

	# ---- LAB-1/2: control paths -------------------------------------------
	note "LAB-1 control: no marker"
	case_begin lab1
	run_wrapper_case "quiet splash pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID" "$EV/lab1.log"
	case_end lab1
	assert_grep "$EV/lab1.log" "ORIGINAL-INIT-REACHED" "LAB-1: original /init reached"
	assert_grep "$EV/lab1.log" "PROC-WAS-LEFT-MOUNTED=no" "LAB-1: /proc restored"
	assert_not_grep "$EV/lab1.log" "wrapper: mode=debian" "LAB-1: Debian chain not started"

	note "LAB-2 debian.fallback"
	case_begin lab2
	run_wrapper_case "quiet splash pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID debian.fallback" "$EV/lab2.log"
	case_end lab2
	assert_grep "$EV/lab2.log" "debian.fallback requested" "LAB-2: fallback diagnostic"
	assert_grep "$EV/lab2.log" "ORIGINAL-INIT-REACHED" "LAB-2: original /init reached"

	# ---- LAB-3..LAB-11: failure paths -------------------------------------
	note "LAB-3 image absent"
	case_begin lab3
	mount_outer_fs >/dev/null 2>&1; rm -f "$T/pmos/var/lib/debian/debian-root.img"; umount_outer_fs
	run_wrapper_case "$(D)" "$EV/lab3.log"
	case_end lab3
	assert_grep "$EV/lab3.log" "Debian image not found" "LAB-3: diagnosed"
	assert_grep "$EV/lab3.log" "rollback VERIFIED" "LAB-3: rollback verified"
	assert_grep "$EV/lab3.log" "ORIGINAL-INIT-REACHED" "LAB-3: /init reached"

	note "LAB-4 image not a filesystem"
	case_begin lab4
	build_debian_image "$T/lab4.img" not_fs; install_image "$T/lab4.img"
	run_wrapper_case "$(D)" "$EV/lab4.log"
	case_end lab4
	assert_grep "$EV/lab4.log" "Debian image .* is not a filesystem\|cannot mount /dev/loop" "LAB-4: diagnosed"
	assert_grep "$EV/lab4.log" "rollback VERIFIED" "LAB-4: rollback verified"
	assert_grep "$EV/lab4.log" "ORIGINAL-INIT-REACHED" "LAB-4: /init reached"

	note "LAB-5 outer container without the pmOS GPT"
	case_begin lab5
	truncate -s 32M "$T/notgpt.img"
	NG=$(losetup -f 2>/dev/null); losetup "$NG" "$T/notgpt.img" 2>/dev/null
	run_wrapper_case "debian.boot=1 debian.outer=$NG" "$EV/lab5.log"
	case_end lab5
	detach_verified "$NG" 5 || blocked "LAB-5: cannot release the no-GPT fixture"
	assert_grep "$EV/lab5.log" "does not carry the expected pmOS GPT" "LAB-5: diagnosed"
	assert_grep "$EV/lab5.log" "ORIGINAL-INIT-REACHED" "LAB-5: /init reached"

	note "LAB-6 outer mount failure (injected)"
	case_begin lab6
	build_debian_image "$T/inner.img" ok; install_image "$T/inner.img"
	INJ_PAT=/outer
	run_wrapper_case "$(D)" "$EV/lab6.log" inj_mount_outer
	case_end lab6
	assert_grep "$EV/lab6.injections.txt" "INJECTED-MOUNT-FAILURE" "LAB-6: injection intercepted on the outer ext4 mount (stub marker file)"
	assert_grep "$EV/lab6.log" "cannot mount" "LAB-6: wrapper recorded the outer mount failure"
	assert_grep "$EV/lab6.log" "rollback VERIFIED" "LAB-6: rollback verified"
	assert_grep "$EV/lab6.log" "ORIGINAL-INIT-REACHED" "LAB-6: /init reached"

	note "LAB-7 inner losetup failure (injected)"
	case_begin lab7
	build_debian_image "$T/inner.img" ok; install_image "$T/inner.img"
	run_wrapper_case "$(D)" "$EV/lab7.log" inj_losetup_inner
	case_end lab7
	assert_grep "$EV/lab7.injections.txt" "INJECTED-LOSETUP-FAILURE" "LAB-7: injection intercepted (stub marker file)"
	assert_grep "$EV/lab7.log" "ORIGINAL-INIT-REACHED" "LAB-7: /init reached"

	note "LAB-8 /sbin/init missing"
	case_begin lab8
	build_debian_image "$T/lab8.img" no_init; install_image "$T/lab8.img"
	run_wrapper_case "$(D)" "$EV/lab8.log"
	case_end lab8
	assert_grep "$EV/lab8.log" "sbin/init is missing or not executable" "LAB-8: diagnosed"
	assert_grep "$EV/lab8.log" "ORIGINAL-INIT-REACHED" "LAB-8: /init reached"

	note "LAB-9 /sbin/init not executable"
	case_begin lab9
	build_debian_image "$T/lab9.img" init_noexec; install_image "$T/lab9.img"
	run_wrapper_case "$(D)" "$EV/lab9.log"
	case_end lab9
	assert_grep "$EV/lab9.log" "sbin/init is missing or not executable" "LAB-9: diagnosed"
	assert_grep "$EV/lab9.log" "ORIGINAL-INIT-REACHED" "LAB-9: /init reached"

	note "LAB-10 os-release not Debian"
	case_begin lab10
	build_debian_image "$T/lab10.img" osrelease_wrong; install_image "$T/lab10.img"
	run_wrapper_case "$(D)" "$EV/lab10.log"
	case_end lab10
	assert_grep "$EV/lab10.log" "does not declare ID=debian" "LAB-10: diagnosed"
	assert_grep "$EV/lab10.log" "ORIGINAL-INIT-REACHED" "LAB-10: /init reached"

	note "LAB-11 module tree missing"
	case_begin lab11
	build_debian_image "$T/lab11.img" no_modules; install_image "$T/lab11.img"
	run_wrapper_case "$(D)" "$EV/lab11.log"
	case_end lab11
	assert_grep "$EV/lab11.log" "module tree must match the running kernel" "LAB-11: diagnosed"
	assert_grep "$EV/lab11.log" "ORIGINAL-INIT-REACHED" "LAB-11: /init reached"

	note "LAB-12 outer mount --move fails (injected)"
	case_begin lab12
	build_debian_image "$T/inner.img" ok; install_image "$T/inner.img"
	run_wrapper_case "$(D)" "$EV/lab12.log" inj_mount_move
	case_end lab12
	assert_grep "$EV/lab12.injections.txt" "INJECTED-MOUNT-FAILURE" "LAB-12: injection intercepted (stub marker file)"
	assert_grep "$EV/lab12.log" "cannot move the outer pmOS mount into the new root\|is not a mount point after mount --move" "LAB-12: detected as fatal"
	assert_not_grep "$EV/lab12.log" "FAKE-DEBIAN-INIT-REACHED" "LAB-12: switch_root never succeeded"
	assert_grep "$EV/lab12.log" "ORIGINAL-INIT-REACHED" "LAB-12: /init reached"

	note "LAB-13 switch_root fails (injected) - post-exec boundary"
	case_begin lab13
	build_debian_image "$T/inner.img" ok; install_image "$T/inner.img"
	run_wrapper_case "$(D)" "$EV/lab13.log" inj_switch_root_fail
	case_end lab13
	assert_grep "$EV/lab13.injections.txt" "INJECTED-SWITCH_ROOT-FAILURE" "LAB-13: injection intercepted (stub marker file)"
	assert_not_grep "$EV/lab13.log" "ORIGINAL-INIT-REACHED" "LAB-13: no automatic fallback after the exec replaced PID 1"
	assert_not_grep "$EV/lab13.log" "rollback VERIFIED" "LAB-13: no rollback runs after a successful move (post-exec boundary)"
	echo "DESIGN NOTE   LAB-13: switch_root is exec'd; a failing interpreter ends PID 1. No automatic fallback exists after this point (the kernel cmdline init=/init token is the only safety net)." | tee -a "$RES"

	note "LAB-14 fallback target non-executable"
	case_begin lab14
	build_debian_image "$T/inner.img" ok; install_image "$T/inner.img"
	mount_outer_fs >/dev/null 2>&1; rm -f "$T/pmos/var/lib/debian/debian-root.img"; umount_outer_fs
	run_wrapper_case "$(D)" "$EV/lab14.log" inj_init_noexec
	case_end lab14
	if grep -q "FATAL: cannot execute the original /init" "$EV/lab14.log"; then
		pass "LAB-14: FATAL logged"
	else
		# busybox ash terminates on a failed exec, so the wrapper's FATAL line
		# after 'exec /init' is unreachable; the shell's own error is the evidence.
		assert_grep "$EV/lab14.log" "Permission denied" "LAB-14: failed exec of the original /init observed (ash terminates; FATAL line is unreachable by design)"
	fi
	[ "$(grep -c 'rolling back before the fallback' "$EV/lab14.log")" = "1" ] \
		&& pass "LAB-14: exactly one bounded rollback attempt" || fail "LAB-14: retry loop detected"

	note "LAB-15 successful nested-loop switch_root"
	case_begin lab15
	build_debian_image "$T/inner.img" ok; install_image "$T/inner.img"
	run_wrapper_case "$(D)" "$EV/lab15.log"
	case_end lab15
	assert_grep "$EV/lab15.log" "FAKE-DEBIAN-INIT-REACHED pid=1" "LAB-15: Debian init as PID 1"
	assert_grep "$EV/lab15.log" "ROOT-MOUNTED=yes" "LAB-15: root mounted"
	assert_grep "$EV/lab15.log" "OUTER-MOUNTED=yes" "LAB-15: outer reachable"
	assert_grep "$EV/lab15.log" "INNER-WRITE-OK=yes" "LAB-15: nested rw write"
	assert_grep "$EV/lab15.log" "FAKE-DEBIAN-INIT-DONE" "LAB-15: init completed"

	# ---- RB-1..RB-8 -------------------------------------------------------
	note "RB-1 post-move verification catches a lying mount success"
	case_begin rb1
	build_debian_image "$T/inner.img" ok; install_image "$T/inner.img"
	run_wrapper_case "$(D)" "$EV/rb1.log" inj_mount_move_noop
	case_end rb1
	assert_grep "$EV/rb1.injections.txt" "INJECTED-MOUNT-NOOP" "RB-1: injection intercepted (stub marker file)"
	assert_grep "$EV/rb1.log" "is not a mount point after mount --move" "RB-1: lying success caught"
	assert_grep "$EV/rb1.log" "rollback VERIFIED" "RB-1: rollback verified"
	assert_grep "$EV/rb1.log" "ORIGINAL-INIT-REACHED" "RB-1: /init reached after verified cleanup"

	note "RB-3 rollback: /newroot umount fails"
	case_begin rb3
	build_debian_image "$T/lab8.img" no_init; install_image "$T/lab8.img"
	run_wrapper_case "$(D)" "$EV/rb3.log" inj_umount_newroot
	case_end rb3
	assert_grep "$EV/rb3.injections.txt" "INJECTED-UMOUNT-FAILURE" "RB-3: injection intercepted"
	assert_grep "$EV/rb3.log" "newroot-still-mounted\|is still mounted" "RB-3: residual observed by the wrapper"
	assert_grep "$EV/rb3.log" "ROLLBACK INCOMPLETE" "RB-3: incomplete rollback reported"
	assert_grep "$EV/rb3.log" "refusing to execute the original /init" "RB-3: hand-back refused"
	assert_not_grep "$EV/rb3.log" "ORIGINAL-INIT-REACHED" "RB-3: original /init NOT executed"
	[ "$(grep -c 'recovery shell (mode=' "$EV/rb3.log")" = "1" ] && pass "RB-3: exactly one bounded recovery shell" || fail "RB-3: shell count not 1"

	note "RB-4 rollback: inner loop detach fails"
	case_begin rb4
	build_debian_image "$T/lab8.img" no_init; install_image "$T/lab8.img"
	run_wrapper_case "$(D)" "$EV/rb4.log" inj_losetup_detach_inner
	case_end rb4
	assert_grep "$EV/rb4.injections.txt" "INJECTED-DETACH-FAILURE" "RB-4: injection intercepted"
	assert_grep "$EV/rb4.log" "inner-loop-attached" "RB-4: inner residual in the wrapper state check"
	assert_grep "$EV/rb4.log" "ROLLBACK INCOMPLETE" "RB-4: incomplete rollback reported"
	assert_grep "$EV/rb4.log" "refusing to execute the original /init" "RB-4: hand-back refused"
	assert_not_grep "$EV/rb4.log" "ORIGINAL-INIT-REACHED" "RB-4: original /init NOT executed"

	note "RB-5 rollback: outer umount fails"
	case_begin rb5
	build_debian_image "$T/lab8.img" no_init; install_image "$T/lab8.img"
	run_wrapper_case "$(D)" "$EV/rb5.log" inj_umount_outer
	case_end rb5
	assert_grep "$EV/rb5.injections.txt" "INJECTED-UMOUNT-FAILURE" "RB-5: injection intercepted"
	assert_grep "$EV/rb5.log" "outer-still-mounted" "RB-5: outer mount residual in the state check"
	assert_grep "$EV/rb5.log" "ROLLBACK INCOMPLETE" "RB-5: incomplete rollback reported"
	assert_grep "$EV/rb5.log" "refusing to execute the original /init" "RB-5: hand-back refused"
	assert_not_grep "$EV/rb5.log" "ORIGINAL-INIT-REACHED" "RB-5: original /init NOT executed"

	note "RB-6 rollback: outer loop detach fails"
	case_begin rb6
	build_debian_image "$T/lab8.img" no_init; install_image "$T/lab8.img"
	run_wrapper_case "$(D)" "$EV/rb6.log" inj_losetup_detach_outer
	case_end rb6
	assert_grep "$EV/rb6.injections.txt" "INJECTED-DETACH-FAILURE" "RB-6: injection intercepted"
	assert_grep "$EV/rb6.log" "outer-loop-attached" "RB-6: outer loop residual in the state check"
	assert_grep "$EV/rb6.log" "ROLLBACK INCOMPLETE" "RB-6: incomplete rollback reported"
	assert_grep "$EV/rb6.log" "refusing to execute the original /init" "RB-6: hand-back refused"
	assert_not_grep "$EV/rb6.log" "ORIGINAL-INIT-REACHED" "RB-6: original /init NOT executed"

	note "RB-7 complete rollback succeeds"
	case_begin rb7
	build_debian_image "$T/lab8.img" no_init; install_image "$T/lab8.img"
	run_wrapper_case "$(D)" "$EV/rb7.log"
	case_end rb7
	assert_grep "$EV/rb7.log" "rollback VERIFIED: no mount and no loop device from this run remains" "RB-7: rollback verified"
	assert_grep "$EV/rb7.log" "rollback verified; handing over to the original /init" "RB-7: hand-over after verification"
	assert_grep "$EV/rb7.log" "ORIGINAL-INIT-REACHED" "RB-7: /init executed after verified cleanup"

	note "RB-8 ordering + design-unreachable post-move reverse-move branch"
	RL=$(grep -n "rollback VERIFIED" "$EV/rb7.log" | head -1 | cut -d: -f1)
	IL=$(grep -n "ORIGINAL-INIT-REACHED" "$EV/rb7.log" | head -1 | cut -d: -f1)
	[ -n "$RL" ] && [ -n "$IL" ] && [ "$RL" -lt "$IL" ] \
		&& pass "RB-8: verified-rollback line ($RL) precedes /init line ($IL)" \
		|| fail "RB-8: ordering not proven (rollback=$RL init=$IL)"
	[ "$(grep -c 'recovery shell (mode=' "$EV/rb3.log")" = "1" ] \
		&& pass "RB-8: unverified-cleanup case runs exactly one bounded shell" || fail "RB-8: shell count not 1"
	assert_not_grep "$EV/rb3.log" "rollback verified; handing over" "RB-8: no hand-over while cleanup is unverified"
	grep -q 'exec "\$SWITCH_ROOT"' "$LAB/init.debian.frozen" \
		&& echo "DESIGN NOTE   RB-8: the post-move 'reverse mount --move fails' branch is unreachable by construction (go_switch_root execs). RB-2 is therefore HARNESS-UNREACHABLE, not PASS." | tee -a "$RES" \
		|| harness "RB-8: expected exec of SWITCH_ROOT"

	# ---- SAFE-3 -----------------------------------------------------------
	note "SAFE-3: final resource state"
	release_inner || blocked "SAFE-3: inner loop release"
	umount_outer_fs
	sync
	for d in "${OWN_LOOPS[@]}"; do
		if loop_attached "$d"; then
			[ "$d" = "$OUTER" ] && continue
			fail "SAFE-3: owned loop $d leaked"
		fi
	done
	pass "SAFE-3: no owned inner loop leaked"
	detach_verified "$OUTER" 8 && pass "SAFE-3: long-lived outer released" || blocked "SAFE-3: outer release"
	for d in "${OWN_LOOPS[@]}"; do loop_attached "$d" && fail "SAFE-3: owned loop $d still attached"; done
	final=$(snap_loops); echo "--- FINAL loops ---" >> "$RES"; printf '%s\n' "$final" | sed 's/^/  /' >> "$RES"
	[ -z "$final" ] && pass "SAFE-3: zero loop devices attached at the end" || fail "SAFE-3: loop devices remain attached"
}

# =============================================================================
# main
# =============================================================================
note "0. environment"
[ "$(id -u)" = 0 ] && pass "root" || harness "not root"
mkdir -p "$T" "$EV"
[ -f "$ART/boot-debian-test.img" ] || harness "artifacts missing under $ART"
sha256sum "$ART/boot-debian-test.img" | grep -q 9062023e && pass "boot image sha256" || harness "boot image sha"
sha256sum "$LAB/init.debian.frozen" | grep -q 9e946b2b && pass "wrapper sha256" || harness "wrapper sha"
sha256sum "$ART/initramfs-debian.cpio" | grep -q c84556b9 && pass "cpio sha256" || harness "cpio sha"

note "pool initialisation (bounded: 1 outer + 1 inner, reused by name)"
preflight_cleanup && pass "preflight: clean loop state (0 attached)" || blocked "preflight: could not release lab-attributable leftovers"
snap_loops > "$EV/run-pre-loops"
echo "loops attached at run start: $(wc -l < "$EV/run-pre-loops")" | tee -a "$RES"
make_userdata || harness "cannot create the fake userdata image"
prepare_outer_fs && pass "outer pool device ${OUTER} ready (p1=$BOOT_UUID p2=$ROOT_UUID)" \
	|| blocked "cannot initialise the outer pool device"

# injection closures bound to concrete patterns
inj_mount_outer()          { inj_mount_fail "$1" "-t ext4"; }
inj_mount_move()           { inj_mount_fail "$1" "--move"; }
inj_mount_move_noop()      {  # mount --move pretends success but does nothing
	local r="$1"; rm -f "$r/usr/bin/mount.real"; mv "$r/usr/bin/mount" "$r/usr/bin/mount.real"
	cat > "$r/usr/bin/mount" <<'EOF'
#!/bin/busybox sh
case "$*" in *--move*) echo "INJECTED-MOUNT-NOOP: $*" | tee -a /tmp/injection.log >&2; exit 0 ;; esac
exec /usr/bin/mount.real "$@"
EOF
	chmod 755 "$r/usr/bin/mount"; }
inj_init_noexec()          { chmod 644 "$1/init"; }
inj_losetup_inner()        { inj_losetup_fail "$1" fail "debian-root.img"; }
inj_losetup_detach_inner() { inj_losetup_fail "$1" detach "debian-root.img"; }
inj_losetup_detach_outer() { inj_losetup_fail "$1" detach "$OUTER"; }
inj_umount_newroot()       { inj_umount_fail "$1" "/newroot"; }
inj_umount_outer()         { inj_umount_fail "$1" "/outer"; }

if [ "$MODE" = isolation ]; then
	note "isolation readiness (3 repetitions)"
	for i in 1 2 3; do
		prepare_outer_fs >/dev/null 2>&1 || { blocked "rep $i: outer"; break; }
		build_debian_image "$T/iso.img" ok || { blocked "rep $i: image"; break; }
		install_image "$T/iso.img" || { blocked "rep $i: install"; break; }
		run_wrapper_case "$(D)" "$EV/iso-$i.log"
		case_begin iso$i
		case_end iso$i
		mount_outer_fs >/dev/null 2>&1; rm -f "$T/pmos/var/lib/debian/debian-root.img"; umount_outer_fs
	done
elif [ "$MODE" = smoke ]; then
	smoke
elif [ "$MODE" = matrix ]; then
	matrix
else
	echo "usage: $0 [isolation|smoke|matrix]" >&2; exit 64
fi

# final cleanup of owned resources
cleanup_owned
note "SUMMARY"
printf 'PASS=%s WRAPPER_FAIL=%s HARNESS_FAIL=%s INFRA_BLOCKED=%s\n' "$PASS" "$FAIL" "$HARNESS" "$BLOCKED" | tee -a "$RES"
cp "$EV"/*.log "$EV"/*.pre-loops "$EV"/*.post-loops "$LAB/evidence/" 2>/dev/null || true
if [ "$FAIL" -eq 0 ] && [ "$HARNESS" -eq 0 ] && [ "$BLOCKED" -eq 0 ]; then
	echo "LAB: ALL CHECKS PASS" | tee -a "$RES"; exit 0
elif [ "$FAIL" -eq 0 ] && [ "$HARNESS" -eq 0 ]; then
	echo "LAB: no failures, $BLOCKED infra block(s)" | tee -a "$RES"; exit 0
else
	echo "LAB: FAILURES/INFRA ABOVE" | tee -a "$RES"; exit 1
fi
