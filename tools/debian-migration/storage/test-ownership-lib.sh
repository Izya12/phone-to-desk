#!/bin/sh
# =============================================================================
# test-ownership-lib.sh — UNIT TEST for lib-ownership.sh, no kernel resources.
#
# Runs WITHOUT privileges and WITHOUT touching loop devices or mounts: `losetup`,
# `mount`, `umount` and `mountpoint` are stubbed on PATH and keep their state in
# a temporary directory. Purpose: prove that the ownership logic itself is
# correct (allocation, recording, race abort, foreign-resource assertions,
# attribution rules, trap-based cleanup) before the real privileged matrix runs.
#
# Safe to run at any time, including while the rootfs build is active.
#
#   docker run --rm -v "HOST:/w" alpine:3.20 \
#       sh /w/tools/debian-migration/storage/test-ownership-lib.sh
# =============================================================================
set -u
HERE=$(dirname "$0")
W=${W:-/w}
T=$(mktemp -d /tmp/ownlib.XXXXXX)
STUB="$T/stub"
STATE="$T/state"
mkdir -p "$STUB" "$STATE"
: > "$STATE/loops"; : > "$STATE/mounts"
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL  $*"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# --- stubs (state files, no kernel objects) ---------------------------------
cat > "$STUB/losetup" <<'EOF'
#!/bin/sh
STATE="$STUB_STATE"
case "$1" in
-a)
	while IFS='|' read -r dev backing extra; do
		[ -n "$dev" ] || continue
		printf '%s: [0007]:1 (%s)\n' "$dev" "$backing"
	done < "$STATE/loops" | sort
	exit 0 ;;
--show)
	shift
	backing=""
	while [ $# -gt 0 ]; do
		case "$1" in
		-f) : ;;
		-P|-r) : ;;
		*) backing="$1" ;;
		esac
		shift
	done
	# race simulation: RACE_DEV forces a device that already exists
	if [ -n "${RACE_DEV:-}" ]; then echo "$RACE_DEV"; exit 0; fi
	n=3
	while grep -q "^/dev/loop$n|" "$STATE/loops"; do n=$((n + 1)); done
	printf '/dev/loop%s|%s\n' "$n" "$backing" >> "$STATE/loops"
	echo "/dev/loop$n"
	exit 0 ;;
-d)
	dev="$2"
	grep -v "^$dev|" "$STATE/loops" > "$STATE/loops.tmp"; mv "$STATE/loops.tmp" "$STATE/loops"
	exit 0 ;;
esac
exit 0
EOF
cat > "$STUB/mount" <<'EOF'
#!/bin/sh
src="" dst="" prev=""
for a in "$@"; do
	case "$a" in
	-t|-o) prev="$a" ;;
	*) case "$prev" in -t|-o) ;; *) [ -n "$dst" ] && src="$dst"; dst="$a" ;; esac ;;
	esac
done
echo "$dst" >> "$STUB_STATE/mounts"
exit 0
EOF
cat > "$STUB/umount" <<'EOF'
#!/bin/sh
grep -vx "$1" "$STUB_STATE/mounts" > "$STUB_STATE/mounts.tmp" || true
mv "$STUB_STATE/mounts.tmp" "$STUB_STATE/mounts"
exit 0
EOF
cat > "$STUB/mountpoint" <<'EOF'
#!/bin/sh
[ "$1" = "-q" ] && shift
grep -qx "$1" "$STUB_STATE/mounts"
EOF
chmod 755 "$STUB"/*
export STUB_STATE="$STATE"
PATH="$STUB:$PATH"; export PATH

. "$HERE/lib-ownership.sh" || { echo "cannot source lib-ownership.sh"; exit 90; }

# the library reads /proc/mounts for mount snapshots; in this unit test use the
# stub state instead (real /proc/mounts is irrelevant here)
snap_mounts() { sort "$STATE/mounts" 2>/dev/null; }

# --- U0: pre-existing FOREIGN resources -------------------------------------
printf '/dev/loop0|/var/tmp/foreign-a.img\n/dev/loop1|/var/tmp/foreign-b.img\n' > "$STATE/loops"
printf '/foreign/mnt\n' > "$STATE/mounts"
own_init "$T/scratch" "unit" >/dev/null || { echo "own_init failed"; exit 91; }
check "U0 run-start snapshot captured 2 foreign loops" '[ "$(count_lines "$OWN_PRE_LOOPS")" = 2 ]'

# --- U1: allocation is recorded and race-free -------------------------------
D1=$(alloc_loop "$T/scratch/userdata.img" -P)
check "U1 alloc_loop returned a device ($D1)" '[ -n "$D1" ]'
check "U1 allocation recorded in the owned list" 'grep -q "^$D1	" "$OWN_LOOPS"'
D2=$(alloc_loop "$T/scratch/inner.img")
check "U2 second allocation is a different device ($D2)" '[ "$D2" != "$D1" ]'
check "U2 both allocations owned" '[ "$(count_lines "$OWN_LOOPS")" = 2 ]'

# --- U3: race detection ------------------------------------------------------
RACE_DEV=/dev/loop0; export RACE_DEV
alloc_loop "$T/scratch/race.img" > "$T/race.out" 2> "$T/race.err"
RC=$?
RACE_DEV=""; export RACE_DEV
check "U3 race: alloc_loop refuses (rc=2) when handed a pre-existing device" '[ "$RC" = 2 ]'
check "U3 race: the pre-existing device was NOT detached" 'grep -q "^/dev/loop0|" "$STATE/loops"'
check "U3 race: nothing new was recorded as owned" '[ "$(count_lines "$OWN_LOOPS")" = 2 ]'

# --- U4: foreign assertions --------------------------------------------------
snap_loops > "$T/pre.loops"
snap_loops > "$T/post.loops"
foreign_state_unchanged "U4a" "$T/pre.loops" "$T/post.loops" loops >/dev/null 2>&1
check "U4a unchanged foreign loops pass the assertion" '[ $? -eq 0 ]'
grep -v "^/dev/loop0|" "$STATE/loops" > "$STATE/loops.tmp"; mv "$STATE/loops.tmp" "$STATE/loops"
snap_loops > "$T/post2.loops"
if foreign_state_unchanged "U4b" "$T/pre.loops" "$T/post2.loops" loops >/dev/null 2>&1; then
	bad "U4b a disappeared foreign loop must FAIL the assertion (it passed)"
else
	ok "U4b a disappeared foreign loop FAILS the assertion"
fi

# --- U5: attribution rules ---------------------------------------------------
printf '/dev/loop5|%s/scratch/leak.img\n' "$T" >> "$STATE/loops"        # (a) scratch
printf '/dev/loop6|%s\n' "$D1" >> "$STATE/loops"                        # (b) our device
printf '/dev/loop7|/outer/var/lib/debian/debian-root.img\n' >> "$STATE/loops"   # (c) wrapper path
printf '/dev/loop8|/var/tmp/someone-elses.img\n' >> "$STATE/loops"      # FOREIGN
reap_scratch_loops > "$T/reap.log" 2>&1
check "U5 attributable loop (a: scratch path) reaped" '! grep -q "^/dev/loop5|" "$STATE/loops"'
check "U5 attributable loop (b: our own device) reaped" '! grep -q "^/dev/loop6|" "$STATE/loops"'
check "U5 attributable loop (c: wrapper /outer path) reaped" '! grep -q "^/dev/loop7|" "$STATE/loops"'
check "U5 FOREIGN loop is reported but NOT reaped" 'grep -q "^/dev/loop8|" "$STATE/loops" && grep -q "FOREIGN (untouched)" "$T/reap.log"'

# --- U6: ownership attribution predicate ------------------------------------
check "U6 predicate accepts a scratch path"    'loop_is_attributable x "$T/scratch/f.img"'
check "U6 predicate accepts our own device"     'loop_is_attributable x "$D1"'
check "U6 predicate accepts the wrapper prefix" 'loop_is_attributable x /outer/var/lib/x.img'
check "U6 predicate rejects a foreign path"     '! loop_is_attributable x /var/tmp/other.img'

# --- U7: cleanup detaches only owned resources ------------------------------
printf '/dev/loop0|/var/tmp/foreign-a.img\n' >> "$STATE/loops"   # put the foreign back
printf '/foreign/mnt\n' >> "$STATE/mounts"
own_cleanup > "$T/cleanup.log" 2>&1
check "U7 owned loops detached" '! grep -q "^$D1|" "$STATE/loops" && ! grep -q "^$D2|" "$STATE/loops"'
check "U7 foreign loop survived cleanup" 'grep -q "^/dev/loop0|" "$STATE/loops"'
check "U7 foreign mount survived cleanup" 'grep -qx "/foreign/mnt" "$STATE/mounts"'
check "U7 no owned leaks remain" 'assert_no_owned_leaks >/dev/null 2>&1'

# --- U8: trap-based cleanup ------------------------------------------------
(
	. "$HERE/lib-ownership.sh"
	snap_mounts() { sort "$STATE/mounts" 2>/dev/null; }
	own_init "$T/scratch" "trap" >/dev/null
	own_trap_handlers
	D3=$(alloc_loop "$T/scratch/trap.img")
	echo "$D3" > "$T/trap.dev"
	# exit without an explicit cleanup: the EXIT trap must clean up
) >/dev/null 2>&1
D3=$(cat "$T/trap.dev" 2>/dev/null)
check "U8 EXIT trap detached the owned loop ($D3)" '[ -n "$D3" ] && ! grep -q "^$D3|" "$STATE/loops"'

# --- summary ----------------------------------------------------------------
echo
echo "ownership unit test: $PASS passed, $FAIL failed"
if [ "$FAIL" -eq 0 ]; then echo "OWNERSHIP LIBRARY: ALL PASS (no kernel resources used)"; exit 0; fi
exit 1
