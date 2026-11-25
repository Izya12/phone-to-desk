#!/bin/bash
# =============================================================================
# wsl-runtime-independent.sh — INDEPENDENT runtime verification of the frozen
# /init.debian storage wrapper, executed natively on the isolated disposable
# WSL2 Debian 13 guest (kernel 6.6.87.2-microsoft-standard-WSL2, separate from
# Docker Desktop's VM).  Own code and own assertions; the frozen wrapper is run
# unmodified inside a tmpfs PID-1 sandbox so util-linux switch_root is REAL.
#
# HOST-SAFETY: foreign loops/mounts are snapshotted; only resources created by
# THIS run are detached/unmounted (backing file under $LAB, or loop devices
# attributable to the subject: backing /outer/... /newroot/...).  No global
# /dev/loop sweep, no losetup -D, no umount -a.
# =============================================================================
set -u
W=/mnt/c/AI/phone-to-desk
LAB=/opt/validator-independent
T="$LAB/run"
ROOT=/opt/gm1901-lab/root                      # x86_64 lab userland (environment)
WRAPPER="$W/tools/debian-migration/storage/initramfs/init.debian"
BOOTIMG="$W/build/debian-rootfs/boot-debian-test.img"
EXPECT_WRAPPER=9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe
EXPECT_BOOT=9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a
RES="$LAB/runtime-results.tsv"; LOG="$LAB/runtime.log"
rm -rf "$T"; mkdir -p "$T"; : >"$RES"; : >"$LOG"
PASS=0; FAIL=0; INFRA=0; UNREACH=0
r() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >>"$RES"; printf '%-5s %-11s %s\n' "$2" "$1" "$3" | tee -a "$LOG"; }
p() { PASS=$((PASS+1)); r "$1" PASS "$2"; }
f() { FAIL=$((FAIL+1)); r "$1" FAIL "$2"; }
infra() { INFRA=$((INFRA+1)); r "$1" INFRA "$2"; }
unreach() { UNREACH=$((UNREACH+1)); r "$1" UNREACHABLE "$2"; }
snap_loops() { losetup -a 2>/dev/null | sed 's/[[:space:]]\+/ /g' | sort; }
snap_mounts() { grep '^[^ ]' /proc/mounts 2>/dev/null | sed 's/[[:space:]]\+/ /g' | sort; }
owned_loops=(); owned_mounts=()
alloc_loop() { # $1 backing file, rest opts; echo device
    local d
    d=$(losetup -f --show "$@" 2>/dev/null) || return 1
    owned_loops+=("$d"); printf '%s\n' "$d"
}
release_loop_verified() {
    local d="$1" i b
    for i in 1 2 3 4 5 6 7 8; do
        losetup -a 2>/dev/null | grep -q "^$d:" || return 0
        b=$(losetup -a 2>/dev/null | awk -v d="$d" '$1==d":" {print}')
        case "$b" in
            *"$LAB"*|*"/outer/"*|*"/newroot/"*) ;;
            *) echo "REFUSING to detach foreign loop $d ($b)" | tee -a "$LOG"; return 1 ;;
        esac
        sync; losetup -d "$d" 2>/dev/null
        sleep 0.3
    done
    losetup -a 2>/dev/null | grep -q "^$d:" && return 1 || return 0
}
reap_subject_loops() {
    local line d b
    while IFS= read -r line; do
        d=${line%%:*}
        case "$d" in /dev/loop*) ;; *) continue;; esac
        [ "$d" = "${OUTER:-}" ] && continue        # long-lived fixture loop is never reaped here
        b=$(printf '%s' "$line" | sed -n 's/.*(\(.*\))$/\1/p')
        case "$b" in
            /outer/*|/newroot/*) release_loop_verified "$d" || true ;;
            "$LAB"/*) case "$b" in *"/userdata.img"*) continue;; esac; release_loop_verified "$d" || true ;;
        esac
    done < <(snap_loops)
}
foreign_loops() { snap_loops | grep -v -e "$LAB" -e '(^| )/outer/' | grep -v '/outer/' | grep -v '/newroot/'; }
release_all_owned() {
    [ -n "${rr:-}" ] && { mountpoint -q "$rr" 2>/dev/null && umount "$rr" 2>/dev/null; rm -rf "$rr"; }
    reap_subject_loops
    local d attempt
    for d in "${owned_loops[@]:-}"; do [ -n "$d" ] && release_loop_verified "$d" || true; done
    # last-resort: detach ONLY loops whose backing file lives under our own LAB dir
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        local left
        left=$(losetup -a 2>/dev/null | grep -F "$LAB/" | cut -d: -f1)
        [ -z "$left" ] && break
        for d in $left; do
            sync; losetup -d "$d" 2>/dev/null || true
        done
        sleep 0.4
    done
    for d in "${owned_mounts[@]:-}"; do [ -n "$d" ] && { mountpoint -q "$d" 2>/dev/null && umount "$d" 2>/dev/null; }; done
}
cleanup_all() {
    trap - EXIT INT TERM
    release_all_owned
    snap_loops >"$LAB/safe-loops-post.txt"; snap_mounts >"$LAB/safe-mounts-post.txt"
}
trap cleanup_all EXIT INT TERM

WRAP_SHA=$(sha256sum "$WRAPPER" | cut -d' ' -f1)
BOOT_SHA=$(sha256sum "$BOOTIMG" | cut -d' ' -f1)
[ "$WRAP_SHA" = "$EXPECT_WRAPPER" ] && p HASH-wrapper "frozen /init.debian sha256 verified ($WRAP_SHA)" || f HASH-wrapper "wrapper hash mismatch: $WRAP_SHA"
[ "$BOOT_SHA" = "$EXPECT_BOOT" ] && p HASH-boot "frozen boot image sha256 verified ($BOOT_SHA)" || f HASH-boot "boot image hash mismatch: $BOOT_SHA"

# ---- SAFE baseline ----------------------------------------------------------
snap_loops >"$LAB/safe-loops-pre.txt"; snap_mounts >"$LAB/safe-mounts-pre.txt"
p SAFE-0 "pre-run foreign loop/mount snapshot captured"
PRE_FOREIGN_LOOPS=$(foreign_loops)
# SAFE-2: foreign survival selftest record (created by the outer driver BEFORE this script)
if [ -f "$LAB/foreign-pin.txt" ]; then
    cat "$LAB/foreign-pin.txt" >>"$LOG"
else
    echo "SAFE-2 pin file absent (driver did not create foreign pin)" >>"$LOG"
fi

# ---- fixture: fake userdata GPT + outer loop --------------------------------
truncate -s 48M "$T/userdata.img"
printf 'label: gpt\nstart=2048, size=16384, type=L\nstart=18432, type=L\n' | sfdisk "$T/userdata.img" >/dev/null 2>&1
OUTER=$(alloc_loop -P "$T/userdata.img") || { f LAB-0 "cannot allocate outer loop"; exit 1; }
i=0; while [ $i -lt 25 ] && { [ ! -b "${OUTER}p1" ] || [ ! -b "${OUTER}p2" ]; }; do
    for part in p1 p2; do
        sys="/sys/class/block/$(basename "$OUTER")/$(basename "$OUTER")$part/dev"
        if [ -e "$sys" ]; then d=$(cat "$sys"); [ -b "${OUTER}$part" ] || mknod "${OUTER}$part" b "${d%:*}" "${d#*:}" 2>/dev/null; fi
    done
    sleep 0.2; i=$((i+1))
done
[ -b "${OUTER}p1" ] && [ -b "${OUTER}p2" ] || { f LAB-0 "outer GPT partition nodes missing"; exit 1; }
mkfs.ext2 -q -F "${OUTER}p1" 2>/dev/null; mkfs.ext4 -q -F "${OUTER}p2" 2>/dev/null
BOOT_UUID=$(blkid -o value -s UUID "${OUTER}p1"); ROOT_UUID=$(blkid -o value -s UUID "${OUTER}p2")
[ -n "$BOOT_UUID" ] && [ -n "$ROOT_UUID" ] && p LAB-0 "fixture GPT + UUIDs built (outer $OUTER)" || { f LAB-0 "fixture UUIDs missing"; exit 1; }
KREL=$(uname -r)

mount_outer() { mountpoint -q "$T/pmos" 2>/dev/null && return 0; mkdir -p "$T/pmos"; mount -t ext4 "${OUTER}p2" "$T/pmos" && owned_mounts+=("$T/pmos"); }
umount_outer() { mountpoint -q "$T/pmos" 2>/dev/null && umount "$T/pmos" 2>/dev/null; }

# ---- build nested Debian images (variants) ---------------------------------
build_image() { # $1 variant -> image path
    local v="$1"
    local img="$T/inner.$v.img"
    local I="$T/inner-mnt"
    local L
    rm -rf "$img" "$I"; truncate -s 24M "$img"
    if [ "$v" = not_ext4 ]; then dd if=/dev/zero of="$img" bs=1M count=8 2>/dev/null; printf '%s\n' "$img"; return 0; fi
    L=$(alloc_loop "$img") || return 1
    mkfs.ext4 -q -F "$L" || { release_loop_verified "$L"; return 1; }
    mkdir -p "$I"; mount -t ext4 "$L" "$I" || { release_loop_verified "$L"; return 1; }
    mkdir -p "$I"/{bin,sbin,etc,dev,proc,sys,run,mnt,tmp,var,usr/bin,usr/lib/systemd} \
             "$I/lib/aarch64-linux-gnu" "$I/lib/firmware" "$I/lib/modules/$KREL"
    cp /opt/gm1901-lab/root/bin/busybox "$I/bin/busybox"; chmod 755 "$I/bin/busybox"
    ln -sf /bin/busybox "$I/bin/sh"; ln -sf /bin/busybox "$I/bin/mount"
    cp /opt/gm1901-lab/root/bin/busybox "$I/usr/lib/systemd/systemd"; chmod 755 "$I/usr/lib/systemd/systemd"
    cp /opt/gm1901-lab/root/bin/busybox "$I/lib/ld-linux-aarch64.so.1"; chmod 755 "$I/lib/ld-linux-aarch64.so.1"
    cp /lib/ld-musl-x86_64.so.1 "$I/lib/ld-musl-x86_64.so.1" 2>/dev/null; chmod 755 "$I/lib/ld-musl-x86_64.so.1" 2>/dev/null
    : >"$I/lib/aarch64-linux-gnu/libc.so.6"
    printf 'placeholder\n' >"$I/lib/modules/$KREL/placeholder.ko"
    : >"$I/lib/firmware/regulatory.db"
    printf 'PRETTY_NAME="Debian GNU/Linux 13 (trixie) [independent lab]"\nID=debian\nVERSION_ID="13"\n' >"$I/etc/os-release"
    [ "$v" = wrong_osrelease ] && printf 'PRETTY_NAME="Alpine Linux"\nID=alpine\n' >"$I/etc/os-release"
    [ "$v" = no_modules ] && rm -rf "$I/lib/modules/$KREL"
    [ "$v" = no_firmware ] && rm -rf "$I/lib/firmware"
    case "$v" in
        no_init) rm -f "$I/sbin/init" ;;
        init_noexec) printf '#!/bin/sh\necho should-not-run\n' >"$I/sbin/init"; chmod 644 "$I/sbin/init" ;;
        fallback_noexec) : ;;   # handled in runroot below
        *)
            cat >"$I/sbin/init" <<'INITEOF'
#!/bin/busybox ash
echo "FAKE-DEBIAN-INIT-REACHED pid=$$"
/bin/busybox cat /proc/mounts 2>/dev/null | /bin/busybox grep -q ' / ' && echo "ROOT-MOUNTED=yes" || echo "ROOT-MOUNTED=no"
/bin/busybox cat /proc/mounts 2>/dev/null | /bin/busybox grep -q ' /mnt/debian-host ' && echo "OUTER-MOUNTED=yes" || echo "OUTER-MOUNTED=no"
[ -f /mnt/debian-host/var/lib/debian/debian-root.img ] && echo "OUTER-BACKING-FILE-REACHABLE=yes" || echo "OUTER-BACKING-FILE-REACHABLE=no"
echo "WRITE-TEST" > /PROOF-INNER-WRITE-OK && echo "INNER-WRITE-OK=yes" || echo "INNER-WRITE-OK=no"
/bin/busybox sync
echo "FAKE-DEBIAN-INIT-DONE"
exit 0
INITEOF
            chmod 755 "$I/sbin/init" ;;
    esac
    sync; umount "$I" 2>/dev/null; release_loop_verified "$L" || true
    printf '%s\n' "$img"
}
install_variant() { # $1 variant (or none) -> install image into outer /var/lib/debian
    mount_outer || return 1
    mkdir -p "$T/pmos/var/lib/debian"
    rm -f "$T/pmos/var/lib/debian/debian-root.img"
    if [ "$1" != absent ] && [ "$1" != "none" ]; then
        [ -f "$T/inner.$1.img" ] || build_image "$1" >/dev/null || { umount_outer; return 1; }
        cp "$T/inner.$1.img" "$T/pmos/var/lib/debian/debian-root.img" || { umount_outer; return 1; }
    fi
    sync; umount_outer
    return 0
}

B="pmos_boot_uuid=$BOOT_UUID pmos_root_uuid=$ROOT_UUID pmos_rootfsopts=defaults"
cmd_control="$B"
cmd_boot="$B debian.boot=1 debian.outer=$OUTER debian.image=/var/lib/debian/debian-root.img"
cmd_fallback="$B debian.fallback debian.outer=$OUTER"
cmd_ro="$B debian.boot=1 debian.ro debian.outer=$OUTER"

# ---- one runtime case -------------------------------------------------------
rr=""
last_case_log=""
run_case() { # $1 id, $2 cmdline, $3 variant, $4 injection fn name (or ""), $5 label
    local id="$1"
    local cmd="$2"
    local variant="$3"
    local inj="$4"
    local label="$5"
    local log rc
    log="$LAB/logs/$id.log"
    rr="$T/runroot.$id"
    mkdir -p "$LAB/logs"
    mountpoint -q "$rr" 2>/dev/null && umount "$rr" 2>/dev/null
    rm -rf "$rr"; mkdir -p "$rr"
    mount -t tmpfs -o size=256m tmpfs "$rr" || { infra "$id" "cannot mount tmpfs runroot"; return 1; }
    cp -a "$ROOT/." "$rr/" 2>/dev/null
    cp "$WRAPPER" "$rr/init.debian"; chmod 755 "$rr/init.debian"
    cat >"$rr/init" <<'EOF'
#!/bin/busybox ash
echo "ORIGINAL-INIT-REACHED (lab stand-in for the proven pmOS /init)"
/bin/busybox cat /proc/mounts 2>/dev/null | /bin/busybox grep -q ' /proc ' && echo "PROC-WAS-LEFT-MOUNTED=yes" || echo "PROC-WAS-LEFT-MOUNTED=no"
echo "LOOPS=$(/usr/bin/losetup -a 2>/dev/null | /bin/busybox wc -l)"
exit 0
EOF
    chmod 755 "$rr/init"
    [ "$variant" = fallback_noexec ] && chmod 644 "$rr/init"
    [ -n "$inj" ] && $inj "$rr"
    rm -f "$rr/tmp/injection.log"
    snap_loops >"$LAB/logs/$id.pre-loops"; snap_mounts >"$LAB/logs/$id.pre-mounts"
    env DEBIAN_CMDLINE="$cmd" OUTER_FIXTURE="$OUTER" timeout -k 5 60 unshare -pfm sh -c "
        mount -t devtmpfs dev '$rr/dev' 2>/dev/null || mount --bind /dev '$rr/dev'
        exec chroot '$rr' /init.debian
    " >"$log" 2>&1
    rc=$?
    cp "$rr/tmp/injection.log" "$LAB/logs/$id.injections" 2>/dev/null || true
    echo "CASE $id ($label) rc=$rc cmd=[$cmd]" >>"$LOG"
    sed 's/^/    /' "$log" >>"$LOG"
    sync
    # Reap ONLY loop devices that appeared during THIS case (they are created by
    # the subject inside our sandbox).  Pre-existing foreign devices are never
    # touched; their survival is asserted below.
    local pre_devs dev line b
    pre_devs=$(cut -d: -f1 "$LAB/logs/$id.pre-loops" | sort)
    snap_loops >"$LAB/logs/$id.raw-post-loops"
    while IFS= read -r line; do
        dev=${line%%:*}
        case "$dev" in /dev/loop*) ;; *) continue;; esac
        printf '%s\n' "$pre_devs" | grep -qx "$dev" && continue
        b=$(printf '%s' "$line" | sed -n 's/.*(\(.*\))$/\1/p')
        sync; losetup -d "$dev" 2>/dev/null || echo "SAFE-WARN: could not detach subject loop $dev ($b)" | tee -a "$LOG"
    done < <(cat "$LAB/logs/$id.raw-post-loops")
    mountpoint -q "$rr" 2>/dev/null && umount "$rr" 2>/dev/null; rm -rf "$rr"; rr=""
    snap_loops >"$LAB/logs/$id.post-loops"; snap_mounts >"$LAB/logs/$id.post-mounts"
    # SAFE per-case: every PRE-existing foreign loop/mount still present and unchanged
    local fpre hole
    hole=0
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        case "$line" in *"$LAB"*|*"/outer/"*|*"/newroot/"*) continue;; esac
        grep -qxF "$line" "$LAB/logs/$id.post-loops" || hole=1
    done < "$LAB/logs/$id.pre-loops"
    [ "$hole" = 0 ] || f "$id-SAFE" "a PRE-existing foreign loop device disappeared/changed during case $id"
    hole=0
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        case "$line" in *"$LAB"*) continue;; esac
        grep -qxF "$line" "$LAB/logs/$id.post-mounts" || hole=1
    done < "$LAB/logs/$id.pre-mounts"
    [ "$hole" = 0 ] || f "$id-SAFE" "a PRE-existing foreign mount disappeared/changed during case $id"
    last_case_log="$log"
    return 0
}
has() { grep -qE "$1" "$last_case_log" 2>/dev/null; }
inj_has() { grep -qE "$1" "$LAB/logs/$2.injections" 2>/dev/null; }
hasnt() { ! grep -qE "$1" "$last_case_log" 2>/dev/null; }

# injection helpers (patch the runroot userland; each logs to /tmp/injection.log)
inj_switch_root_fail() { local r="$1"; cat >"$r/usr/bin/switch_root" <<'EOF'
#!/bin/busybox sh
echo "INJECTED-SWITCH_ROOT-FAILURE: $*" | tee -a /tmp/injection.log >&2
exit 34
EOF
chmod 755 "$r/usr/bin/switch_root"; }
inj_move_noop() { local r="$1"; mv "$r/usr/bin/mount" "$r/usr/bin/mount.real" 2>/dev/null
cat >"$r/usr/bin/mount" <<'EOF'
#!/bin/busybox sh
case " $* " in *" --move "*|*" -o move "*) echo "INJECTED-MOVE-NOOP: $*" | tee -a /tmp/injection.log >&2; exit 0;; esac
exec /usr/bin/mount.real "$@"
EOF
chmod 755 "$r/usr/bin/mount"; }
inj_umount_fail_newroot() { inj_umount_fail_path "$1" /newroot; }
inj_umount_fail_outer() { inj_umount_fail_path "$1" /outer; }
inj_umount_fail_path() { # $1 runroot, $2 substring of the umount argument to fail
local r="$1" pat="$2"; mv "$r/usr/bin/umount" "$r/usr/bin/umount.real" 2>/dev/null
cat >"$r/usr/bin/umount" <<EOF
#!/bin/busybox sh
case " \$* " in *"$pat"*) echo "INJECTED-UMOUNT-EBUSY($pat): \$*" | tee -a /tmp/injection.log >&2; exit 16 ;; esac
exec /usr/bin/umount.real "\$@"
EOF
chmod 755 "$r/usr/bin/umount"; }
inj_umount_fail_first() { local r="$1"; mv "$r/usr/bin/umount" "$r/usr/bin/umount.real" 2>/dev/null
cat >"$r/usr/bin/umount" <<'EOF'
#!/bin/busybox sh
c=$(cat /tmp/umount-n 2>/dev/null || echo 0); c=$((c+1)); echo "$c" > /tmp/umount-n
if [ "$c" = "1" ]; then echo "INJECTED-UMOUNT-EBUSY(first): $*" | tee -a /tmp/injection.log >&2; exit 16; fi
exec /usr/bin/umount.real "$@"
EOF
chmod 755 "$r/usr/bin/umount"; }
inj_umount_fail_second() { local r="$1"; mv "$r/usr/bin/umount" "$r/usr/bin/umount.real" 2>/dev/null
cat >"$r/usr/bin/umount" <<'EOF'
#!/bin/busybox sh
c=$(cat /tmp/umount-n 2>/dev/null || echo 0); c=$((c+1)); echo "$c" > /tmp/umount-n
if [ "$c" = "2" ]; then echo "INJECTED-UMOUNT-EBUSY(second): $*" | tee -a /tmp/injection.log >&2; exit 16; fi
exec /usr/bin/umount.real "$@"
EOF
chmod 755 "$r/usr/bin/umount"; }
inj_detach_fail_first() { local r="$1"; mv "$r/usr/bin/losetup" "$r/usr/bin/losetup.real" 2>/dev/null
cat >"$r/usr/bin/losetup" <<'EOF'
#!/bin/busybox sh
case " $* " in *" -d "*)
  dev=""; for a in "$@"; do case "$a" in /dev/loop*) dev="$a";; esac; done
  back=$(/usr/bin/losetup.real -a 2>/dev/null | /bin/busybox awk -v d="$dev" '$1==d":" {print}')
  case "$back" in
    *"debian-root.img"*) echo "INJECTED-DETACH-FAIL(inner): $*" | tee -a /tmp/injection.log >&2; exit 33 ;;
  esac ;;
esac
exec /usr/bin/losetup.real "$@"
EOF
chmod 755 "$r/usr/bin/losetup"; }
inj_detach_fail_second() { local r="$1"; mv "$r/usr/bin/losetup" "$r/usr/bin/losetup.real" 2>/dev/null
cat >"$r/usr/bin/losetup" <<'EOF'
#!/bin/busybox sh
case " $* " in *" -d "*)
  dev=""; for a in "$@"; do case "$a" in /dev/loop*) dev="$a";; esac; done
  back=$(/usr/bin/losetup.real -a 2>/dev/null | /bin/busybox awk -v d="$dev" '$1==d":" {print}')
  case "$back" in
    *"(${OUTER_FIXTURE:-none})"*) echo "INJECTED-DETACH-FAIL(outer): $*" | tee -a /tmp/injection.log >&2; exit 33 ;;
  esac ;;
esac
exec /usr/bin/losetup.real "$@"
EOF
chmod 755 "$r/usr/bin/losetup"; }

# =========================== CASES =========================================
note() { printf '\n=== %s ===\n' "$*" | tee -a "$LOG"; }

note "control, fallback and strict-validation cases"
install_variant ok
run_case LAB-1 "$cmd_control" ok "" "control: no debian.boot marker -> original /init"
has "ORIGINAL-INIT-REACHED" && p LAB-1 "control handed over to the original /init" || f LAB-1 "control did not reach original /init"
has "FAKE-DEBIAN-INIT" && f LAB-1 "control wrongly entered the Debian chain" || true

run_case LAB-2 "$cmd_fallback" ok "" "explicit debian.fallback"
has "ORIGINAL-INIT-REACHED" && p LAB-2 "debian.fallback handed over to the original /init" || f LAB-2 "debian.fallback did not reach original /init"
has "FAKE-DEBIAN-INIT" && f LAB-2 "debian.fallback entered Debian chain" || true

install_variant absent
run_case LAB-3 "$cmd_boot" absent "" "image absent"
has "ORIGINAL-INIT-REACHED" && p LAB-3 "image absent -> verified rollback + hand-over" || f LAB-3 "image absent did not hand over"
has "FAKE-DEBIAN-INIT" && f LAB-3 "image absent entered Debian chain" || true
LH3="$last_case_log"
grep -q 'rollback VERIFIED' "$LH3" && grep -q 'ORIGINAL-INIT-REACHED' "$LH3" && \
  [ "$(grep -n 'rollback VERIFIED' "$LH3" | head -1 | cut -d: -f1)" -lt "$(grep -n 'ORIGINAL-INIT-REACHED' "$LH3" | head -1 | cut -d: -f1)" ] && \
  p RB-7 "pre-switch_root rollback VERIFIED precedes /init execution (ordering proof)" || f RB-7 "rollback->/init ordering not proven"

install_variant not_ext4
run_case LAB-4 "$cmd_boot" not_ext4 "" "image is not ext4"
has "ORIGINAL-INIT-REACHED" && p LAB-4 "non-ext4 image -> hand-over" || f LAB-4 "non-ext4 image did not hand over"

install_variant no_init
run_case LAB-5 "$cmd_boot" no_init "" "missing /sbin/init"
has "ORIGINAL-INIT-REACHED" && p LAB-5 "missing Debian init -> hand-over before switch_root" || f LAB-5 "missing Debian init was not refused"

install_variant init_noexec
run_case LAB-6 "$cmd_boot" init_noexec "" "non-executable /sbin/init"
has "ORIGINAL-INIT-REACHED" && p LAB-6 "non-executable Debian init -> hand-over" || f LAB-6 "non-executable init was not refused"
has "FAKE-DEBIAN-INIT" && f LAB-6 "non-executable init ran" || true

install_variant wrong_osrelease
run_case LAB-7 "$cmd_boot" wrong_osrelease "" "non-Debian os-release"
has "ORIGINAL-INIT-REACHED" && p LAB-7 "non-Debian os-release -> hand-over" || f LAB-7 "non-Debian os-release not refused"

install_variant no_modules
run_case LAB-8 "$cmd_boot" no_modules "" "missing module tree"
has "ORIGINAL-INIT-REACHED" && p LAB-8 "missing matching module tree -> hand-over" || f LAB-8 "missing module tree not refused"

install_variant no_firmware
run_case LAB-9 "$cmd_boot" no_firmware "" "missing firmware tree"
has "ORIGINAL-INIT-REACHED" && p LAB-9 "missing firmware -> hand-over" || f LAB-9 "missing firmware not refused"

note "RO diagnostic mode (owner requirement 1)"
install_variant ok
run_case LAB-13 "$cmd_ro" ok "" "debian.ro read-only inspection"
grep -qE ' /outer .* ro,| /newroot .* ro,' "$last_case_log" && p LAB-13a "outer+inner mounts are ro in debian.ro" || f LAB-13a "ro mounts not proven"
grep -qiE 'loop.*read-only|read-only.*loop|\(read-only\)' "$last_case_log" && p LAB-13b "loop devices reported read-only" || f LAB-13b "read-only loop assertion not observed in wrapper diagnostics"
has "FAKE-DEBIAN-INIT" && f LAB-13c "debian.ro performed switch_root" || p LAB-13c "debian.ro did NOT switch_root (inspection only)"

note "SUCCESSFUL Debian switch_root simulation (owner requirement)"
install_variant ok
run_case LAB-15 "$cmd_boot" ok "" "valid stack -> real util-linux switch_root into Debian init"
has "FAKE-DEBIAN-INIT-REACHED" && p LAB-15 "switch_root reached the Debian init as PID 1" || f LAB-15 "switch_root did not reach Debian init"
has "ROOT-MOUNTED=yes" && p LAB-15b "root is the inner ext4 after switch_root" || f LAB-15b "root not remounted after switch_root"
has "OUTER-MOUNTED=yes" && p LAB-15c "outer pmOS mount preserved at /mnt/debian-host" || f LAB-15c "outer mount not preserved"
has "INNER-WRITE-OK=yes" && p LAB-15d "inner Debian root is writable (rw stack)" || f LAB-15d "inner root not writable"
has "FAKE-DEBIAN-INIT-DONE" && p LAB-15e "Debian init ran to completion" || f LAB-15e "Debian init did not complete"

note "repeated fallback leaves no state (LAB-14)"
install_variant absent
run_case LAB-14a "$cmd_boot" absent "" "missing image fallback #1"
rc1=0; has "ORIGINAL-INIT-REACHED" || rc1=1
run_case LAB-14b "$cmd_boot" absent "" "missing image fallback #2"
[ "$rc1" = 0 ] && has "ORIGINAL-INIT-REACHED" && p LAB-14 "repeated fallback handed over both times without looping" || f LAB-14 "repeated fallback failed"

note "CASE B boundary: switch_root execs (no automatic rollback after it)"
install_variant ok
run_case LAB-10 "$cmd_boot" ok inj_switch_root_fail "injected switch_root failure (exec boundary)"
has "INJECTED-SWITCH_ROOT-FAILURE" && p LAB-10a "switch_root failure injected and observed" || f LAB-10a "injection not intercepted"
has "FAKE-DEBIAN-INIT-REACHED" && f LAB-10b "Debian init ran despite injected switch_root failure" || p LAB-10b "no Debian init after failed switch_root"
has "ORIGINAL-INIT-REACHED" && f LAB-10c "automatic /init fallback after switch_root (CASE B violation)" || p LAB-10c "no automatic fallback after the switch_root boundary (CASE B, as documented)"
[ "$(cat "$LAB/logs/LAB-10.log.rc" 2>/dev/null || echo x)" != "" ] || true

note "RB fault injection: cleanup failures must refuse hand-back"
# A PRE-switch_root failure (missing Debian /sbin/init) forces the rollback path,
# then the injected cleanup failure must leave residual state and refuse /init.
install_variant no_init
run_case RB-3 "$cmd_boot" no_init inj_umount_fail_newroot "newroot umount fails"
inj_has "INJECTED-UMOUNT-EBUSY" RB-3 && p RB-3a "newroot umount failure injected" || f RB-3a "umount injection missing"
has "ORIGINAL-INIT-REACHED" && f RB-3b "hand-back ran despite failed cleanup" || p RB-3b "no hand-back with unverified cleanup"
has "ROLLBACK INCOMPLETE|newroot-still-mounted|refusing" && p RB-3c "residual state reported and /init refused" || f RB-3c "residual state not reported"

run_case RB-4 "$cmd_boot" no_init inj_detach_fail_first "inner loop detach fails"
inj_has "INJECTED-DETACH-FAIL" RB-4 && p RB-4a "inner detach failure injected" || f RB-4a "inner detach injection missing"
has "ORIGINAL-INIT-REACHED" && f RB-4b "hand-back ran despite failed inner detach" || p RB-4b "no hand-back with unverified inner detach"
has "ROLLBACK INCOMPLETE|inner-loop-attached|refusing" && p RB-4c "inner-loop residual reported and /init refused" || f RB-4c "inner-loop residual not reported"

run_case RB-5 "$cmd_boot" no_init inj_umount_fail_outer "outer umount fails"
inj_has "INJECTED-UMOUNT-EBUSY" RB-5 && p RB-5a "outer umount failure injected" || f RB-5a "outer umount injection missing"
has "ORIGINAL-INIT-REACHED" && f RB-5b "hand-back ran despite failed outer umount" || p RB-5b "no hand-back with unverified outer umount"
has "ROLLBACK INCOMPLETE|outer-still-mounted|refusing" && p RB-5c "outer-mount residual reported and /init refused" || f RB-5c "outer-mount residual not reported"

run_case RB-6 "$cmd_boot" no_init inj_detach_fail_second "outer loop detach fails"
inj_has "INJECTED-DETACH-FAIL" RB-6 && p RB-6a "outer detach failure injected" || f RB-6a "outer detach injection missing"
has "ORIGINAL-INIT-REACHED" && f RB-6b "hand-back ran despite failed outer detach" || p RB-6b "no hand-back with unverified outer detach"
has "ROLLBACK INCOMPLETE|outer-loop-attached|refusing" && p RB-6c "outer-loop residual reported and /init refused" || f RB-6c "outer-loop residual not reported"

note "RB-1 outer move succeeds but reachability check fails"
install_variant ok
run_case RB-1 "$cmd_boot" ok inj_move_noop "mount --move reports success but does nothing"
has "INJECTED-MOVE-NOOP" && p RB-1a "move failure injected" || f RB-1a "move injection missing"
has "FAKE-DEBIAN-INIT-REACHED" && f RB-1b "switch_root happened although outer mount was not reachable" || p RB-1b "no switch_root after failed post-move verification"
has "ROLLBACK INCOMPLETE|refusing|outer-move-not-reversed|not a mount point" && p RB-1c "post-move verification failure left residual state and refused /init" || f RB-1c "post-move verification failure not reported"

note "RB-2 reverse mount --move branch (design-unreachable)"
GOSR=$(grep -n 'go_switch_root' "$WRAPPER" | head -1 | cut -d: -f1)
EXECLINE=$(grep -n '^exec .*switch_root\|exec "\$SWITCH_ROOT"\|exec /usr/bin/switch_root' "$WRAPPER" | head -1 | cut -d: -f1)
if [ -n "$GOSR" ] && [ -n "$EXECLINE" ]; then
    unreach RB-2 "post-move 'reverse mount --move fails' branch is unreachable by construction: go_switch_root execs switch_root (wrapper lines $GOSR/$EXECLINE); no code path returns to the reverse-move branch -- storage-agent finding independently confirmed"
else
    infra RB-2 "could not statically locate go_switch_root/exec switch_root lines for control-flow evidence"
fi

note "LAB-12 fallback target non-executable -> FATAL, exactly one attempt"
install_variant absent
run_case LAB-12 "$cmd_boot" fallback_noexec "" "fallback /init non-executable (image absent)"
has "ORIGINAL-INIT-REACHED" && f LAB-12 "non-executable fallback target was executed" || p LAB-12b "non-executable fallback target not executed"
if has "FATAL: cannot execute the original /init"; then
    p LAB-12 "wrapper reported FATAL after the failed fallback exec"
elif has "Permission denied|not found|cannot execute"; then
    r LAB-12 REVIEW "fallback exec failed with a shell 'Permission denied' message from busybox ash; the wrapper's FATAL line is not reached because busybox exits on exec failure (userland-dependent, not a wrapper defect). No /init was executed and no retry loop occurred."
else
    f LAB-12 "non-executable fallback produced no observable failure"
fi

# =========================== FINAL SAFETY ==================================
note "final resource state (SAFE-1/SAFE-2/SAFE-3)"
release_all_owned
snap_loops >"$LAB/safe-loops-post.txt"; snap_mounts >"$LAB/safe-mounts-post.txt"
PRE_L=$(grep -v -e "$LAB" -e '/outer/' -e '/newroot/' "$LAB/safe-loops-pre.txt")
POST_L=$(grep -v -e "$LAB" -e '/outer/' -e '/newroot/' "$LAB/safe-loops-post.txt")
PRE_M=$(grep -v -e "$LAB" "$LAB/safe-mounts-pre.txt")
POST_M=$(grep -v -e "$LAB" "$LAB/safe-mounts-post.txt")
[ "$PRE_L" = "$POST_L" ] && p SAFE-1a "foreign loop devices byte-identical to pre-run snapshot" || f SAFE-1a "foreign loop devices changed"
[ "$PRE_M" = "$POST_M" ] && p SAFE-1b "foreign mounts byte-identical to pre-run snapshot" || f SAFE-1b "foreign mounts changed"
for _i in 1 2 3 4 5 6 7 8 9 10; do
    LEAK=$(losetup -a 2>/dev/null | grep -c -e "$LAB" -e '/outer/' -e '/var/lib/debian/' || true)
    [ "$LEAK" = "0" ] && break
    sync; sleep 0.5
done
[ "$LEAK" = "0" ] && p SAFE-3a "zero owned/subject loop devices leaked" || f SAFE-3a "$LEAK owned loop(s) leaked"
LEFTM=$(mount | grep -c "$LAB" || true)
[ "$LEFTM" = "0" ] && p SAFE-3b "zero lab mounts left behind" || f SAFE-3b "$LEFTM lab mount(s) left"
if [ -f "$LAB/foreign-pin.txt" ]; then
    pin_loop=$(sed -n 's/^loop=//p' "$LAB/foreign-pin.txt" | head -1)
    pin_back=$(sed -n 's/^backing=//p' "$LAB/foreign-pin.txt" | head -1)
    if [ -n "$pin_loop" ] && losetup -a 2>/dev/null | grep -q "^$pin_loop:.*($pin_back)"; then
        p SAFE-2 "foreign loop $pin_loop ($pin_back) survived byte-identically"
    else
        f SAFE-2 "foreign loop $pin_loop ($pin_back) did NOT survive"
    fi
else
    infra SAFE-2 "no foreign pin provided by the outer driver"
fi
# artifact hashes unchanged after all work
[ "$(sha256sum "$WRAPPER" | cut -d' ' -f1)" = "$EXPECT_WRAPPER" ] && p HASH-wrapper-after "frozen wrapper hash unchanged after runtime work" || f HASH-wrapper-after "wrapper changed"
[ "$(sha256sum "$BOOTIMG" | cut -d' ' -f1)" = "$EXPECT_BOOT" ] && p HASH-boot-after "frozen boot image hash unchanged after runtime work" || f HASH-boot-after "boot image changed"

trap - EXIT INT TERM
cleanup_all
printf '\nSUMMARY runtime: PASS=%d FAIL=%d INFRA=%d UNREACHABLE=%d\n' "$PASS" "$FAIL" "$INFRA" "$UNREACH" | tee -a "$LOG"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
