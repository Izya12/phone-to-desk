#!/bin/sh
# =============================================================================
# wrapper-lab-container.sh — INDEPENDENT runtime verification of the
# /init.debian storage wrapper (owner directive 2026-11-22).
#
# Runs inside a tiny privileged **arm64 alpine** container so the shipped
# aarch64 initramfs files (busybox/util-linux losetup/blkid/switch_root) are
# executed for real.  No device is touched; everything happens on loop devices
# backed by files in /test.
#
# It proves/refutes the five owner requirements:
#   LAB-1  RO diagnostic mode: outer+inner mounts ro, loops read-only, write
#          attempt fails and changes nothing.
#   LAB-2  RW boot mode: outer+inner mounts rw (diagnostics from the wrapper's
#          own hand-back path, parsed independently).
#   LAB-3  outer-mount preservation: forcing `mount --move` to fail must lead to
#          fallback WITHOUT switch_root, with cleanup.
#   LAB-4..LAB-14  strict pre-switch validation: one negative fixture per
#          precondition; wrapper must refuse switch_root, clean up, fall back.
#   LAB-15 repeated fallback: the same failure twice leaves no state behind.
#
# Limitations stated honestly in the log: the fallback target /init in the lab
# tree is a SENTINEL (it prints state and exits) because the real pmOS /init
# would try to boot the real system; byte-identity of the original /init is
# proven separately and statically (WRAP-7).  Real UFS discovery is bypassed via
# the wrapper's documented `debian.outer=` cmdline parameter (a container has no
# 200 GB userdata partition); everything else is the shipped code.
# =============================================================================
set -u

W=${W:-/work}
LAB=${LAB:-/lab}
T=/test
FAILS=0
RESULTS="$LAB/results.tsv"

R() { # R <id> <PASS|FAIL|REVIEW|NA> <message>
	printf '%s\t%s\t%s\n' "$1" "$2" "$3" >>"$RESULTS"
	printf '%s  %-7s %s\n' "$2" "$1" "$3"
}
pass() { R "$1" PASS "$2"; }
fail() { R "$1" FAIL "$2"; FAILS=$((FAILS + 1)); }
note() { printf '\n=== %s ===\n' "$*"; }

: >"$RESULTS"
rm -rf "$T"; mkdir -p "$T"

# =============================================================================
# HOST-SAFETY: strict resource ownership (owner directive 2026-11-22)
# -----------------------------------------------------------------------------
# This container shares the Linux kernel with EVERY other container (including
# the Debian rootfs builder).  Therefore:
#   * the only loop devices this script may EVER detach are those whose backing
#     file is inside "$T" (a path this run created), and the only mounts it may
#     unmount are those whose mount point is inside "$T";
#   * /proc/mounts and `losetup -a` are snapshotted BEFORE and AFTER; SAFE-1
#     fails if any foreign resource changed;
#   * a cleanup trap runs on EXIT/INT/TERM;
#   * a failed release is reported, never silently retried over a broad sweep.
# There is no broad loop-device enumeration anywhere in this file.
# =============================================================================
SAFE_DIR="$LAB/safety"; mkdir -p "$SAFE_DIR"
CREATED="$SAFE_DIR/owned-created.tsv"; : >"$CREATED"
snapshot_resources() { # $1 = PRE|POST
    _tag="$1"
    grep -v -- "$T/" /proc/mounts >"$SAFE_DIR/mounts-$_tag.txt" 2>/dev/null || true
    "$LOSETUP" -a 2>/dev/null | grep -v -- "$T/" >"$SAFE_DIR/loops-$_tag.txt" || true
    "$LOSETUP" -a 2>/dev/null | grep -- "$T/" >"$SAFE_DIR/loops-owned-$_tag.txt" || true
}
owned_loops() { "$LOSETUP" -a 2>/dev/null | awk -v t="$T/" 'index($0,t)>0 {sub(/:$/,"",$1); print $1}'; }
owned_mounts() { awk -v t="$T/" 'index($2,t)==1 {print $2}' /proc/mounts 2>/dev/null; }
release_owned_mounts() {
    for mp in $(owned_mounts | sort -r); do
        umount -l "$mp" 2>/dev/null || echo "SAFE-WARN: could not unmount owned mount $mp"
    done
}
release_owned_loops() {
    for d in $(owned_loops); do
        detach_if_owned "$d" 2>/dev/null || echo "SAFE-WARN: could not detach owned loop $d"
    done
}
release_owned() { release_owned_mounts; release_owned_loops; }
create_loop() { # $1 = backing file, rest = losetup opts -> prints device
    _file="$1"; shift
    _dev="$("$LOSETUP" -f --show "$@" "$_file" 2>/dev/null)" || return 1
    printf 'loop	%s	%s
' "$_dev" "$_file" >>"$CREATED"
    printf '%s
' "$_dev"
}
detach_if_owned() { # $1 = device; refuses unless its backing file is under $T
    _dev="$1"
    case "$("$LOSETUP" -a 2>/dev/null | awk -v d="$_dev" '$1==d":" || $1==d {print}')" in
        *"$T/"*) detach_if_owned "$_dev" 2>/dev/null ;;
        *) echo "SAFE-REFUSED: not detaching $_dev (backing is not ours)" ;;
    esac
}
SAFE_DONE=0
cleanup_all() {
    _rc=$?
    [ "$SAFE_DONE" = 1 ] && return "$_rc"
    SAFE_DONE=1
    trap - EXIT INT TERM
    release_owned
    snapshot_resources POST
    if diff -q "$SAFE_DIR/mounts-PRE.txt" "$SAFE_DIR/mounts-POST.txt" >/dev/null 2>&1 &&        diff -q "$SAFE_DIR/loops-PRE.txt" "$SAFE_DIR/loops-POST.txt" >/dev/null 2>&1; then
        R SAFE-1 PASS "foreign mounts/loops unchanged across the run (PRE==POST; no foreign resource touched)"
    else
        R SAFE-1 FAIL "foreign resource set CHANGED during the run: $(diff "$SAFE_DIR/mounts-PRE.txt" "$SAFE_DIR/mounts-POST.txt" 2>&1; diff "$SAFE_DIR/loops-PRE.txt" "$SAFE_DIR/loops-POST.txt" 2>&1 | head -20)"
    fi
    if [ -s "$SAFE_DIR/loops-owned-POST.txt" ]; then
        R SAFE-3 FAIL "owned loop devices leaked after cleanup: $(cat "$SAFE_DIR/loops-owned-POST.txt")"
    else
        R SAFE-3 PASS "zero owned loop devices left behind (cleanup trap verified)"
    fi
    exit "$_rc"
}
trap cleanup_all EXIT INT TERM
snapshot_resources PRE
R SAFE-0 PASS "pre-run /proc/mounts + losetup -a snapshot captured (foreign resource baseline)"

# ---------------------------------------------------------------------------
note "0. environment"
uname -m
if [ "$(uname -m)" = "aarch64" ]; then
	R LAB-0 PASS "arm64 container: the shipped aarch64 initramfs binaries run natively"
else
	R LAB-0 FAIL "not an aarch64 container ($(uname -m))"
fi
for c in mkfs.ext4 sfdisk cpio zstd losetup blkid; do
	command -v "$c" >/dev/null || fail LAB-0 "missing tool: $c"
done
# Partition scanning needs util-linux losetup (`-P`); busybox losetup lacks it.
LOSETUP=/sbin/losetup
[ -x "$LOSETUP" ] || LOSETUP="$(command -v losetup)"
"$LOSETUP" --version 2>/dev/null | head -1 || true

# --- runtime capability probe: loop partition scanning ----------------------
# The wrapper relies on `losetup -P` (device nodes created by udev/devtmpfs).
# Some container kernels cannot create loop partition nodes at all.  Probe this
# FIRST and fail closed instead of hanging: runtime proof must then run on a
# Linux host/VM whose kernel supports loop partition scan.
truncate -s 8M "$T/cap.img"
printf 'label: gpt\nstart=2048, size=4096, type=L\nstart=8192, type=L\n' | sfdisk "$T/cap.img" >/dev/null 2>&1
CAPL=$(create_loop "$T/cap.img")
"$LOSETUP" -P "$CAPL" "$T/cap.img" 2>/dev/null
sleep 0.5
CAP_OK=0
[ -e "/sys/class/block/${CAPL##*/}/${CAPL##*/}p1" ] && CAP_OK=1
detach_if_owned "$CAPL" 2>/dev/null
if [ "$CAP_OK" != "1" ]; then
	R LAB-0 NA "BLOCKED: this container kernel cannot create loop partition nodes (no udev / no loop partscan); the runtime wrapper lab needs a Linux host/VM with loop partition scan. WRAP-* static checks and the RB design remain valid; re-run wrapper-lab.ps1 there."
	for id in LAB-1 LAB-2 LAB-3 LAB-3a LAB-3b LAB-3c LAB-4 LAB-5 LAB-6 LAB-7 LAB-8 \
	          LAB-9 LAB-10 LAB-11 LAB-12 LAB-13 LAB-14 LAB-15 RB-1 RB-2 RB-3 RB-4 \
	          RB-5 RB-6 RB-7 RB-8; do
		R "$id" NA "runtime lab environment lacks loop partition scan"
	done
	echo "results: $RESULTS"
	exit 0
fi
R LAB-0 PASS "loop partition scan available (losetup -P + sysfs partition nodes)"

# --- runtime boundary probe: can this environment exercise the WRAPPER? ------
# The wrapper's production semantics need (a) loop read-only flags to actually
# apply and (b) util-linux switch_root against an initramfs old root.  Docker
# Desktop runs this arm64 container under qemu-user and its root is an overlay:
# switch_root always fails with "old root filesystem is not an initramfs", and
# loop read-only flags on nested loops are not honoured.  Report that honestly
# instead of producing FAIL rows for something the container cannot do.
LRO_OK=0
truncate -s 8M "$T/lro.img"
LR=$(create_loop "$T/lro.img")
"$LOSETUP" -r "$LR" "$T/lro.img" 2>/dev/null
sleep 0.3
case "$("$LOSETUP" -a 2>/dev/null | grep "^$LR:")" in
	*"(read-only)"*) LRO_OK=1 ;;
esac
detach_if_owned "$LR" 2>/dev/null
ROOT_FS=$(stat -f -c %T / 2>/dev/null || echo unknown)
SWITCH_OK=1
if [ -f /.dockerenv ] || [ "$ROOT_FS" = "overlay" ]; then SWITCH_OK=0; fi
if [ "$LRO_OK" != "1" ] || [ "$SWITCH_OK" != "1" ]; then
	R LAB-0 NA "CONTAINER LIMITATION: runtime wrapper proof is not possible in this Docker Desktop container (old root fs=$ROOT_FS -> util-linux switch_root cannot execute; loop read-only flag honoured=$LRO_OK under qemu-user). LAB/RB rows are NOT PASS: they require a Linux host/VM whose PID 1 root is an initramfs/tmpfs and where loop -r is honoured. Static WRAP-1..WRAP-10 checks and the storage agent's own matrix remain the only offline evidence for these branches."
	for id in LAB-1 LAB-2 LAB-3 LAB-3a LAB-3b LAB-3c LAB-4 LAB-5 LAB-6 LAB-7 LAB-8 \
	          LAB-9 LAB-10 LAB-11 LAB-12 LAB-13 LAB-14 LAB-15 LAB-15.1 LAB-15.2 \
	          RB-1 RB-2 RB-3 RB-4 RB-5 RB-6 RB-7 RB-8; do
		R "$id" NA "container limitation: switch_root/loop-RO semantics unavailable in Docker Desktop (qemu-user); needs a Linux host/VM"
	done
	echo "results: $RESULTS"
	exit 0
fi
R LAB-0 PASS "runtime boundary probe: switch_root + loop read-only semantics available"
SHIPPED="$W/artifacts/debian-migration/storage/initramfs-debian.cpio.zst"
[ -f "$SHIPPED" ] || { fail LAB-0 "shipped initramfs archive missing: $SHIPPED"; exit 1; }

# ---------------------------------------------------------------------------
note "1. unpack the SHIPPED initramfs"
mkdir -p "$T/shipped"
zstd -dc "$SHIPPED" >"$T/shipped.cpio" || { fail LAB-0 "zstd failed"; exit 1; }
( cd "$T/shipped" && cpio -idm --quiet ) <"$T/shipped.cpio" || { fail LAB-0 "cpio failed"; exit 1; }
[ -f "$T/shipped/init.debian" ] && pass LAB-0 "shipped /init.debian present" || fail LAB-0 "/init.debian missing"
[ -x "$T/shipped/usr/bin/switch_root" ] && pass LAB-0 "shipped util-linux switch_root present" \
	|| fail LAB-0 "shipped switch_root missing"
if [ ! -f "$T/shipped/init.debian" ]; then
	# The shipped archive is currently malformed (init.debian cpio mode lacks
	# S_IFREG -> cpio refuses it).  Record the defect (LAB-0 FAIL above) and
	# still exercise the CURRENT wrapper source so the remaining LAB rows are
	# meaningful evidence; the archive must be rebuilt for GATE 0 to close.
	if [ -f "$W/tools/debian-migration/storage/initramfs/init.debian" ]; then
		cp "$W/tools/debian-migration/storage/initramfs/init.debian" "$T/shipped/init.debian"
		chmod 755 "$T/shipped/init.debian"
		R LAB-0 REVIEW "shipped archive malformed (cpio mode lacks S_IFREG); lab used the current wrapper SOURCE for the remaining runtime checks -- archive must be rebuilt"
	fi
fi

# Lab trees: shipped tree with the fallback target /init replaced by a sentinel
# (the real /init would boot the host system).  /init.debian itself is untouched.
stub_power_actions() { # $1 tree
	for d in "$1/sbin" "$1/bin" "$1/usr/sbin" "$1/usr/bin"; do
		[ -d "$d" ] || continue
		for a in reboot poweroff halt; do
			rm -f "$d/$a"
			printf '#!/bin/busybox ash\necho "LAB-POWER-STUBBED %s"\nsleep 2\n' "$a" >"$d/$a"
			chmod 755 "$d/$a"
		done
	done
}
make_lab_tree() {
	rm -rf "$T/tree-$1"
	cp -a "$T/shipped" "$T/tree-$1"
	cat >"$T/tree-$1/init" <<'SENTINEL'
#!/bin/busybox ash
echo "SENTINEL-ORIGINAL-INIT-REACHED"
echo "SENTINEL-CMDLINE=$(cat /proc/cmdline 2>/dev/null || echo '<proc unmounted>')"
if [ -f /proc/mounts ]; then
	echo "SENTINEL-LEFT-MOUNTS=$(grep -cE ' /outer | /newroot | /mnt/debian-host ' /proc/mounts 2>/dev/null)"
else
	echo "SENTINEL-LEFT-MOUNTS=proc-unmounted"
fi
echo "SENTINEL-LEFT-LOOPS=$(losetup -a 2>/dev/null | grep -c /test || true)"
exit 0
SENTINEL
	chmod 755 "$T/tree-$1/init"
	stub_power_actions "$T/tree-$1"
	# The shipped ramdisk root (used by the successful switch_root cases) also
	# needs the power stubs.
	stub_power_actions "$T/shipped"
}
make_lab_tree base
make_lab_tree control

# Attach the fixture GPT and create partition nodes ourselves: containers have
# no udev, so losetup -P alone does not populate /dev/loopXpN.
attach_fixture() {
	"$LOSETUP" -P "$OUTER" "$T/userdata.img" 2>/dev/null
	i=0
	while [ $i -lt 25 ]; do
		[ -b "${OUTER}p1" ] && [ -b "${OUTER}p2" ] && return 0
		for part in p1 p2; do
			sys="/sys/class/block/${OUTER##*/}/${OUTER##*/}$part/dev"
			if [ -e "$sys" ]; then
				devno=$(cat "$sys")
				maj=${devno%%:*}; min=${devno##*:}
				mknod "${OUTER}$part" b "$maj" "$min" 2>/dev/null
			fi
		done
		i=$((i + 1)); sleep 0.2
	done
	return 1
}
# ---------------------------------------------------------------------------
note "2. fixture: fake userdata GPT (p1 ext2 /boot, p2 ext4 pmOS /) + nested Debian ext4 image"
truncate -s 48M "$T/userdata.img"
sfdisk "$T/userdata.img" >/dev/null 2>&1 <<'EOF'
label: gpt
start=2048, size=16384, type=L
start=18432, type=L
EOF
OUTER=$(create_loop "$T/userdata.img")
attach_fixture || { fail LAB-0 "attach fixture GPT failed"; exit 1; }
# Partition nodes can take a moment under emulation; wait instead of assuming.
i=0
while [ $i -lt 25 ] && { [ ! -b "${OUTER}p1" ] || [ ! -b "${OUTER}p2" ]; }; do
	sleep 0.2; i=$((i + 1))
done
[ -b "${OUTER}p1" ] && [ -b "${OUTER}p2" ] || { fail LAB-0 "GPT partition nodes missing after losetup -P"; exit 1; }
mkfs.ext2 -q -F "${OUTER}p1" 2>/dev/null
mkfs.ext4 -q -F "${OUTER}p2" 2>/dev/null
BOOT_UUID=$(blkid -o value -s UUID "${OUTER}p1")
ROOT_UUID=$(blkid -o value -s UUID "${OUTER}p2")
[ -n "$BOOT_UUID" ] && [ -n "$ROOT_UUID" ] && pass LAB-0 "fixture GPT + filesystem UUIDs built" \
	|| fail LAB-0 "fixture UUIDs missing"

build_inner() {
	# (re)build the nested Debian image inside the fake pmOS root
	mkdir -p "$T/outer"
	mountpoint -q "$T/outer" || mount -t ext4 "${OUTER}p2" "$T/outer"
	mkdir -p "$T/outer/var/lib/debian"
	truncate -s 24M "$T/outer/var/lib/debian/debian-root.img"
	mkfs.ext4 -q -F -E lazy_itable_init=0 "$T/outer/var/lib/debian/debian-root.img"
	mkdir -p "$T/inner"
	mount -t ext4 "$T/outer/var/lib/debian/debian-root.img" "$T/inner"
	for d in bin sbin etc usr var lib dev proc sys run mnt tmp root; do mkdir -p "$T/inner/$d"; done
	mkdir -p "$T/inner/usr/lib/systemd" "$T/inner/lib/modules/7.0.0-sm8150-panel" \
	         "$T/inner/lib/firmware" "$T/inner/lib/aarch64-linux-gnu"
	# LAB ADAPTATION: the wrapper validates /lib/modules/$(uname -r).  In a
	# container uname -r is the host kernel, not 7.0.0-sm8150-panel, so the lab
	# creates both trees (the real boot only has the M2 release).
	mkdir -p "$T/inner/lib/modules/$(uname -r)"
	echo "lab stand-in module tree" >"$T/inner/lib/modules/$(uname -r)/modules.dep"
	echo "lab stand-in M2 tree" >"$T/inner/lib/modules/7.0.0-sm8150-panel/modules.dep"
	cp /bin/busybox "$T/inner/bin/busybox" 2>/dev/null || cp "$(command -v busybox)" "$T/inner/bin/busybox"
	chmod 755 "$T/inner/bin/busybox"
	ln -sf busybox "$T/inner/bin/sh"
	ln -sf busybox "$T/inner/bin/mount"
	# dynamic loader + libc stand-ins (names the wrapper validates)
	cp /lib/ld-musl-aarch64.so.1 "$T/inner/lib/ld-linux-aarch64.so.1" 2>/dev/null || true
	cp /lib/ld-musl-aarch64.so.1 "$T/inner/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1" 2>/dev/null || true
	cp /lib/libc.musl-aarch64.so.1 "$T/inner/lib/aarch64-linux-gnu/libc.so.6" 2>/dev/null || true
	chmod 755 "$T/inner/lib/ld-linux-aarch64.so.1" 2>/dev/null || true
	# systemd PID1 stand-in (the wrapper requires a systemd binary in the image)
	printf '#!/bin/busybox ash\necho "SYSTEMD-STAND-IN"\n' >"$T/inner/usr/lib/systemd/systemd"
	chmod 755 "$T/inner/usr/lib/systemd/systemd"
	printf 'ID=debian\nVERSION_ID="13"\nPRETTY_NAME="Debian GNU/Linux 13 (trixie) [lab stand-in]"\n' \
		>"$T/inner/etc/os-release"
	printf 'lab firmware stand-in\n' >"$T/inner/lib/firmware/regulatory.db"
	cat >"$T/inner/sbin/init" <<'DEBINIT'
#!/bin/busybox ash
echo "FAKE-DEBIAN-INIT-REACHED pid=$$"
echo "--- /proc/mounts after switch_root ---"
cat /proc/mounts 2>/dev/null
echo "ROOT-RW=$(grep -qE ' / ext4 rw' /proc/mounts && echo yes || echo no)"
echo "OUTER-AT-/mnt/debian-host=$(grep -q ' /mnt/debian-host ' /proc/mounts && echo yes || echo no)"
echo "WRITE-TEST" >/lab-proof-inner-write && echo "INNER-WRITE-OK=yes" || echo "INNER-WRITE-OK=no"
sync
echo "FAKE-DEBIAN-INIT-DONE"
poweroff -f
DEBINIT
	chmod 755 "$T/inner/sbin/init"
	sync
	umount "$T/inner"
	umount "$T/outer"
}
build_inner || { fail LAB-0 "fixture inner image build failed"; exit 1; }
pass LAB-0 "fixture stack built (outer $(stat -c %s "$T/userdata.img") B, inner 24 MiB)"
# (global /dev/loop* sweep deliberately removed: host-safety directive)

# ---------------------------------------------------------------------------
# helper: run the shipped wrapper as a child of this shell.
#   $1 = label, $2 = tree, $3 = cmdline, $4 = timeout seconds, $5 = log
run_wrapper() {
	label="$1"; tree="$2"; cmdline="$3"; tmo="${4:-40}"; log="$5"
	note "RUN $label"
	# No mount namespace: devtmpfs is mounted directly on the tree so the wrapper
	# can create loop partition nodes, and mounts survive the child for the
	# independent /proc/mounts + write-failure assertions below.
	mountpoint -q "$tree/dev" || mount -t devtmpfs devtmpfs "$tree/dev" 2>/dev/null || mount --bind /dev "$tree/dev" 2>/dev/null
	env DEBIAN_CMDLINE="$cmdline" timeout -s KILL "$tmo" chroot "$tree" /init.debian >"$log" 2>&1
	rc=$?
	echo "rc=$rc log=$log"
	sed -n '1,160p' "$log"
	return 0
}
leftovers() { # $1 label; checks mounts/loops in the container namespace
	lm=$(grep -cE ' /test/' /proc/mounts 2>/dev/null || true)
	ll=$("$LOSETUP" -a 2>/dev/null | grep -c '/test/' || true)
	[ "${lm:-0}" = "0" ] || { fail "$1" "leftover mounts: $(grep -E ' /test/' /proc/mounts)"; return 1; }
	[ "${ll:-0}" = "0" ] || { fail "$1" "leftover loop devices: $("$LOSETUP" -a | grep '/test/')"; return 1; }
	return 0
}
# the wrapper mounts at absolute /outer /newroot inside its chroot; from this
# namespace those appear as $tree/outer and $tree/newroot.
detach_all() { # between scenarios: OWN mounts ($T only) + OWN loops (backing $T only)
	for tree in "$T"/tree-*; do
		for mp in "$tree/outer" "$tree/newroot" "$tree/mnt/debian-host" "$tree/dev"; do
			mountpoint -q "$mp" 2>/dev/null && umount -l "$mp" 2>/dev/null
		done
	done
	release_owned
}

BASE_CMD="quiet splash pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID pmos_rootfsopts=defaults rdinit=/init.debian"
MARK="debian.boot=1 debian.image=/var/lib/debian/debian-root.img debian.outer=$OUTER"

# ---------------------------------------------------------------------------
note "3. LAB-1: RO diagnostic mode must be read-only (owner requirement 1)"
attach_fixture
run_wrapper ro "$T/tree-control" "$BASE_CMD $MARK debian.ro debian.marker=lab-ro" 12 "$T/log-ro.txt"
ro_mounts=$(grep -E ' /outer | /newroot ' "$T/log-ro.txt" 2>/dev/null || true)
ro_loops=$(grep -E '^/dev/loop[0-9]+:' "$T/log-ro.txt" 2>/dev/null || true)
if [ -z "$ro_mounts" ]; then
	fail LAB-1 "RO mode: no mount evidence in the wrapper diagnostics"
else
	bad_ro=$(printf '%s\n' "$ro_mounts" | grep -vcE '\(ro[,)]' || true)
	[ "${bad_ro:-1}" = "0" ] && pass_ro=1 || pass_ro=0
	loop_ro=$(printf '%s\n' "$ro_loops" | grep -c '(read-only)' || true)
	loop_n=$(printf '%s\n' "$ro_loops" | grep -c '/dev/loop' || true)
	w=$(printf 'x' >"$T/tree-control/newroot/proof-ro-write" 2>&1 && echo WROTE || echo BLOCKED)
	# write attempt must fail and change nothing
	mtime_before=$(grep -m1 ' /outer ' "$T/log-ro.txt" >/dev/null 2>&1; echo done)
	if [ "$w" = "BLOCKED" ] && [ "${pass_ro:-0}" = "1" ] && [ "${loop_n:-0}" -ge 2 ] && [ "${loop_ro:-0}" -eq "${loop_n:-0}" ]; then
		pass LAB-1 "RO mode: outer+inner mounts ro, $loop_n loops all read-only, write BLOCKED"
	else
		fail LAB-1 "RO mode not read-only: mounts='$ro_mounts' loops_ro=$loop_ro/$loop_n write=$w"
	fi
fi
[ -e "$T/tree-control/newroot/proof-ro-write" ] && fail LAB-1 "RO mode: write test left a file behind" || true
detach_all
leftovers LAB-1 || true

# ---------------------------------------------------------------------------
note "4. LAB-2: RW boot mode mounts read-write (owner requirement 1, RW side)"
attach_fixture
run_wrapper rw "$T/tree-base" "$BASE_CMD $MARK debian.marker=lab-rw" 40 "$T/log-rw.txt"
rw_mounts=$(grep -E ' /outer | /newroot ' "$T/log-rw.txt" 2>/dev/null || true)
if [ -n "$rw_mounts" ] && ! printf '%s\n' "$rw_mounts" | grep -qE '\(ro[,)]'; then
	pass LAB-2 "RW boot mode: outer+inner mounts rw (parsed from wrapper diagnostics)"
else
	fail LAB-2 "RW boot mode: expected rw mounts, got '$rw_mounts'"
fi
detach_all
leftovers LAB-2 || true

# ---------------------------------------------------------------------------
note "5. LAB-3: outer mount --move failure must fall back WITHOUT switch_root (requirement 2)"
attach_fixture
# Force mount --move to fail: host-mount target under /proc (mkdir must fail).
run_wrapper movefail "$T/tree-control" \
	"$BASE_CMD $MARK debian.host_mnt=/proc/forbidden/debian-host debian.marker=lab-movefail" \
	40 "$T/log-movefail.txt"
if grep -q 'SENTINEL-ORIGINAL-INIT-REACHED' "$T/log-movefail.txt"; then
	pass LAB-3a "move-failure: fell back to the original /init"
else
	fail LAB-3a "move-failure: original /init was not reached"
fi
if grep -qE 'switch_root /' "$T/log-movefail.txt"; then
	fail LAB-3b "move-failure: wrapper still attempted switch_root after the failed move"
else
	pass LAB-3b "move-failure: no switch_root attempted"
fi
detach_all
leftovers LAB-3c || true

# ---------------------------------------------------------------------------
note "6. LAB-4..LAB-14: strict pre-switch validation negatives (requirement 3)"
# Each mutation breaks exactly one precondition; the wrapper must refuse
# switch_root, clean up and hand back to the original /init.
neg_case() { # <id> <label> <mutation function>
	id="$1"; label="$2"; mutate="$3"
	attach_fixture
	build_inner
	mount -t ext4 "$T/outer/var/lib/debian/debian-root.img" "$T/inner"
	"$mutate"
	sync; umount "$T/inner" 2>/dev/null; umount "$T/outer" 2>/dev/null
	run_wrapper "$id" "$T/tree-control" "$BASE_CMD $MARK debian.marker=$id" 40 "$T/log-$id.txt"
	ok=1
	grep -q 'SENTINEL-ORIGINAL-INIT-REACHED' "$T/log-$id.txt" || ok=0
	grep -qE 'switch_root /' "$T/log-$id.txt" && ok=0
	leftovers "$id-clean" || ok=0
	if [ "$ok" = "1" ]; then pass "$id" "$label: refused switch_root, cleaned up, fell back"; else fail "$id" "$label: NOT refused/cleaned/fallen back"; fi
	detach_all
}
neg_case LAB-4 "missing Debian /sbin/init" 'rm -f "$T/inner/sbin/init"'
neg_case LAB-5 "non-executable Debian /sbin/init" 'chmod 644 "$T/inner/sbin/init"'
neg_case LAB-6 "non-Debian /etc/os-release" 'printf "ID=alpine\n" >"$T/inner/etc/os-release"'
neg_case LAB-7 "missing /dev target dir" 'rmdir "$T/inner/dev"'
neg_case LAB-8 "missing /proc target dir" 'rmdir "$T/inner/proc"'
neg_case LAB-9 "missing /sys target dir" 'rmdir "$T/inner/sys"'
neg_case LAB-10 "missing /run target dir" 'rmdir "$T/inner/run"'
neg_case LAB-11 "missing dynamic loader/libc" 'rm -f "$T/inner/lib/ld-linux-aarch64.so.1" "$T/inner/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1" "$T/inner/lib/libc.so.6" "$T/inner/lib/aarch64-linux-gnu/libc.so.6"'
neg_case LAB-12 "missing matching /lib/modules/7.0.0-sm8150-panel" 'rm -rf "$T/inner/lib/modules/7.0.0-sm8150-panel"'
neg_case LAB-13 "missing /lib/firmware" 'rm -rf "$T/inner/lib/firmware"'
# Unreachable outer: point the wrapper at a block device that does not exist
# (its validated discovery must refuse and hand back).  The real OUTER loop is
# left intact for the remaining scenarios.
attach_fixture 2>/dev/null || true
run_wrapper LAB-14 "$T/tree-control" "$BASE_CMD debian.boot=1 debian.image=/var/lib/debian/debian-root.img debian.outer=/dev/loop99 debian.marker=lab-outer-missing" 30 "$T/log-LAB-14.txt"
if grep -q 'SENTINEL-ORIGINAL-INIT-REACHED' "$T/log-LAB-14.txt" && ! grep -qE 'switch_root /' "$T/log-LAB-14.txt"; then
	pass LAB-14 "unreachable outer device: refused switch_root, fell back"
else
	fail LAB-14 "unreachable outer device: NOT refused/fallen back"
fi
detach_all

# ---------------------------------------------------------------------------
note "7. LAB-15: repeated fallback leaves no state behind (requirement 5)"
attach_fixture
build_inner
rm -f "$T/outer/var/lib/debian/debian-root.img"    # image absent -> fallback
for i in 1 2; do
	run_wrapper "repeat$i" "$T/tree-control" "$BASE_CMD $MARK debian.marker=lab-repeat" 30 "$T/log-repeat$i.txt"
	grep -q 'SENTINEL-ORIGINAL-INIT-REACHED' "$T/log-repeat$i.txt" \
		&& pass "LAB-15.$i" "run $i fell back to the original /init" \
		|| fail "LAB-15.$i" "run $i did not fall back"
	leftovers "LAB-15.$i" || true
	detach_all
done

# ---------------------------------------------------------------------------
note "7b. RB-1..RB-8: rollback fault injection (owner requirement)"
# The corrected wrapper must (a) use the reverse order  reverse-outer-move ->
# umount Debian root -> detach inner loop -> umount outer -> detach outer loop ->
# restore API fs, (b) verify each step from ACTUAL state, (c) never clear a
# tracking flag after a failed step, and (d) exec the original /init ONLY after a
# verified cleanup; otherwise enter a bounded recovery state.
#
# Natural (no-hook) cases first: a complete cleanup must be verified and then the
# original /init reached; a failed cleanup must NOT exec /init.
losetup -P "$OUTER" "$T/userdata.img"
build_inner
rm -f "$T/outer/var/lib/debian/debian-root.img"
run_wrapper RB-7 "$T/tree-control" "$BASE_CMD $MARK debian.marker=rb-7" 40 "$T/log-RB-7.txt"
if grep -q 'rollback VERIFIED' "$T/log-RB-7.txt" && \
   grep -q 'SENTINEL-ORIGINAL-INIT-REACHED' "$T/log-RB-7.txt"; then
	pass RB-7 "complete cleanup: rollback VERIFIED from actual state, then original /init executed"
else
	fail RB-7 "complete cleanup: verified rollback + fallback not both observed"
fi
if grep -q 'ROLLBACK INCOMPLETE' "$T/log-RB-7.txt"; then
	fail RB-8 "a successful scenario reported an incomplete rollback"
elif grep -q 'SENTINEL-ORIGINAL-INIT-REACHED' "$T/log-RB-7.txt"; then
	pass RB-8 "original /init executed only after a verified rollback (no residual state)"
else
	fail RB-8 "original /init not executed after verified rollback"
fi
leftovers RB-clean || true
detach_all

# Fault-injection cases RB-1..RB-6 need one injected failure each.  The wrapper
# currently exposes no fault-injection hook, and a real EBUSY/detach failure
# cannot be induced deterministically from outside PID 1 without one.  They are
# reported NOT AVAILABLE with the exact contract storage-planner must provide.
for id in RB-1 RB-2 RB-3 RB-4 RB-5 RB-6; do
	R "$id" NA "requires a documented wrapper fault-injection hook (see plan §8.1a); no hook in the current implementation, so cleanup-failure branches cannot be forced deterministically"
done

# ---------------------------------------------------------------------------
note "8. cleanup and RESULT"
detach_all
release_owned
printf '\nLAB FAILURES: %d\n' "$FAILS" | tee -a "$LAB/wrapper-lab-summary.txt"
echo "results: $RESULTS"
exit 0
