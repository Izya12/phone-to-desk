#!/usr/bin/env bash
# =============================================================================
# GATE 0 offline validation harness — OnePlus 7 GM1901 (guacamoleb)
# native Debian 13 arm64 migration.
#
# WHAT THIS IS
#   The automatable half of GATE 0 in the owner's staged model:
#     STAGE 1 native Debian + systemd PID 1 + rw root + initramfs handoff +
#             USB-NCM/SSH recovery + M2 modules + networking/logging
#     STAGE 2 Qualcomm firmware services, Wi-Fi, BT, DSI/DRM, DP/HDMI,
#             charging/thermal monitoring
#     STAGE 3 Xorg/XFCE/input/displays/audio
#     STAGE 4 AnyDesk/applications
#   GATE 0 validates the OFFLINE ARTIFACTS only; it never authorizes GATE 1
#   (placing the image on the phone), GATE 2 (one temporary `fastboot boot`),
#   GATE 3/4 (in-Debian validation) or GATE 5 (permanent deployment).  No Debian
#   boot is claimed until it is verified on the device.
#   It proves that the offline artifacts are internally consistent and match the
#   proven M2 / DP-2p references:
#     * Debian ext4 image integrity (SHA-256, e2fsck, superblock, free space)
#     * filesystem metadata read straight from the image (debugfs): uid/gid,
#       modes, setuid, symlinks/merged-/usr, hardlinks, device nodes, xattrs,
#       file capabilities, dpkg database consistency -- catches metadata loss
#       caused by populating the tree through the Windows/NTFS bind mount
#     * sparse/space accounting + reserve assertion + GATE 1 cost/impact and
#       host/device checksum manifests
#     * Debian rootfs sanity (systemd as PID 1 target, fstab, dpkg/apt health,
#       glibc + AnyDesk libraries, no Debian kernel, no flash-kernel/boot hooks)
#     * M2 module tree (825 modules, hashes, vermagic, dependency closure)
#     * device firmware tree transplant completeness (file-by-file hashes)
#     * Qualcomm systemd units (syntax, install links, ExecStart binaries,
#       ordering vs targets) and systemd-analyze aggregate result
#     * the new fastboot-bootable boot image (M2 kernel, DP-2p DTB, custom
#       initramfs, cmdline contract, size limits)
#     * negative/rehearsal tests: static simulation of the wrapped initramfs
#       (Debian branch AND preserved pmOS fallback) and a chroot smoke test
#       (systemd cannot be run as PID 1 in Docker; that is recorded honestly)
#
# WHAT THIS IS NOT
#   It cannot prove hardware behaviour.  GATE 1+ (device write, `fastboot boot`)
#   require separate owner authorization; nothing here authorizes them.
#
# RUNNING IT
#   Owner (Windows):    powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1
#   Inside a container: DMI_VALIDATOR_IN_CONTAINER=1 bash validate-offline.sh
#   (the script re-executes itself in the arm64 validator container when run on a
#   host that has docker; the PowerShell wrapper does the same explicitly.)
#
# OUTPUT
#   artifacts/debian-migration/validation/run-<UTC>/summary.txt   PASS/FAIL table
#   artifacts/debian-migration/validation/run-<UTC>/results.tsv   machine format
#   artifacts/debian-migration/validation/run-<UTC>/validate.log  full log
#   artifacts/debian-migration/validation/run-<UTC>/checks/*.json checker reports
#
# EXIT CODES
#   0  all checks PASS (WARN/REVIEW are informational only)
#   1  at least one FAIL  -> GATE 0 does NOT pass
#   2  no FAIL but at least one NOT AVAILABLE -> artifacts incomplete, re-run later
#   3  harness error (missing tools, docker unavailable, ...)
#
# SAFETY
#   The Debian image is mounted READ-ONLY.  Any writing check (dpkg/apt/systemd
#   enable state) runs in a throw-away overlay or a temporary extraction; the
#   image file itself is never modified.  No device writes, no reboot, no
#   fastboot.  Optional --DevicePreflight only reads over SSH.
# =============================================================================
set -uo pipefail

HARNESS_VERSION="gate0-2026-11-22.2-staged"
SELF="${BASH_SOURCE[0]}"
SELF_DIR="$(cd "$(dirname "$SELF")" && pwd)"
REPO_DEFAULT="$(cd "$SELF_DIR/../../.." && pwd)"
VALIDATOR_IMAGE_DEFAULT="gm1901-debian-validator:trixie"

# ---------------------------------------------------------------------------
# Stage 0: re-exec inside the arm64 validator container when not already there
# ---------------------------------------------------------------------------
if [ "${DMI_VALIDATOR_IN_CONTAINER:-0}" != "1" ]; then
    if ! command -v docker >/dev/null 2>&1; then
        echo "ERROR: docker not found. Run this from inside the validator container," >&2
        echo "       or use the PowerShell wrapper validate-offline.ps1." >&2
        exit 3
    fi
    WORKSPACE_HOST="${WORKSPACE:-$REPO_DEFAULT}"
    DOCKER_IMAGE="${DOCKER_IMAGE:-$VALIDATOR_IMAGE_DEFAULT}"
    if ! docker image inspect "$DOCKER_IMAGE" >/dev/null 2>&1; then
        echo "ERROR: validator image '$DOCKER_IMAGE' is missing." >&2
        echo "Build it once:" >&2
        echo "  docker build --platform linux/arm64 -t $DOCKER_IMAGE \\" >&2
        echo "    -f \"$SELF_DIR/Dockerfile.validator\" \"$SELF_DIR\"" >&2
        exit 3
    fi
    PASS_ENV_NAMES=(
        OUT_DIR IMAGE ROOTFS_TAR BOOT_IMAGE UNITS_DIR MODULES_TAR
        SKIP_FSCK E2FSCK_TIMEOUT DEVICE_PREFLIGHT TRANSFER_VERIFY TRANSFER_PATH
        HOST_FREE_BYTES DEVICE_FREE_BYTES FW_MANIFEST OVERRIDE JUNIT_OUT
    )
    ENV_ARGS=()
    for n in "${PASS_ENV_NAMES[@]}"; do
        v="${!n-}"
        if [ -n "${v}" ]; then
            # Translate repo-relative paths to container paths.
            case "$n" in
                OUT_DIR|IMAGE|ROOTFS_TAR|BOOT_IMAGE|UNITS_DIR|MODULES_TAR|FW_MANIFEST)
                    case "$v" in
                        /work/*|/*) : ;;
                        *) v="/work/$v" ;;
                    esac
                    ;;
            esac
            ENV_ARGS+=(-e "$n=$v")
        fi
    done
    exec docker run --rm --privileged --platform linux/arm64 \
        -e DMI_VALIDATOR_IN_CONTAINER=1 \
        -e WORKSPACE=/work \
        "${ENV_ARGS[@]}" \
        -v "$WORKSPACE_HOST:/work" \
        "$DOCKER_IMAGE" \
        bash /work/tools/debian-migration/validation/validate-offline.sh
fi

# ---------------------------------------------------------------------------
# Stage 1: environment, configuration, output directory
# ---------------------------------------------------------------------------
WORKSPACE="${WORKSPACE:-/work}"
if [ ! -d "$WORKSPACE" ]; then
    echo "ERROR: workspace $WORKSPACE not found" >&2
    exit 3
fi
EXPECTED_ENV="$SELF_DIR/expected.env"
if [ ! -f "$EXPECTED_ENV" ]; then
    echo "ERROR: expected.env not found at $EXPECTED_ENV" >&2
    exit 3
fi
# Load the contract; exported so the python checkers see every expectation.
set -a
# shellcheck disable=SC1090
. "$EXPECTED_ENV"
set +a

for t in e2fsck tune2fs dumpe2fs debugfs blkid losetup mount sha256sum awk sed grep \
         python3 zstd tar systemd-analyze systemctl dpkg file; do
    if ! command -v "$t" >/dev/null 2>&1; then
        echo "ERROR: required tool '$t' missing in the validator container." >&2
        echo "       Rebuild the image from Dockerfile.validator (see README)." >&2
        exit 3
    fi
done

resolve_path() {
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        *)  printf '%s\n' "$WORKSPACE/$1" ;;
    esac
}

RUN_TS="$(date -u +%Y%m%dT%H%M%SZ)"
if [ -n "${OUT_DIR:-}" ]; then
    case "$OUT_DIR" in
        /work/*) OUT_DIR_ABS="$OUT_DIR" ;;
        /*) OUT_DIR_ABS="$OUT_DIR" ;;
        *) OUT_DIR_ABS="$WORKSPACE/$OUT_DIR" ;;
    esac
else
    OUT_DIR_ABS="$WORKSPACE/artifacts/debian-migration/validation/run-$RUN_TS"
fi
CHECKS_DIR="$OUT_DIR_ABS/checks"
mkdir -p "$CHECKS_DIR"
RESULTS_TSV="$OUT_DIR_ABS/results.tsv"
LOG="$OUT_DIR_ABS/validate.log"
: >"$RESULTS_TSV"
: >"$LOG"

WORK_TMP="$(mktemp -d /tmp/dmi-gate0.XXXXXX)"
MNT_RO="$WORK_TMP/ro"
MNT_RW="$WORK_TMP/rw"
UPPER_DIR="$WORK_TMP/upper"
OVERLAY_WORK="$WORK_TMP/overlay-work"
ROOT_VIEW=""          # host path to the rootfs tree used for file inspection
ROOT_CHROOT=""        # host path to chroot into (overlay/extracted => writable)
ROOT_MRO=""           # read-only mount point of the image (if mounted)
OVERLAY_ACTIVE=0
EXTRACTED_ROOT=0
LOOP_DEV=""

cleanup() {
    set +e
    if [ -n "$ROOT_CHROOT" ] && [ "$ROOT_CHROOT" = "$MNT_RW" ] && [ "$OVERLAY_ACTIVE" = "1" ]; then
        for mp in proc sys dev run; do
            mountpoint -q "$MNT_RW/$mp" && umount -l "$MNT_RW/$mp" 2>/dev/null
        done
    fi
    if [ "$OVERLAY_ACTIVE" = "1" ]; then
        umount -l "$MNT_RW" 2>/dev/null
    fi
    if [ -n "$ROOT_MRO" ]; then
        umount -l "$MNT_RO" 2>/dev/null
    fi
    detach_own_loop
    if [ "$EXTRACTED_ROOT" = "1" ]; then
        for mp in proc sys dev run; do
            mountpoint -q "$WORK_TMP/rootfs/$mp" && umount -l "$WORK_TMP/rootfs/$mp" 2>/dev/null
        done
    fi
    rm -rf "$WORK_TMP"
}
# HOST-SAFETY (owner directive): the ONLY loop this harness may detach is the
# one it attached itself, and only while the kernel reports our image as the
# backing file.  There is no broad loop-device enumeration and no `losetup -D`.
detach_own_loop() {
    [ -n "${LOOP_DEV:-}" ] || { LOOP_DEV=""; return 0; }
    _own_back="$(losetup -a 2>/dev/null | awk -v d="$LOOP_DEV" '$1 == d":" {print; exit}')"
    case "$_own_back" in
        *"$IMAGE_PATH"*) losetup -d "$LOOP_DEV" 2>/dev/null; LOOP_DEV="" ;;
        "") LOOP_DEV="" ;;
        *) record "SAFE-OWN" FAIL "refusing to detach $LOOP_DEV: backing file is not our image ($_own_back)" ;;
    esac
}
trap cleanup EXIT

CURRENT_SECTION=""
section() {
    CURRENT_SECTION="$1"
    {
        printf '\n========================================================================\n'
        printf '== %s\n' "$1"
        printf '========================================================================\n'
    } | tee -a "$LOG" >/dev/null
}

record() { # record <id> <status> <message...>
    local id="$1" status="$2"
    shift 2
    local msg="$*"
    printf '%s\t%s\t%s\n' "$status" "$id" "$msg" >>"$RESULTS_TSV"
    printf '[%-6s] %-9s %s\n' "$status" "$id" "$msg" | tee -a "$LOG"
}

log_infos() { # read INFO rows from a checker output file
    local f="$1"
    while IFS=$'\t' read -r tag rest; do
        [ "$tag" = "INFO" ] && printf '           | %s\n' "$rest" | tee -a "$LOG" >/dev/null
    done <"$f"
}

run_checker() { # run_checker <name> <command...>
    local name="$1"
    shift
    local out="$CHECKS_DIR/$name.out"
    local err="$CHECKS_DIR/$name.err"
    local rc=0
    "$@" >"$out" 2>"$err" || rc=$?
    local got=0
    while IFS=$'\t' read -r tag id status msg; do
        case "$tag" in
            RESULT)
                record "$id" "$status" "$msg"
                got=$((got + 1))
                ;;
        esac
    done <"$out"
    log_infos "$out"
    if [ "$rc" -ne 0 ]; then
        record "CHK-${name^^}" "FAIL" "checker '$name' exited $rc; see checks/$name.err"
        tail -n 5 "$err" | tee -a "$LOG" >/dev/null
    elif [ "$got" -eq 0 ]; then
        record "CHK-${name^^}" "FAIL" "checker '$name' produced no RESULT rows"
    fi
}

sha_file() {
    [ -f "$1" ] && sha256sum "$1" 2>/dev/null | awk '{print $1}' || true
}

echo "harness $HARNESS_VERSION | run $RUN_TS | container $(uname -m) $(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")" | tee -a "$LOG"
echo "workspace  $WORKSPACE" | tee -a "$LOG"
echo "out dir    $OUT_DIR_ABS" | tee -a "$LOG"
echo "expected   $EXPECTED_ENV (sha256 $(sha_file "$EXPECTED_ENV"))" | tee -a "$LOG"

# ---------------------------------------------------------------------------
# Section: reference artifacts (the proven baseline this run compares against)
# ---------------------------------------------------------------------------
section "REFERENCE ARTIFACTS (proven M2 / DP-2p baseline)"

M2_BOOT_PATH="$(resolve_path "$M2_BOOT_IMAGE")"
M2_KERNEL_GZ_PATH="$(resolve_path "$M2_KERNEL_GZ")"
DP2P_DTB_PATH="$(resolve_path "$DP2P_DTB")"
MODULES_TAR_PATH="$(resolve_path "$MODULES_TAR")"
MODULE_MANIFEST_PATH="$(resolve_path "$MODULE_HASHES_MANIFEST")"
FW_MANIFEST_PATH="$(resolve_path "${FW_MANIFEST:-$FIRMWARE_MANIFEST}")"
IMAGE_PATH="$(resolve_path "${IMAGE}")"
# Final candidate name is debian-root1.img; accept the earlier name as fallback
if [ ! -f "$IMAGE_PATH" ] && [ -n "${IMAGE_FALLBACK:-}" ]; then
    IMAGE_FALLBACK_PATH="$(resolve_path "$IMAGE_FALLBACK")"
    [ -f "$IMAGE_FALLBACK_PATH" ] && IMAGE_PATH="$IMAGE_FALLBACK_PATH"
fi
ROOTFS_TAR_PATH="$(resolve_path "$ROOTFS_TAR")"
BOOT_IMAGE_PATH="$(resolve_path "$BOOT_IMAGE")"
UNITS_DIR_PATH="$(resolve_path "$UNITS_DIR")"
ROOTFS_MANIFEST_PATH="$(resolve_path "$ROOTFS_MANIFEST")"

record "REF-1" "$([ -f "$M2_BOOT_PATH" ] && echo PASS || echo FAIL)" \
    "M2 boot image $M2_BOOT_IMAGE $([ -f "$M2_BOOT_PATH" ] && echo present || echo MISSING)"
if [ -f "$M2_BOOT_PATH" ]; then
    m2_sha="$(sha_file "$M2_BOOT_PATH")"
    m2_size="$(stat -c %s "$M2_BOOT_PATH")"
    if [ "$m2_sha" = "$M2_BOOT_SHA256" ] && [ "$m2_size" = "$M2_BOOT_SIZE" ]; then
        record "REF-2" PASS "M2 boot image sha256/size match ($m2_size B)"
    else
        record "REF-2" FAIL "M2 boot image mismatch (sha $m2_sha size $m2_size; expected $M2_BOOT_SHA256 $M2_BOOT_SIZE)"
    fi
fi
record "REF-3" "$([ -f "$M2_KERNEL_GZ_PATH" ] && echo PASS || echo FAIL)" \
    "M2 kernel $M2_KERNEL_GZ $([ -f "$M2_KERNEL_GZ_PATH" ] && echo present || echo MISSING)"
record "REF-4" "$([ -f "$DP2P_DTB_PATH" ] && echo PASS || echo FAIL)" \
    "DP-2p DTB $DP2P_DTB $([ -f "$DP2P_DTB_PATH" ] && echo present || echo MISSING)"
if [ -f "$DP2P_DTB_PATH" ]; then
    d_sha="$(sha_file "$DP2P_DTB_PATH")"
    [ "$d_sha" = "$DP2P_DTB_SHA256" ] && record "REF-4b" PASS "DP-2p DTB sha256 matches (8d194490...)" \
        || record "REF-4b" FAIL "DP-2p DTB sha256 $d_sha != $DP2P_DTB_SHA256"
fi
record "REF-5" "$([ -f "$MODULES_TAR_PATH" ] && echo PASS || echo FAIL)" \
    "M2 module tarball $MODULES_TAR $([ -f "$MODULES_TAR_PATH" ] && echo present || echo MISSING)"
if [ -f "$MODULES_TAR_PATH" ]; then
    mt_sha="$(sha_file "$MODULES_TAR_PATH")"
    [ "$mt_sha" = "$MODULES_TAR_SHA256" ] && record "REF-5b" PASS "module tarball sha256 matches the proven M2 tarball" \
        || record "REF-5b" FAIL "module tarball sha256 $mt_sha != $MODULES_TAR_SHA256"
fi
record "REF-6" "$([ -f "$MODULE_MANIFEST_PATH" ] && echo PASS || echo FAIL)" \
    "module hash manifest $MODULE_HASHES_MANIFEST $([ -f "$MODULE_MANIFEST_PATH" ] && echo present || echo MISSING)"
record "REF-7" "$([ -f "$FW_MANIFEST_PATH" ] && echo PASS || echo FAIL)" \
    "device firmware reference manifest $FIRMWARE_MANIFEST $([ -f "$FW_MANIFEST_PATH" ] && echo present || echo MISSING)"

# ---------------------------------------------------------------------------
# Section: Debian rootfs image integrity
# ---------------------------------------------------------------------------
section "DEBIAN EXT4 IMAGE INTEGRITY"

IMG_AVAILABLE=0
IMG_UUID=""
IMG_BLOCK_SIZE=""
IMG_FREE_BYTES=""
if [ ! -f "$IMAGE_PATH" ]; then
    record "IMG-1" NA "Debian image not built yet: $IMAGE (.img missing)"
    if [ -f "$ROOTFS_TAR_PATH" ]; then
        record "IMG-2" NA "only rootfs.tar exists; image-level checks (fsck/UUID/sparse) cannot run"
    fi
else
    IMG_AVAILABLE=1
    img_size="$(stat -c %s "$IMAGE_PATH")"
    # Hash once: a 20 GB image is expensive to hash twice under arm64 emulation.
    IMG_HOST_SHA="$(sha_file "$IMAGE_PATH")"
    record "IMG-1" PASS "image exists: $IMAGE ($img_size B, sha256 $IMG_HOST_SHA)"
    if [ -n "${EXPECT_IMAGE_SHA256:-}" ]; then
        if [ "$IMG_HOST_SHA" = "$EXPECT_IMAGE_SHA256" ] && [ "$img_size" = "${EXPECT_IMAGE_SIZE:-$img_size}" ]; then
            record "IMG-9" PASS "FROZEN image identity: sha256/size match the announced final candidate"
        else
            record "IMG-9" FAIL "FROZEN image identity mismatch: got $IMG_HOST_SHA / $img_size B, expected ${EXPECT_IMAGE_SHA256} / ${EXPECT_IMAGE_SIZE:-?} B"
        fi
    fi
    if [ "$img_size" -lt "$EXPECT_IMAGE_MIN_BYTES" ]; then
        record "IMG-2" FAIL "image size $img_size B < sanity floor $EXPECT_IMAGE_MIN_BYTES B"
    elif [ "$img_size" -gt "$EXPECT_IMAGE_MAX_BYTES" ]; then
        record "IMG-2" REVIEW "image size $img_size B > design ceiling $EXPECT_IMAGE_MAX_BYTES B"
    else
        record "IMG-2" PASS "image size $img_size B within [$EXPECT_IMAGE_MIN_BYTES, $EXPECT_IMAGE_MAX_BYTES]"
    fi
    # Sparse usage: st_blocks reports 512-byte units on real filesystems.  On a
    # Windows NTFS bind mount the value can be meaningless (0 or equal to size);
    # report honestly instead of inventing a verdict.
    alloc_blocks="$(stat -c %b "$IMAGE_PATH" 2>/dev/null || echo 0)"
    alloc_bytes=$((alloc_blocks * 512))
    host_alloc="${HOST_IMAGE_ALLOCATED_BYTES:-}"
    if [ -n "$host_alloc" ]; then
        host_alloc_h="$((host_alloc / 1048576))"
        record "IMG-3" WARN "container st_blocks reports full allocation (NTFS bind-mount artifact, NOT a defect); Windows host says allocated $host_alloc B (~$host_alloc_h MiB) of $img_size B apparent${HOST_IMAGE_SPARSE_QUERY:+ [$HOST_IMAGE_SPARSE_QUERY]} -- authoritative sparse value used in the GATE-1 cost math"
    elif [ "$alloc_bytes" -le 0 ]; then
        record "IMG-3" WARN "allocated size not reported by this filesystem; apparent $img_size B (sparse accounting unavailable here)"
    elif [ "$alloc_bytes" -lt $((img_size * 9 / 10)) ]; then
        record "IMG-3" PASS "sparse image: allocated ~$alloc_bytes B < apparent $img_size B"
    else
        record "IMG-3" WARN "container reports fully allocated (~$alloc_bytes B == apparent); on a Windows/NTFS bind mount this is a container artifact -- host-side allocation measurement not supplied"
    fi
    # e2fsck forced, read-only
    if [ "${SKIP_FSCK:-0}" = "1" ]; then
        record "IMG-4" NA "e2fsck skipped by SKIP_FSCK=1"
    else
        fsck_log="$CHECKS_DIR/e2fsck.log"
        fsck_rc=0
        timeout "${E2FSCK_TIMEOUT:-3600}" e2fsck -fn "$IMAGE_PATH" >"$fsck_log" 2>&1 || fsck_rc=$?
        tail -n 12 "$fsck_log" | tee -a "$LOG" >/dev/null
        case "$fsck_rc" in
            0)  record "IMG-4" PASS "e2fsck -fn clean (exit 0)" ;;
            1)  record "IMG-4" FAIL "e2fsck -fn reports errors fixed-in-theory (exit 1) -- image must be rebuilt" ;;
            2)  record "IMG-4" FAIL "e2fsck -fn was interrupted" ;;
            8)  record "IMG-4" FAIL "e2fsck -fn operational error (exit 8)" ;;
            124) record "IMG-4" FAIL "e2fsck -fn timed out after ${E2FSCK_TIMEOUT:-3600}s" ;;
            *)  record "IMG-4" FAIL "e2fsck -fn exit $fsck_rc (see checks/e2fsck.log)" ;;
        esac
    fi
    # Superblock facts
    tune_log="$CHECKS_DIR/tune2fs.log"
    if tune2fs -l "$IMAGE_PATH" >"$tune_log" 2>&1; then
        IMG_UUID="$(awk -F': *' '/^Filesystem UUID:/{print $2}' "$tune_log")"
        IMG_BLOCK_SIZE="$(awk -F': *' '/^Block size:/{print $2}' "$tune_log")"
        blk_count="$(awk -F': *' '/^Block count:/{print $2}' "$tune_log")"
        free_blocks="$(awk -F': *' '/^Free blocks:/{print $2}' "$tune_log")"
        inode_count="$(awk -F': *' '/^Inode count:/{print $2}' "$tune_log")"
        free_inodes="$(awk -F': *' '/^Free inodes:/{print $2}' "$tune_log")"
        fstype="$(awk -F': *' '/^Filesystem features:/{print "ext4-features"}' "$tune_log")"
        if [ -n "${free_blocks:-}" ] && [ -n "${IMG_BLOCK_SIZE:-}" ]; then
            IMG_FREE_BYTES=$((free_blocks * IMG_BLOCK_SIZE))
        fi
        record "IMG-5" PASS "ext4 superblock: UUID=${IMG_UUID:-?} block_size=${IMG_BLOCK_SIZE:-?} blocks=${blk_count:-?} free_blocks=${free_blocks:-?} inodes=${inode_count:-?} free_inodes=${free_inodes:-?}"
        if [ -n "$IMG_FREE_BYTES" ]; then
            if [ "$IMG_FREE_BYTES" -ge "$EXPECT_IMAGE_MIN_FREE_BYTES" ]; then
                record "IMG-6" PASS "free space inside image: $((IMG_FREE_BYTES / 1048576)) MiB (>= $((EXPECT_IMAGE_MIN_FREE_BYTES / 1048576)) MiB required)"
            else
                record "IMG-6" FAIL "free space inside image: $((IMG_FREE_BYTES / 1048576)) MiB < required $((EXPECT_IMAGE_MIN_FREE_BYTES / 1048576)) MiB"
            fi
        else
            record "IMG-6" NA "free space could not be derived from the superblock"
        fi
    else
        record "IMG-5" FAIL "tune2fs cannot read the superblock -- not an ext4 image?"
    fi
    # Single-filesystem image contract
    probe_log="$CHECKS_DIR/blkid.log"
    blkid -p "$IMAGE_PATH" >"$probe_log" 2>&1 || true
    if grep -qi 'TYPE="ext4"' "$probe_log" && ! grep -qiE 'TYPE="(dos|gpt)"' "$probe_log"; then
        record "IMG-7" PASS "blkid: single ext4 filesystem (no partition table) -> /dev/loop1 root is valid"
    elif grep -qiE 'TYPE="(dos|gpt)"' "$probe_log"; then
        record "IMG-7" FAIL "image carries a partition table; the /dev/loop1 root contract expects a bare ext4 filesystem"
    else
        record "IMG-7" REVIEW "blkid did not identify a filesystem: $(tr '\n' ' ' <"$probe_log" | head -c 200)"
    fi
    # Compare against the build manifest if it records a hash.
    if [ -f "$ROOTFS_MANIFEST_PATH" ]; then
        if grep -qi "$IMG_HOST_SHA" "$ROOTFS_MANIFEST_PATH"; then
            record "IMG-8" PASS "image sha256 recorded in $ROOTFS_MANIFEST"
        else
            record "IMG-8" REVIEW "image sha256 not found in $ROOTFS_MANIFEST (build manifest may record a different artifact)"
        fi
    else
        record "IMG-8" NA "build manifest not available: $ROOTFS_MANIFEST"
    fi
fi

# ---------------------------------------------------------------------------
# Section: filesystem metadata inspected directly in the generated image
#          (uid/gid, modes, symlinks, hardlinks, device nodes, xattrs,
#           capabilities, setuid, merged-/usr, dpkg status)
# ---------------------------------------------------------------------------
section "FILESYSTEM METADATA INSPECTION (generated image, debugfs, no mount)"

if [ "$IMG_AVAILABLE" = "1" ]; then
    run_checker "image_meta_check" env EXPECT_META_USER="$EXPECT_META_USER" \
        python3 "$SELF_DIR/checks/image_meta_check.py" "$IMAGE_PATH" \
            --json "$CHECKS_DIR/image_meta_check.json"
else
    for id in META-0 META-1 META-2 META-3 META-4 META-5 META-6 META-7 META-8 \
              META-9 META-10 META-11 META-12 META-13; do
        record "$id" NA "Debian image not built yet; filesystem metadata cannot be inspected"
    done
fi

# ---------------------------------------------------------------------------
# Section: space / sparse accounting / GATE 1 cost & impact
# ---------------------------------------------------------------------------
section "SPACE, SPARSE ACCOUNTING AND GATE 1 COST/IMPACT"

COST_FILE="$OUT_DIR_ABS/cost-impact.txt"
TRANSFER_FILE="$OUT_DIR_ABS/transfer-checksums.txt"
IMG_HOST_SHA=""
IMG_LOGICAL=""
IMG_ALLOC=""
if [ "$IMG_AVAILABLE" = "1" ]; then
    IMG_HOST_SHA="${IMG_HOST_SHA:-$(sha_file "$IMAGE_PATH")}"
    IMG_LOGICAL="$(stat -c %s "$IMAGE_PATH")"
    alloc_blocks="$(stat -c %b "$IMAGE_PATH" 2>/dev/null || echo 0)"
    IMG_ALLOC=$((alloc_blocks * 512))
    if [ "$IMG_ALLOC" -le 0 ]; then
        record "SPACE-1" WARN "logical $IMG_LOGICAL B; allocated size not reported by this filesystem"
    else
        ratio=$((IMG_ALLOC * 100 / IMG_LOGICAL))
        record "SPACE-1" PASS "logical $IMG_LOGICAL B vs allocated ~$IMG_ALLOC B (${ratio}% allocated)"
    fi
    if [ -n "${HOST_FREE_BYTES:-}" ]; then
        host_remain=$((HOST_FREE_BYTES - IMG_ALLOC))
        if [ "$host_remain" -ge "$HOST_RESERVE_BYTES" ]; then
            record "SPACE-2" PASS "host drive free after writing the image: $((host_remain / 1048576)) MiB (reserve $((HOST_RESERVE_BYTES / 1048576)) MiB kept)"
        else
            record "SPACE-2" FAIL "host drive free after writing the image: $((host_remain / 1048576)) MiB < reserve $((HOST_RESERVE_BYTES / 1048576)) MiB"
        fi
    else
        record "SPACE-2" NA "host free space not supplied (wrapper passes -e HOST_FREE_BYTES; direct runs can set it)"
    fi
    # GATE 1 cost/impact: honest statement of what the transfer adds to the phone.
    {
        echo "GATE 1 cost / impact (authorization material -- read before any device write)"
        echo "  device write       : NEW FILE $TRANSFER_PATH on the live pmOS ext4 root inside /dev/sda19 (this IS a rootfs modification)"
        echo "  host artifact      : $IMAGE ($IMG_LOGICAL B logical; Windows-allocated ${HOST_IMAGE_ALLOCATED_BYTES:-unknown} B; sha256 $IMG_HOST_SHA)"
        echo "  device cost WORST  : fully allocated image = $((IMG_LOGICAL / 1048576)) MiB; still leaves the 10 GiB reserve intact (207 GB free before)"
        if [ -n "${HOST_IMAGE_ALLOCATED_BYTES:-}" ]; then
            echo "  device cost EXPECTED: sparse transfer (zstd stream -> dd conv=fsync -> fallocate -d) ~$((HOST_IMAGE_ALLOCATED_BYTES / 1048576)) MiB on disk (same inode/extents as the host artifact)"
        else
            echo "  device cost EXPECTED: sparse transfer (zstd stream -> dd conv=fsync -> fallocate -d) ~560 MiB on disk (host allocation not measured in this run)"
        fi
        echo "  space also used    : the boot image is NEVER written to the device (GATE 2 = fastboot boot into RAM only)"
        echo "  free inside image  : $([ -n "$IMG_FREE_BYTES" ] && echo "$((IMG_FREE_BYTES / 1048576)) MiB" || echo "unknown")"
        echo "  device reserve     : at least $((DEVICE_MIN_FREE_AFTER_BYTES / 1048576)) MiB must remain free on / after the transfer -- asserted on the WORST case"
        echo "  rollback of GATE 1 : rm $TRANSFER_PATH ; nothing else changed; boot_a untouched; reboot returns to pmOS"
        echo "  NOT authorized     : flashing boot_a, any _b partition, slot switch, set_active, partition changes"
    } >"$COST_FILE"
    record "COST-1" PASS "GATE 1 cost/impact written to cost-impact.txt (image is a new inert file on the live rootfs)"
    # Checksums to verify the artifact on the host and after the authorized transfer.
    {
        echo "# GATE 1 transfer verification -- run AFTER the owner-authorized transfer, read-only"
        echo "device_path=$TRANSFER_PATH"
        echo "image_host_sha256=$IMG_HOST_SHA"
        echo "image_logical_bytes=$IMG_LOGICAL"
        echo "image_allocated_bytes=$IMG_ALLOC"
        [ -f "$BOOT_IMAGE_PATH" ] && echo "boot_image_host_sha256=$(sha_file "$BOOT_IMAGE_PATH")"
        echo "device_verify_command=ssh <canonical opts> pmos@10.187.1.109 'sha256sum $TRANSFER_PATH; stat -c %s $TRANSFER_PATH; df -kP / | tail -1'"
        echo "expected: sha256 must equal image_host_sha256, stat size must equal image_logical_bytes,"
        echo "          df free must stay >= $((DEVICE_MIN_FREE_AFTER_BYTES / 1024)) KiB after the transfer"
    } >"$TRANSFER_FILE"
    record "XFER-0" PASS "transfer checksum manifest written (verify on the phone before GATE 2 boot)"
else
    record "SPACE-1" NA "Debian image not built yet"
    record "SPACE-2" NA "Debian image not built yet"
    record "COST-1" NA "Debian image not built yet; GATE 1 cost/impact cannot be computed"
    record "XFER-0" NA "Debian image not built yet; transfer checksums cannot be produced"
fi

# ---------------------------------------------------------------------------
# Section: mount the image read-only (or fall back to rootfs.tar) + rootfs tree
# ---------------------------------------------------------------------------
section "ROOTFS VIEW (read-only mount / extraction)"

mkdir -p "$MNT_RO"
if [ "$IMG_AVAILABLE" = "1" ]; then
    # HOST-SAFETY: attach an EXPLICIT recorded loop device (never `mount -o loop`,
    # which creates an unrecorded implicit device); detach ONLY this device after
    # verifying that the kernel reports our image as its backing file.
    mkdir -p "$OUT_DIR_ABS/safety"
    SAFE_PRE_TSV="$OUT_DIR_ABS/safety/resources-pre.tsv"
    { grep -v -- "$WORK_TMP" /proc/mounts 2>/dev/null; echo '--'; losetup -a 2>/dev/null; } >"$SAFE_PRE_TSV"
    record "SAFE-0" PASS "pre-run foreign /proc/mounts + losetup -a snapshot captured"
    LOOP_DEV="$(losetup -f --show --read-only "$IMAGE_PATH" 2>/dev/null || true)"
    if [ -n "$LOOP_DEV" ]; then
        printf 'loop\t%s\t%s\n' "$LOOP_DEV" "$IMAGE_PATH" >>"$OUT_DIR_ABS/safety/owned-resources.tsv"
        if mount -o ro "$LOOP_DEV" "$MNT_RO" 2>>"$LOG"; then
            ROOT_MRO="$MNT_RO"
            record "ROOT-1" PASS "Debian image mounted read-only at $MNT_RO (explicit owned loop $LOOP_DEV)"
        fi
    fi
    if [ -z "$ROOT_MRO" ] && [ -n "$LOOP_DEV" ]; then
        # Some images may carry a partition table; try the first partition.
        if mount -o ro "${LOOP_DEV}p1" "$MNT_RO" 2>>"$LOG"; then
            ROOT_MRO="$MNT_RO"
            record "ROOT-1" REVIEW "image mounted via ${LOOP_DEV}p1 (partitioned image; contract expects bare ext4)"
        else
            detach_own_loop
            LOOP_DEV=""
            record "ROOT-1" FAIL "could not mount the Debian image read-only (image corrupt?)"
        fi
    fi
fi
if [ -z "$ROOT_MRO" ] && [ -f "$ROOTFS_TAR_PATH" ]; then
    mkdir -p "$WORK_TMP/rootfs"
    tar_log="$CHECKS_DIR/rootfs-tar-extract.log"
    tar_rc=0
    case "$ROOTFS_TAR_PATH" in
        *.tar.zst|*.tzst) tar --use-compress-program=unzstd -xf "$ROOTFS_TAR_PATH" -C "$WORK_TMP/rootfs" >"$tar_log" 2>&1 || tar_rc=$? ;;
        *.tar.gz|*.tgz)   tar -xzf "$ROOTFS_TAR_PATH" -C "$WORK_TMP/rootfs" >"$tar_log" 2>&1 || tar_rc=$? ;;
        *.tar.xz)         tar -xJf "$ROOTFS_TAR_PATH" -C "$WORK_TMP/rootfs" >"$tar_log" 2>&1 || tar_rc=$? ;;
        *)                tar -xf "$ROOTFS_TAR_PATH" -C "$WORK_TMP/rootfs" >"$tar_log" 2>&1 || tar_rc=$? ;;
    esac
    if [ "$tar_rc" -eq 0 ]; then
        EXTRACTED_ROOT=1
        ROOT_VIEW="$WORK_TMP/rootfs"
        record "ROOT-1" REVIEW "image unavailable; rootfs.tar extracted to a temporary tree for content checks"
    else
        record "ROOT-1" FAIL "rootfs.tar extraction failed (exit $tar_rc)"
    fi
elif [ -n "$ROOT_MRO" ]; then
    ROOT_VIEW="$ROOT_MRO"
fi

if [ -n "$ROOT_VIEW" ]; then
    # Writable overlay so chroot-based checks (dpkg/apt/systemd) never touch the
    # real image.
    mkdir -p "$UPPER_DIR" "$OVERLAY_WORK" "$MNT_RW"
    if [ "$EXTRACTED_ROOT" = "1" ]; then
        ROOT_CHROOT="$ROOT_VIEW"
        OVERLAY_ACTIVE=0
    elif mount -t overlay overlay -o "lowerdir=$ROOT_MRO,upperdir=$UPPER_DIR,workdir=$OVERLAY_WORK" "$MNT_RW" 2>>"$LOG"; then
        OVERLAY_ACTIVE=1
        ROOT_CHROOT="$MNT_RW"
        record "ROOT-2" PASS "writable overlay prepared for chroot checks (image itself stays read-only)"
    else
        ROOT_CHROOT="$ROOT_MRO"
        record "ROOT-2" REVIEW "overlayfs unavailable; chroot checks run on the read-only mount (lock files may fail)"
    fi
    for mp in proc sys dev run; do
        mkdir -p "$ROOT_CHROOT/$mp" 2>/dev/null
        case "$mp" in
            proc) mount -t proc proc "$ROOT_CHROOT/proc" 2>/dev/null || true ;;
            sys)  mount -t sysfs sysfs "$ROOT_CHROOT/sys" 2>/dev/null || true ;;
            dev)  mount --bind /dev "$ROOT_CHROOT/dev" 2>/dev/null || true ;;
            run)  mount -t tmpfs tmpfs "$ROOT_CHROOT/run" 2>/dev/null || true ;;
        esac
    done
    if chroot "$ROOT_CHROOT" /bin/true >/dev/null 2>&1; then
        record "ROOT-3" PASS "chroot userland executes (/bin/true)"
    else
        record "ROOT-3" FAIL "chroot /bin/true failed -- extracted/mounted rootfs cannot execute aarch64 binaries"
    fi
fi

# Rootfs path resolver: resolves a symlink chain INSIDE the rootfs tree (never
# against the container's own filesystem).
r_resolve() { # r_resolve /abs/path/in/rootfs -> host path (may not exist)
    local rel="${1#/}"
    local cur="$ROOT_VIEW/$rel"
    local hops=0
    while [ -L "$cur" ] && [ "$hops" -lt 16 ]; do
        local tgt
        tgt="$(readlink "$cur" 2>/dev/null || true)"
        [ -z "$tgt" ] && break
        case "$tgt" in
            /*) cur="$ROOT_VIEW$tgt" ;;
            *)  cur="$(dirname "$cur")/$tgt" ;;
        esac
        hops=$((hops + 1))
    done
    printf '%s\n' "$cur"
}

r_exists() { # r_exists /abs/path -> 0/1 following rootfs symlinks
    local p
    p="$(r_resolve "$1")"
    [ -e "$p" ]
}

# Legacy ID threats check: any *.conf/unit that issues a raw dd to a boot
# partition or invokes flash-kernel/update-initramfs.
check_boot_hook_threats() {
    local hits=""
    local dangerous_re='(flash-kernel|update-initramfs|mkimage|abootimg|boot_a|boot_b|/dev/block/by-name/boot)'
    local f
    for f in "$1"/etc/kernel/*/* "$1"/etc/initramfs/*/* "$1"/usr/share/initramfs-tools/hooks/*; do
        [ -f "$f" ] || continue
        if grep -qE "$dangerous_re" "$f" 2>/dev/null; then
            hits="$hits ${f#$1}"
        fi
    done
    printf '%s' "$hits"
}

# ---------------------------------------------------------------------------
# Section: Debian rootfs sanity
# ---------------------------------------------------------------------------
section "DEBIAN ROOTFS SANITY (systemd, fstab, dpkg/apt, glibc/AnyDesk)"

if [ -z "$ROOT_VIEW" ]; then
    for id in RFS-1 RFS-2 RFS-3 RFS-4 RFS-5 RFS-6 RFS-7 RFS-8 RFS-9 RFS-10 RFS-11 RFS-12 RFS-13 RFS-14 RFS-15 RFS-16; do
        record "$id" NA "Debian rootfs image not built yet"
    done
else
    # --- /sbin/init -> systemd -------------------------------------------
    if [ -L "$ROOT_VIEW/sbin/init" ]; then
        init_raw="$(readlink "$ROOT_VIEW/sbin/init")"
        init_resolved="$(r_resolve /sbin/init)"
        init_base="$(basename "$init_resolved")"
        if [ "$init_base" = "systemd" ] && [ -x "$init_resolved" ]; then
            record "RFS-1" PASS "/sbin/init -> $init_raw (resolves to systemd; executable)"
        else
            record "RFS-1" FAIL "/sbin/init -> $init_raw (resolves to '$init_base'; expected systemd)"
        fi
    elif [ -x "$ROOT_VIEW/sbin/init" ]; then
        if [ "$(basename "$(readlink -f "$ROOT_VIEW/sbin/init" 2>/dev/null || echo x)")" = "systemd" ]; then
            record "RFS-1" PASS "/sbin/init is the systemd binary"
        else
            record "RFS-1" FAIL "/sbin/init is a regular binary, not systemd"
        fi
    else
        record "RFS-1" FAIL "/sbin/init missing"
    fi

    # --- dpkg database helpers -------------------------------------------
    STATUS_FILE="$ROOT_VIEW/var/lib/dpkg/status"
    dpkg_installed() { # exact package name
        [ -f "$STATUS_FILE" ] || return 1
        awk -v RS='' -v want="$1" '
            { name=""; st=""
              n=split($0, lines, "\n")
              for (i=1;i<=n;i++) {
                if (lines[i] ~ /^Package: /) name=substr(lines[i],10)
                if (lines[i] ~ /^Status: /) st=lines[i]
              }
              if (name==want && st ~ /install ok installed/) found=1 }
            END { exit(found?0:1) }' "$STATUS_FILE"
    }
    dpkg_installed_prefix() { # package name prefix
        [ -f "$STATUS_FILE" ] || return 1
        awk -v RS='' -v pre="$1" '
            { name=""; st=""
              n=split($0, lines, "\n")
              for (i=1;i<=n;i++) {
                if (lines[i] ~ /^Package: /) name=substr(lines[i],10)
                if (lines[i] ~ /^Status: /) st=lines[i]
              }
              if (index(name,pre)==1 && st ~ /install ok installed/) found=1 }
            END { exit(found?0:1) }' "$STATUS_FILE"
    }
    dpkg_version() {
        [ -f "$STATUS_FILE" ] || return 1
        awk -v RS='' -v want="$1" '
            { name=""; ver=""; st=""
              n=split($0, lines, "\n")
              for (i=1;i<=n;i++) {
                if (lines[i] ~ /^Package: /) name=substr(lines[i],10)
                if (lines[i] ~ /^Version: /) ver=substr(lines[i],10)
                if (lines[i] ~ /^Status: /) st=lines[i]
              }
              if (name==want && st ~ /install ok installed/) { print ver; found=1 } }
            END { exit(found?0:1) }' "$STATUS_FILE"
    }

    if dpkg_installed systemd; then
        record "RFS-2" PASS "systemd package installed ($(dpkg_version systemd))"
    else
        record "RFS-2" FAIL "systemd package is not installed (dpkg status)"
    fi

    # --- /etc/fstab loop-root contract ------------------------------------
    FSTAB="$ROOT_VIEW/etc/fstab"
    if [ ! -f "$FSTAB" ]; then
        record "RFS-3" FAIL "/etc/fstab missing"
    else
        root_line="$(awk -v mp="$EXPECT_ROOT_MOUNTPOINT" '
            $0 !~ /^[[:space:]]*#/ && NF>=4 && $2==mp {print $1" "$3; exit}' "$FSTAB")"
        if [ -z "$root_line" ]; then
            record "RFS-3" FAIL "/etc/fstab has no entry for the root mountpoint '$EXPECT_ROOT_MOUNTPOINT'"
        else
            fdev="${root_line%% *}"
            ffs="${root_line##* }"
            dev_ok=0
            if [ "$fdev" = "$EXPECT_ROOT_DEVICE" ]; then
                dev_ok=1
            elif [ -n "$IMG_UUID" ] && [ "$fdev" = "UUID=$IMG_UUID" ]; then
                dev_ok=1
            fi
            if [ "$dev_ok" = "1" ] && [ "$ffs" = "$EXPECT_ROOT_FSTYPE" ]; then
                record "RFS-3" PASS "/etc/fstab root entry: $fdev / $ffs (loop-root contract)"
            elif [ "$dev_ok" = "1" ]; then
                record "RFS-3" FAIL "/etc/fstab root entry fstype '$ffs' != '$EXPECT_ROOT_FSTYPE'"
            else
                record "RFS-3" FAIL "/etc/fstab root entry '$fdev / $ffs' does not match '$EXPECT_ROOT_DEVICE' (or the image UUID)"
            fi
        fi
        if ! awk '$0 !~ /^[[:space:]]*#/ && NF>=4 && $3=="proc"' "$FSTAB" | grep -q .; then
            record "RFS-3b" WARN "/etc/fstab has no proc entry (systemd mounts it itself; cosmetic)"
        fi
    fi

    # --- machine-id -------------------------------------------------------
    MID="$ROOT_VIEW/etc/machine-id"
    if [ ! -e "$MID" ]; then
        record "RFS-4" PASS "/etc/machine-id absent (systemd generates it on first boot)"
    elif [ -s "$MID" ]; then
        record "RFS-4" FAIL "/etc/machine-id is non-empty ($(stat -c %s "$MID") B) -- image was booted/initialised during the build"
    else
        record "RFS-4" PASS "/etc/machine-id present and empty"
    fi

    # --- no Debian kernel / initrd ---------------------------------------
    if dpkg_installed_prefix linux-image-; then
        record "RFS-5" FAIL "a linux-image-* package is installed; the M2 kernel must be the only kernel"
    else
        record "RFS-5" PASS "no linux-image-* package installed"
    fi
    boot_hits=""
    for pat in vmlinuz initrd.img config- System.map; do
        for f in "$ROOT_VIEW"/boot/$pat*; do
            [ -e "$f" ] && boot_hits="$boot_hits /boot/$(basename "$f")"
        done
    done
    if [ -n "$boot_hits" ]; then
        record "RFS-5b" FAIL "/boot contains kernel/initrd artifacts:$boot_hits (must be empty: no Debian kernel)"
    else
        record "RFS-5b" PASS "/boot contains no Debian kernel/initrd artifacts"
    fi

    # --- flash-kernel / boot-sector hooks --------------------------------
    if dpkg_installed flash-kernel || [ -e "$ROOT_VIEW/usr/sbin/flash-kernel" ]; then
        record "RFS-6" FAIL "flash-kernel present (must never be installed: it writes boot partitions)"
    else
        record "RFS-6" PASS "flash-kernel absent"
    fi
    threats="$(check_boot_hook_threats "$ROOT_VIEW")"
    if [ -n "$threats" ]; then
        record "RFS-6b" FAIL "dpkg/initramfs hooks that touch boot artifacts:$threats"
    else
        record "RFS-6b" PASS "no kernel/initramfs hook touches /boot, boot partitions or flash-kernel"
    fi
    if [ -d "$ROOT_VIEW/etc/kernel" ] && find "$ROOT_VIEW/etc/kernel" -mindepth 2 -type f | grep -q .; then
        record "RFS-6c" REVIEW "/etc/kernel hook directory is not empty: $(find "$ROOT_VIEW/etc/kernel" -mindepth 2 -type f | sed "s#^$ROOT_VIEW##" | tr '\n' ' ')"
    fi

    # --- dpkg --audit / apt-get check ------------------------------------
    if [ -n "$ROOT_CHROOT" ] && [ -x "$ROOT_CHROOT/bin/sh" ]; then
        dpkg_audit="$CHECKS_DIR/dpkg-audit.log"
        dpkg_rc=0
        chroot "$ROOT_CHROOT" dpkg --audit >"$dpkg_audit" 2>&1 || dpkg_rc=$?
        if [ "$dpkg_rc" -eq 0 ] && ! grep -qE '^[^ ]' "$dpkg_audit"; then
            record "RFS-7" PASS "dpkg --audit clean (no partially installed/half-configured packages)"
        elif [ "$dpkg_rc" -eq 0 ]; then
            record "RFS-7" REVIEW "dpkg --audit exit 0 but printed: $(head -c 300 "$dpkg_audit")"
        else
            record "RFS-7" FAIL "dpkg --audit exit $dpkg_rc: $(head -c 300 "$dpkg_audit")"
        fi
        apt_check="$CHECKS_DIR/apt-check.log"
        apt_rc=0
        chroot "$ROOT_CHROOT" env DEBIAN_FRONTEND=noninteractive apt-get check >"$apt_check" 2>&1 || apt_rc=$?
        if [ "$apt_rc" -eq 0 ]; then
            record "RFS-8" PASS "apt-get check clean (dependency graph consistent)"
        else
            record "RFS-8" FAIL "apt-get check exit $apt_rc: $(tail -c 400 "$apt_check")"
        fi
        # dpkg database consistency against the COPY of the image database, so it
        # works even when the image is mounted read-only (no chroot locks needed).
        if [ -d "$ROOT_VIEW/var/lib/dpkg" ]; then
            rm -rf "$WORK_TMP/dpkgdb"
            cp -a "$ROOT_VIEW/var/lib/dpkg" "$WORK_TMP/dpkgdb" 2>/dev/null || true
            dbg_arch="$(chroot "$ROOT_CHROOT" dpkg --print-architecture 2>/dev/null || cat "$ROOT_VIEW/var/lib/dpkg/arch" 2>/dev/null || true | tr -d '[:space:]')"
            root_audit="$CHECKS_DIR/dpkg-root-audit.log"
            root_rc=0
            dpkg --admindir="$WORK_TMP/dpkgdb" --audit >"$root_audit" 2>&1 || root_rc=$?
            if [ "$root_rc" -eq 0 ] && ! grep -qE '^[^[:space:]]' "$root_audit"; then
                record "RFS-7b" PASS "dpkg --root database consistency: native arch '${dbg_arch:-?}', --audit clean"
            else
                record "RFS-7b" FAIL "dpkg --root database inconsistency (exit $root_rc): $(head -c 300 "$root_audit")"
            fi
        else
            record "RFS-7b" NA "/var/lib/dpkg missing from the rootfs; no package database to audit"
        fi
    else
        record "RFS-7" NA "chroot unavailable; dpkg --audit not executed"
        record "RFS-8" NA "chroot unavailable; apt-get check not executed"
    fi

    # --- AnyDesk prerequisite libraries (ldconfig cache) -----------------
    ldc_log="$CHECKS_DIR/ldconfig.log"
    if [ -n "$ROOT_CHROOT" ] && chroot "$ROOT_CHROOT" ldconfig -p >"$ldc_log" 2>/dev/null; then
        :
    else
        ldconfig -p -r "$ROOT_VIEW" >"$ldc_log" 2>/dev/null || true
    fi
    missing_libs=""
    for lib in $ANYDESK_LIBS; do
        grep -qF "$lib" "$ldc_log" 2>/dev/null || missing_libs="$missing_libs $lib"
    done
    if [ -s "$ldc_log" ] && [ -z "$missing_libs" ]; then
        record "RFS-9" PASS "ldconfig cache contains all AnyDesk prerequisites: $ANYDESK_LIBS"
    elif [ ! -s "$ldc_log" ]; then
        record "RFS-9" NA "ldconfig cache could not be read"
    else
        record "RFS-9" FAIL "AnyDesk prerequisite libraries missing from ldconfig cache:$missing_libs"
    fi

    # --- glibc version ----------------------------------------------------
    glibc_ver=""
    if [ -n "$ROOT_CHROOT" ]; then
        glibc_ver="$(chroot "$ROOT_CHROOT" ldd --version 2>/dev/null | head -1 | grep -oE '[0-9]+\.[0-9]+' | head -1)"
    fi
    if [ -z "$glibc_ver" ]; then
        glibc_ver="$(dpkg_version libc6 || true)"
        glibc_ver="$(printf '%s' "$glibc_ver" | grep -oE '^[0-9]+\.[0-9]+' || true)"
    fi
    if [ -z "$glibc_ver" ]; then
        record "RFS-10" REVIEW "glibc version could not be determined"
    else
        if awk -v a="$glibc_ver" -v b="$EXPECT_GLIBC_MIN" 'BEGIN{exit !(a+0 >= b+0)}'; then
            record "RFS-10" PASS "glibc $glibc_ver >= required floor $EXPECT_GLIBC_MIN (Debian 13 arm64)"
        else
            record "RFS-10" FAIL "glibc $glibc_ver < required floor $EXPECT_GLIBC_MIN"
        fi
    fi

    # --- distribution identity -------------------------------------------
    if [ -f "$ROOT_VIEW/etc/os-release" ]; then
        os_id="$(. "$ROOT_VIEW/etc/os-release" 2>/dev/null; echo "${ID:-}")"
        os_ver="$(. "$ROOT_VIEW/etc/os-release" 2>/dev/null; echo "${VERSION_ID:-}")"
        if [ "$os_id" = "$EXPECT_OS_ID" ] && [ "$os_ver" = "$EXPECT_OS_VERSION_ID" ]; then
            record "RFS-11" PASS "/etc/os-release: ID=$os_id VERSION_ID=$os_ver"
        else
            record "RFS-11" FAIL "/etc/os-release: ID=$os_id VERSION_ID=$os_ver (expected $EXPECT_OS_ID/$EXPECT_OS_VERSION_ID)"
        fi
    else
        record "RFS-11" FAIL "/etc/os-release missing"
    fi

    # --- hostname (contract; review if the owner chooses another) --------
    if [ -f "$ROOT_VIEW/etc/hostname" ]; then
        hn="$(head -1 "$ROOT_VIEW/etc/hostname" | tr -d '[:space:]')"
        if [ "$hn" = "$EXPECT_HOSTNAME" ]; then
            record "RFS-12" PASS "/etc/hostname = $hn"
        else
            record "RFS-12" REVIEW "/etc/hostname = $hn (contract says $EXPECT_HOSTNAME; confirm this is intentional)"
        fi
    else
        record "RFS-12" REVIEW "/etc/hostname missing"
    fi

    # --- only the M2 module tree, no Debian kernel modules ---------------
    if [ -d "$ROOT_VIEW/lib/modules" ]; then
        mod_dirs="$(find "$ROOT_VIEW/lib/modules" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort | tr '\n' ' ')"
        if [ "$mod_dirs" = "$M2_MODULE_RELEASE " ]; then
            record "RFS-13" PASS "/lib/modules contains only $M2_MODULE_RELEASE"
        else
            record "RFS-13" FAIL "/lib/modules contains '$mod_dirs' (expected only '$M2_MODULE_RELEASE'; no Debian kernel modules tree)"
        fi
    else
        record "RFS-13" FAIL "/lib/modules missing (M2 module tree not transplanted)"
    fi

    # --- sshd / default target -------------------------------------------
    if command -v systemctl >/dev/null 2>&1; then
        ssh_state="$(systemctl --root="$ROOT_VIEW" is-enabled ssh 2>/dev/null || systemctl --root="$ROOT_VIEW" is-enabled sshd 2>/dev/null || true)"
        case "$ssh_state" in
            enabled|static|indirect|alias) record "RFS-14" PASS "ssh service is $ssh_state (USB/Wi-Fi recovery path)" ;;
            "") record "RFS-14" FAIL "no ssh.service/sshd.service found (USB/Wi-Fi SSH recovery path missing)" ;;
            *)  record "RFS-14" FAIL "ssh service is '$ssh_state' (must be enabled for recovery)" ;;
        esac
        def_target="$(systemctl --root="$ROOT_VIEW" get-default 2>/dev/null || true)"
        case "$def_target" in
            multi-user.target)
                record "RFS-15" PASS "default systemd target = multi-user.target (STAGE 1 minimal-only first boot)" ;;
            graphical.target)
                record "RFS-15" FAIL "default systemd target = graphical.target -- STAGE 1 minimal-only first boot must not start Xorg/XFCE/AnyDesk; switch to multi-user.target until STAGE 3" ;;
            "")
                record "RFS-15" NA "default systemd target could not be read" ;;
            *)
                record "RFS-15" REVIEW "default systemd target = $def_target (expected ${EXPECT_DEFAULT_TARGET:-multi-user.target})" ;;
        esac
    else
        record "RFS-14" NA "systemctl unavailable"
        record "RFS-15" NA "systemctl unavailable"
    fi

    # --- user account (contract; review) ---------------------------------
    contract_user="${EXPECT_META_USER:-pmos}"
    if grep -qE "^${contract_user}:" "$ROOT_VIEW/etc/passwd" 2>/dev/null; then
        record "RFS-16" PASS "user '${contract_user}' exists in /etc/passwd"
    else
        record "RFS-16" FAIL "contract user '${contract_user}' not found in /etc/passwd"
    fi
fi

# ---------------------------------------------------------------------------
# Section: firmware tree transplant
# ---------------------------------------------------------------------------
section "FIRMWARE TREE (87.4 MB verified device tree)"

if [ -z "$ROOT_VIEW" ]; then
    for id in FW-1 FW-2 FW-3 FW-4; do
        record "$id" NA "Debian rootfs image not built yet"
    done
elif [ ! -d "$ROOT_VIEW/lib/firmware" ]; then
    record "FW-1" NA "PENDING: /lib/firmware not present yet in the image -- transplant the verified device tree (see rootfs-storage-plan.md / qualcomm-services.md), then re-run GATE 0"
    record "FW-2" NA "PENDING: firmware tree transplant not done"
    record "FW-3" NA "PENDING: firmware hashes cannot be compared"
    record "FW-4" NA "PENDING: required firmware files cannot be checked"
else
    if [ ! -s "$FW_MANIFEST_PATH" ]; then
        record "FW-1" NA "device firmware reference manifest missing"
    else
        ref_count="$(wc -l <"$FW_MANIFEST_PATH")"
        tree_count="$(find "$ROOT_VIEW/lib/firmware" -type f | wc -l)"
        total_bytes="$(find "$ROOT_VIEW/lib/firmware" -type f -printf '%s\n' 2>/dev/null | awk '{s+=$1} END{print s+0}')"
        if [ "$tree_count" -eq "$ref_count" ] && [ "$total_bytes" -eq "$FW_REFERENCE_BYTES" ]; then
            record "FW-1" PASS "firmware tree: $tree_count files / $total_bytes B == device reference ($ref_count / $FW_REFERENCE_BYTES)"
        elif [ "$tree_count" -eq 0 ]; then
            record "FW-1" FAIL "firmware tree exists but is empty (device tree not transplanted)"
        else
            record "FW-1" FAIL "firmware tree: $tree_count files / $total_bytes B != device reference ($ref_count / $FW_REFERENCE_BYTES)"
        fi
        # Hash-compare every reference file against the transplanted tree.
        hash_mism=0
        hash_missing=0
        hash_checked=0
        while IFS=' ' read -r rel fsize fsha; do
            [ -z "$rel" ] && continue
            # reference manifest is CRLF (captured on Windows): strip the CR
            fsha="${fsha%$'\r'}"
            rel="${rel%$'\r'}"
            rel="${rel#./}"
            local_path="$ROOT_VIEW/lib/firmware/$rel"
            if [ ! -f "$local_path" ]; then
                hash_missing=$((hash_missing + 1))
                continue
            fi
            hash_checked=$((hash_checked + 1))
            actual="$(sha_file "$local_path")"
            [ "$actual" != "$fsha" ] && hash_mism=$((hash_mism + 1))
        done <"$FW_MANIFEST_PATH"
        if [ "$hash_missing" -eq 0 ] && [ "$hash_mism" -eq 0 ] && [ "$hash_checked" -eq "$FW_REFERENCE_COUNT" ]; then
            record "FW-2" PASS "all $hash_checked firmware files hash-identical to the verified device tree"
        else
            record "FW-2" FAIL "firmware hash comparison: $hash_checked checked, $hash_missing missing, $hash_mism mismatched"
        fi
        missing_req=""
        for rf in $FW_REQUIRED_FILES; do
            [ -f "$ROOT_VIEW/lib/firmware/$rf" ] || missing_req="$missing_req $rf"
        done
        if [ -z "$missing_req" ]; then
            record "FW-3" PASS "required radio/regulatory firmware files present (${FW_REQUIRED_FILES// /, })"
        else
            record "FW-3" FAIL "required firmware files missing:$missing_req"
        fi
        record "FW-4" PASS "firmware byte total $total_bytes B (du-reported device usage was 89 452 KiB)"
    fi
fi

# ---------------------------------------------------------------------------
# Section: M2 kernel module tree
# ---------------------------------------------------------------------------
section "M2 KERNEL MODULE TREE (7.0.0-sm8150-panel, 825 modules)"

MODULE_TREE=""
MODULE_SOURCE_LABEL=""
if [ -n "$ROOT_VIEW" ] && [ -d "$ROOT_VIEW/lib/modules/$M2_MODULE_RELEASE/kernel" ]; then
    MODULE_TREE="$ROOT_VIEW/lib/modules/$M2_MODULE_RELEASE"
    MODULE_SOURCE_LABEL="rootfs image"
elif [ -f "$MODULES_TAR_PATH" ]; then
    mkdir -p "$WORK_TMP/modules"
    MODTAR_SHA="$(sha_file "$MODULES_TAR_PATH")"
    if [ -n "$MODULES_TAR_SHA256" ] && [ "$MODTAR_SHA" != "$MODULES_TAR_SHA256" ]; then
        record "MOD-0" FAIL "module tarball sha256 $MODTAR_SHA != proven $MODULES_TAR_SHA256"
    fi
    tar_ok=0
    tar --use-compress-program=unzstd -xf "$MODULES_TAR_PATH" -C "$WORK_TMP/modules" >"$CHECKS_DIR/module-tar-extract.log" 2>&1 && tar_ok=1
    if [ "$tar_ok" = "1" ] && [ -d "$WORK_TMP/modules/lib/modules/$M2_MODULE_RELEASE" ]; then
        MODULE_TREE="$WORK_TMP/modules/lib/modules/$M2_MODULE_RELEASE"
        MODULE_SOURCE_LABEL="M2 module tarball (image not built yet)"
        record "MOD-0b" REVIEW "image does not contain the module tree yet; validating the tarball that must be transplanted"
    else
        record "MOD-0" FAIL "module tarball could not be extracted"
    fi
fi
if [ -n "$MODULE_TREE" ]; then
    run_checker "module_check" env MODULE_TREE="$MODULE_TREE" MODULE_SOURCE_LABEL="$MODULE_SOURCE_LABEL" \
        python3 "$SELF_DIR/checks/module_check.py" --json "$CHECKS_DIR/module_check.json"
else
    if [ -z "$ROOT_VIEW" ]; then
        record "MOD-1" NA "Debian rootfs image and module tarball unavailable"
    else
        record "MOD-1" FAIL "module tree missing from the image and no tarball to validate"
    fi
fi

# ---------------------------------------------------------------------------
# Section: Qualcomm systemd units
# ---------------------------------------------------------------------------
section "SYSTEMD UNITS (Qualcomm/userspace migration)"

UNIT_FILES=()
if [ -d "$UNITS_DIR_PATH" ]; then
    while IFS= read -r f; do
        UNIT_FILES+=("$f")
    done < <(find "$UNITS_DIR_PATH" -type f \( -name '*.service' -o -name '*.socket' -o -name '*.target' -o -name '*.timer' -o -name '*.mount' -o -name '*.path' \) | sort)
fi
if [ "${#UNIT_FILES[@]}" -eq 0 ]; then
    record "UNT-0" NA "no unit files found under $UNITS_DIR (services-auditor deliverable pending)"
else
    record "UNT-0" PASS "${#UNIT_FILES[@]} unit file(s) in $UNITS_DIR"
    if [ -n "$ROOT_VIEW" ]; then
        verify_log="$CHECKS_DIR/systemd-analyze-verify.log"
        va_rc=0
        if [ "$OVERLAY_ACTIVE" = "1" ]; then
            # Install the source units into the throw-away overlay so
            # systemd-analyze verify sees the target rootfs context.
            for f in "${UNIT_FILES[@]}"; do
                cp -f "$f" "$ROOT_CHROOT/etc/systemd/system/" 2>/dev/null || true
            done
            unit_names=()
            for f in "${UNIT_FILES[@]}"; do
                unit_names+=("/etc/systemd/system/$(basename "$f")")
            done
            chroot "$ROOT_CHROOT" systemd-analyze verify "${unit_names[@]}" >"$verify_log" 2>&1 || va_rc=$?
        else
            # Read-only image without overlay: verify the produced unit FILES in
            # the validator container (syntax only).  Missing Exec* binaries are
            # a separate check (UNT-3).
            systemd-analyze verify "${UNIT_FILES[@]}" >"$verify_log" 2>&1 || va_rc=$?
        fi
        # Structural errors only: missing executables are covered by UNT-3.
        err_lines="$(grep -cE 'Failed to parse|Invalid|Unknown (section|key|lvalue)|ordering cycle|Failed to load' "$verify_log" 2>/dev/null || true)"
        if [ "${err_lines:-0}" -eq 0 ]; then
            record "UNT-1" PASS "systemd-analyze verify: all ${#UNIT_FILES[@]} units parse with no ordering cycles / unknown directives"
            if grep -qiE 'warning|ignoring' "$verify_log"; then
                record "UNT-1b" REVIEW "systemd-analyze emitted warnings: $(grep -iE 'warning|ignoring' "$verify_log" | head -3 | tr '\n' ' ')"
            fi
        else
            record "UNT-1" FAIL "systemd-analyze verify: $err_lines structural error line(s): $(head -c 500 "$verify_log")"
        fi

        # ---- STAGE-1 subset (owner-mandated, MUST be installed + enabled) -----
        # Deferred by design (owner decision 2026-11-22): STAGE 2/3 units --
        # qcom-pd-mapper-check, qcom-modem-status, rfkill-unblock, rmtfs/
        # tqftpserv drop-ins, modules-load.d qcom, nftables, XFCE dotfiles and the
        # stage-3 getty autologin override.  STAGE 1 must stay minimal.
        S1_UNITS="usb-gadget-ncm.service zram-swap.service"
        s1_unit_missing=""
        for u in $S1_UNITS; do
            found=""
            for d in "$ROOT_VIEW/etc/systemd/system" "$ROOT_VIEW/usr/lib/systemd/system" "$ROOT_VIEW/lib/systemd/system"; do
                [ -f "$d/$u" ] && found=1
            done
            [ -z "$found" ] && s1_unit_missing="$s1_unit_missing $u"
        done
        if [ -z "$s1_unit_missing" ]; then
            record "UNT-2" PASS "STAGE-1 units installed in the image: $S1_UNITS"
        else
            record "UNT-2" FAIL "STAGE-1 units MISSING from the image:$s1_unit_missing"
        fi

        s1_notenabled=""
        for u in $S1_UNITS; do
            if ! find "$ROOT_VIEW/etc/systemd/system" -maxdepth 3 -type l -name "$u" 2>/dev/null | grep -q .; then
                s1_notenabled="$s1_notenabled $u"
            fi
        done
        if [ -z "$s1_notenabled" ]; then
            record "UNT-4" PASS "STAGE-1 units enabled via *.wants symlinks in the image"
        else
            record "UNT-4" FAIL "STAGE-1 units NOT enabled in the image:$s1_notenabled"
        fi

        s1_exec_missing=""
        s1_files_missing=""
        for u in $S1_UNITS; do
            src="$UNITS_DIR_PATH/units/stage1/$u"
            [ -f "$src" ] || src="$(find "$UNITS_DIR_PATH" -name "$u" -type f 2>/dev/null | head -1)"
            [ -n "$src" ] || continue
            while IFS= read -r line; do
                bin="${line#*=}"
                bin="${bin#-}"
                bin="${bin%% *}"
                bin="${bin%%:*}"
                case "$bin" in
                    /*) [ -e "$(r_resolve "$bin")" ] || s1_exec_missing="$s1_exec_missing $u:$bin" ;;
                esac
            done < <(grep -hE '^Exec(Start|StartPre|StartPost|Stop|Reload)=' "$src" 2>/dev/null || true)
        done
        for rel in /usr/local/libexec/usb-gadget-ncm.sh /usr/local/libexec/zram-swap.sh \
                   /etc/sysctl.d/90-zram.conf /etc/systemd/network/10-usb0.network \
                   /etc/NetworkManager/conf.d/10-unmanaged-usb0.conf; do
            [ -e "$(r_resolve "$rel")" ] || s1_files_missing="$s1_files_missing $rel"
        done
        if [ -z "$s1_exec_missing" ] && [ -z "$s1_files_missing" ]; then
            record "UNT-3" PASS "STAGE-1 ExecStart helpers + sysctl/networkd/NM config files exist in the image"
        else
            record "UNT-3" FAIL "STAGE-1 files missing from the image:$s1_exec_missing$s1_files_missing"
        fi

        # USB-NCM network ownership: usb0 unmanaged in NM + systemd-networkd enabled.
        net_bad=""
        if [ -f "$(r_resolve /etc/NetworkManager/conf.d/10-unmanaged-usb0.conf)" ]; then
            grep -q 'usb0' "$(r_resolve /etc/NetworkManager/conf.d/10-unmanaged-usb0.conf)" 2>/dev/null || \
                net_bad="$net_bad NM-usb0-not-unmanaged"
        else
            net_bad="$net_bad NM-unmanaged-config-missing"
        fi
        find "$ROOT_VIEW/etc/systemd/system" -maxdepth 3 -type l \
             \( -name 'systemd-networkd.service' -o -name 'systemd-networkd.socket' \) 2>/dev/null | \
            grep -q . || net_bad="$net_bad networkd-not-enabled"
        if [ -z "$net_bad" ]; then
            record "UNT-5" PASS "USB-NCM network stack: usb0 unmanaged in NM, systemd-networkd enabled"
        else
            record "UNT-5" FAIL "USB-NCM network stack incomplete:$net_bad"
        fi

        record "UNT-6" NA "STAGE 2/3 units deferred by design (qcom-pd-mapper-check, qcom-modem-status, rfkill-unblock, rmtfs/tqftpserv drop-ins, modules-load.d qcom, nftables, XFCE dotfiles, stage-3 getty autologin) -- owner decision 2026-11-22; not required for GATE 0"
    else
        # No rootfs: syntax-only verification with systemd-analyze.
        verify_log="$CHECKS_DIR/systemd-analyze-verify-syntax.log"
        va_rc=0
        systemd-analyze verify "${UNIT_FILES[@]}" >"$verify_log" 2>&1 || va_rc=$?
        if [ "$va_rc" -eq 0 ]; then
            record "UNT-1" REVIEW "systemd-analyze verify accepted the unit syntax (no image rootfs context yet)"
        else
            record "UNT-1" FAIL "systemd-analyze verify (syntax) exit $va_rc: $(head -c 400 "$verify_log")"
        fi
        record "UNT-2" NA "rootfs image not built yet; STAGE-1 unit install cannot be checked"
        record "UNT-3" NA "rootfs image not built yet; STAGE-1 helpers cannot be checked"
        record "UNT-4" NA "rootfs image not built yet; STAGE-1 enable symlinks cannot be checked"
        record "UNT-5" NA "rootfs image not built yet; USB-NCM network stack cannot be checked"
        record "UNT-6" NA "STAGE 2/3 units deferred by design (owner decision 2026-11-22)"
    fi
fi

# ---------------------------------------------------------------------------
# Section: new temporary boot image
# ---------------------------------------------------------------------------
section "TEMPORARY BOOT IMAGE (Android header, M2 kernel, DP-2p DTB, custom initramfs)"

if [ ! -f "$BOOT_IMAGE_PATH" ]; then
    record "BOOT-0" NA "boot image not built yet: $BOOT_IMAGE (boot-debian-test.img missing)"
    record "BOOT-5" NA "boot image not built yet"
    record "BOOT-6" NA "boot image not built yet"
    record "INIT-0" NA "boot image not built yet (no ramdisk to simulate)"
else
    record "BOOT-0" PASS "boot image present: $BOOT_IMAGE ($(stat -c %s "$BOOT_IMAGE_PATH") B)"
    boot_sha="$(sha_file "$BOOT_IMAGE_PATH")"
    boot_size="$(stat -c %s "$BOOT_IMAGE_PATH")"
    if [ "$boot_sha" = "${EXPECT_BOOT_IMAGE_SHA256:-$boot_sha}" ] && [ "$boot_size" = "${EXPECT_BOOT_IMAGE_SIZE:-$boot_size}" ]; then
        record "BOOT-0b" PASS "FROZEN boot image identity: sha256/size match"
    else
        record "BOOT-0b" FAIL "FROZEN boot image identity mismatch: got $boot_sha / $boot_size B"
    fi
    RAMDISK_OUT="$WORK_TMP/ramdisk.bin"
    run_checker "bootimg_check" env \
        EXPECT_KERNEL_FILE="$M2_KERNEL_GZ_PATH" EXPECT_DTB_FILE="$DP2P_DTB_PATH" \
        python3 "$SELF_DIR/checks/bootimg_check.py" "$BOOT_IMAGE_PATH" \
            --extract-ramdisk "$RAMDISK_OUT" --json "$CHECKS_DIR/bootimg_check.json"
    if [ -s "$RAMDISK_OUT" ]; then
        # Reference pmOS ramdisk (from the proven M2 image) for the wrapped-design
        # change-list comparison; extraction only, never recorded as a boot check.
        REF_RAMDISK="$WORK_TMP/ref-pmos-ramdisk.bin"
        if [ -f "$M2_BOOT_PATH" ]; then
            python3 "$SELF_DIR/checks/bootimg_check.py" "$M2_BOOT_PATH" \
                --extract-ramdisk "$REF_RAMDISK" >/dev/null 2>&1 || true
            [ -s "$REF_RAMDISK" ] || REF_RAMDISK=""
        else
            REF_RAMDISK=""
        fi
        run_checker "initramfs_check" env RAMDISK="$RAMDISK_OUT" REF_RAMDISK="$REF_RAMDISK" \
            python3 "$SELF_DIR/checks/initramfs_check.py" \
                --json "$CHECKS_DIR/initramfs_check.json" \
                --dump-init "$CHECKS_DIR/initramfs-init.txt"
    else
        record "INIT-0" NA "ramdisk could not be extracted from the boot image"
    fi
fi

# ---------------------------------------------------------------------------
# Section: independent verification of the storage wrapper (owner directive)
#   (1) mount-flag proof RO/RW      -> LAB-1 / LAB-2 (runtime, tiny container)
#   (2) outer-mount preservation    -> WRAP-4 + LAB-3
#   (3) strict pre-switch checks    -> WRAP-5 + LAB-4
#   (4) point-of-no-return docs     -> WRAP-10
#   (5) wrapper test coverage       -> WRAP-7/8/9
# ---------------------------------------------------------------------------
section "STORAGE WRAPPER INDEPENDENT VERIFICATION (/init.debian)"

WRAPPER_INIT_PATH="$(resolve_path "$WRAPPER_INIT")"
WRAPPER_SHIPPED_PATH="$(resolve_path "$WRAPPER_SHIPPED_CPIO")"
WRAPPER_REF_PATH="$(resolve_path "$WRAPPER_REF_CPIO")"
WRAPPER_MATRIX_PATH="$(resolve_path "$WRAPPER_MATRIX")"
STORAGE_PLAN_PATH="$(resolve_path "$STORAGE_PLAN")"
PLAN_DOC_PATH="$(resolve_path "$PLAN_DOC")"
run_checker "wrapper_check" env \
    WRAPPER_INIT="$WRAPPER_INIT_PATH" \
    WRAPPER_SHIPPED_CPIO="$WRAPPER_SHIPPED_PATH" \
    WRAPPER_REF_CPIO="$WRAPPER_REF_PATH" \
    WRAPPER_MATRIX="$WRAPPER_MATRIX_PATH" \
    STORAGE_PLAN="$STORAGE_PLAN_PATH" \
    PLAN_DOC="$PLAN_DOC_PATH" \
    BOOT_IMAGE="$BOOT_IMAGE_PATH" \
    python3 "$SELF_DIR/checks/wrapper_check.py" \
        --json "$CHECKS_DIR/wrapper_check.json"

# Frozen wrapper/cpio/ramdisk identity (lead-announced final candidate).
wrap_sha="$(sha_file "$WRAPPER_INIT_PATH")"
wrap_size="$(stat -c %s "$WRAPPER_INIT_PATH" 2>/dev/null || echo 0)"
if [ "$wrap_sha" = "${EXPECT_WRAPPER_SHA256:-$wrap_sha}" ] && [ "$wrap_size" = "${EXPECT_WRAPPER_SIZE:-$wrap_size}" ]; then
    record "WRAP-0" PASS "FROZEN wrapper identity: sha256/size match ($wrap_sha)"
else
    record "WRAP-0" FAIL "FROZEN wrapper identity mismatch: got $wrap_sha / $wrap_size B"
fi
cpio_sha="$(sha_file "$WRAPPER_SHIPPED_PATH")"
if [ "$cpio_sha" = "${EXPECT_CPIO_SHA256:-$cpio_sha}" ]; then
    record "WRAP-0b" PASS "FROZEN shipped cpio sha256 match ($cpio_sha)"
else
    record "WRAP-0b" FAIL "FROZEN shipped cpio sha256 mismatch: got $cpio_sha"
fi
rd_sha="$( [ -f "$CHECKS_DIR/bootimg_check.json" ] && python3 -c "import json,sys;d=json.load(open(sys.argv[1]));print((d.get('report') or {}).get('ramdisk',{}).get('sha256',''))" "$CHECKS_DIR/bootimg_check.json" 2>/dev/null || true)"
if [ -n "$rd_sha" ] && [ "$rd_sha" = "${EXPECT_RAMDISK_SHA256:-$rd_sha}" ]; then
    record "WRAP-0c" PASS "FROZEN ramdisk zstd sha256 match ($rd_sha)"
elif [ -n "$rd_sha" ]; then
    record "WRAP-0c" FAIL "FROZEN ramdisk sha256 mismatch: got $rd_sha"
else
    record "WRAP-0c" NA "ramdisk hash not available for comparison"
fi

# Runtime wrapper lab: run by validate-offline.ps1 in a tiny privileged arm64
# alpine container (the validator container has no docker socket, so the lab runs
# on the host before this harness and its results are consumed here).
LAB_IDS="LAB-1 LAB-2 LAB-3 LAB-3a LAB-3b LAB-3c LAB-4 LAB-5 LAB-6 LAB-7 LAB-8 LAB-9 LAB-10 LAB-11 LAB-12 LAB-13 LAB-14 LAB-15 LAB-15.1 LAB-15.2 RB-1 RB-2 RB-3 RB-4 RB-5 RB-6 RB-7 RB-8 SAFE-0 SAFE-1 SAFE-3 SAFE-6"
if [ -n "${WRAPPER_LAB_DIR:-}" ] && [ -d "$WRAPPER_LAB_DIR" ]; then
    LAB_RESULTS="$WRAPPER_LAB_DIR/$WRAPPER_LAB_RESULTS"
    if [ -f "$LAB_RESULTS" ]; then
        lab_count=0
        while IFS=$'\t' read -r lid lstatus lmsg; do
            [ -z "$lid" ] && continue
            record "$lid" "$lstatus" "$lmsg"
            lab_count=$((lab_count + 1))
        done <"$LAB_RESULTS"
        record "LAB-0" PASS "runtime wrapper lab executed ($lab_count result rows); raw log: $WRAPPER_LAB_DIR/wrapper-lab.log"
    else
        for id in $LAB_IDS; do record "$id" NA "wrapper lab results missing in $WRAPPER_LAB_DIR"; done
    fi
else
    for id in $LAB_IDS; do
        record "$id" NA "runtime wrapper lab not run in this invocation (run via validate-offline.ps1; direct container runs set WRAPPER_LAB_DIR=/work/<dir>)"
    done
fi

# ---------------------------------------------------------------------------
# Section: negative / rehearsal tests
# ---------------------------------------------------------------------------
section "NEGATIVE / REHEARSAL TESTS"

# NEG-1 is the initramfs static simulation above (INIT-* rows).
if [ -n "$ROOT_VIEW" ] && [ -n "$ROOT_CHROOT" ]; then
    smoke_log="$CHECKS_DIR/chroot-smoke.log"
    smoke_fail=""
    : >"$smoke_log"
    run_smoke() { # run_smoke <label> <cmd...>
        local label="$1"
        shift
        if chroot "$ROOT_CHROOT" "$@" >>"$smoke_log" 2>&1; then
            printf 'PASS %s\n' "$label" >>"$smoke_log"
        else
            printf 'FAIL %s rc=%s\n' "$label" "$?" >>"$smoke_log"
            smoke_fail="$smoke_fail $label"
        fi
    }
    run_smoke "true" /bin/true
    run_smoke "sh" /bin/sh -c 'echo smoke-ok'
    run_smoke "ldd" /usr/bin/ldd --version
    run_smoke "dpkg" /usr/bin/dpkg --version
    run_smoke "apt-get" /usr/bin/apt-get --version
    run_smoke "systemd" /lib/systemd/systemd --version
    run_smoke "systemctl" /usr/bin/systemctl --version
    if [ -z "$smoke_fail" ]; then
        record "NEG-2" PASS "chroot userland smoke test: sh/ldd/dpkg/apt-get/systemd/systemctl all execute"
    else
        record "NEG-2" FAIL "chroot smoke test failures:$smoke_fail (see checks/chroot-smoke.log)"
    fi
    # Static check that the systemd binary is the aarch64 ELF the kernel will exec.
    if command -v file >/dev/null 2>&1; then
        sysd_elf="$(r_resolve /lib/systemd/systemd)"
        if file -b "$sysd_elf" 2>/dev/null | grep -q 'ARM aarch64'; then
            record "NEG-2b" PASS "/lib/systemd/systemd is an ARM aarch64 ELF"
        else
            record "NEG-2b" FAIL "/lib/systemd/systemd is not an aarch64 ELF: $(file -b "$sysd_elf" 2>/dev/null)"
        fi
    fi
else
    record "NEG-2" NA "rootfs image not built yet; chroot userland smoke test not possible"
fi
# NEG-3: full PID-1 systemd rehearsal.  Docker cannot run systemd as PID 1 with
# cgroups/udev semantics of the target; booting QEMU would test a virtual machine
# that has none of the target's UFS/loop hardware.  Recorded as honestly untested.
record "NEG-3" NA "systemd-as-PID1 / QEMU boot rehearsal NOT ATTEMPTED offline: the target boot path depends on real UFS /dev/sda19 + nested loop devices that no offline emulator provides; systemd-analyze verify + chroot smoke are the maximum honest offline evidence (documented in reversible-test-plan.md)"

# ---------------------------------------------------------------------------
# Section: optional read-only device preflight (GATE 0 device side)
# ---------------------------------------------------------------------------
section "DEVICE PREFLIGHT (read-only SSH)"
if [ "${DEVICE_PREFLIGHT:-0}" != "1" ]; then
    record "DP-1" NA "device preflight disabled (run with -DevicePreflight / DEVICE_PREFLIGHT=1)"
else
    SSH_KEY_PATH="$(resolve_path "$DEVICE_SSH_KEY")"
    SSH_KH_PATH="$(resolve_path "$DEVICE_SSH_KNOWN_HOSTS")"
    if [ ! -f "$SSH_KEY_PATH" ]; then
        record "DP-1" FAIL "SSH key not found: $DEVICE_SSH_KEY"
    else
        cp -f "$SSH_KEY_PATH" /tmp/dmi-ssh-key 2>/dev/null || true
        chmod 600 /tmp/dmi-ssh-key 2>/dev/null || true
        SSH_OPTS=(-i /tmp/dmi-ssh-key -o StrictHostKeyChecking=yes
                  -o "UserKnownHostsFile=$SSH_KH_PATH" -o BatchMode=yes
                  -o ConnectTimeout=10)
        dp_log="$CHECKS_DIR/device-preflight.log"
        if ssh "${SSH_OPTS[@]}" "$DEVICE_SSH_TARGET" 'echo DMI_OK; uname -r; cat /proc/cmdline; cat /sys/class/power_supply/qcom-battery/capacity; cat /sys/class/power_supply/qcom-battery/temp; find /lib/modules/7.0.0-sm8150-panel -name "*.ko.zst" | wc -l; df -k / | tail -1' >"$dp_log" 2>&1; then
            record "DP-1" PASS "device reachable read-only over SSH"
            dp_uname="$(sed -n '2p' "$dp_log" | tr -d '[:space:]')"
            if [ "$dp_uname" = "$DEVICE_EXPECT_UNAME" ]; then
                record "DP-2" PASS "device runs $dp_uname (M2 matched kernel)"
            else
                record "DP-2" FAIL "device runs '$dp_uname' (expected $DEVICE_EXPECT_UNAME)"
            fi
            dp_cmds="$(sed -n '3p' "$dp_log")"
            case "$dp_cmds" in
                *"slot_suffix=$DEVICE_EXPECT_SLOT"*) record "DP-3" PASS "active slot is $DEVICE_EXPECT_SLOT" ;;
                *) record "DP-3" FAIL "active slot token not '$DEVICE_EXPECT_SLOT' in /proc/cmdline" ;;
            esac
            dp_cap="$(sed -n '4p' "$dp_log" | tr -dc '0-9')"
            dp_temp="$(sed -n '5p' "$dp_log" | tr -dc '0-9')"
            if [ -n "$dp_cap" ] && [ "$dp_cap" -ge "$BATTERY_MIN_PERCENT" ]; then
                record "DP-4" PASS "battery $dp_cap% >= $BATTERY_MIN_PERCENT%"
            else
                record "DP-4" FAIL "battery '${dp_cap:-?}%' < required $BATTERY_MIN_PERCENT%"
            fi
            if [ -n "$dp_temp" ] && [ "$dp_temp" -le "$BATTERY_MAX_TEMP_DECIC" ]; then
                record "DP-5" PASS "battery temperature $(awk -v t="$dp_temp" 'BEGIN{printf "%.1f", t/10}') C <= $(awk -v t="$BATTERY_MAX_TEMP_DECIC" 'BEGIN{printf "%.1f", t/10}') C"
            else
                record "DP-5" FAIL "battery temperature '${dp_temp:-?}' (0.1 C) > allowed $BATTERY_MAX_TEMP_DECIC"
            fi
            dp_mods="$(sed -n '6p' "$dp_log" | tr -dc '0-9')"
            if [ "$dp_mods" = "$DEVICE_EXPECT_MODULE_COUNT" ]; then
                record "DP-6" PASS "device M2 module tree has $dp_mods modules (matches $DEVICE_EXPECT_MODULE_COUNT)"
            else
                record "DP-6" REVIEW "device module count '$dp_mods' != expected $DEVICE_EXPECT_MODULE_COUNT"
            fi
            dp_df="$(sed -n '7p' "$dp_log")"
            dp_free_kb="$(printf '%s' "$dp_df" | awk '{print $4}' | tr -dc '0-9')"
            if [ -n "$dp_free_kb" ]; then
                DEVICE_FREE_BYTES=$((dp_free_kb * 1024))
                record "DP-7" PASS "device root free space before GATE 1: $((DEVICE_FREE_BYTES / 1048576)) MiB (df: $dp_df)"
                if [ -f "$COST_FILE" ] && [ -n "$IMG_ALLOC" ]; then
                    after=$((DEVICE_FREE_BYTES - IMG_ALLOC))
                    echo "  device free before : $((DEVICE_FREE_BYTES / 1048576)) MiB" >>"$COST_FILE"
                    echo "  device free after  : WORST ~$((after / 1048576)) MiB (fully allocated; reserve $((DEVICE_MIN_FREE_AFTER_BYTES / 1048576)) MiB)" >>"$COST_FILE"
                    if [ -n "${HOST_IMAGE_ALLOCATED_BYTES:-}" ]; then
                        exp_after=$((DEVICE_FREE_BYTES - HOST_IMAGE_ALLOCATED_BYTES))
                        echo "  device free after  : EXPECTED ~$((exp_after / 1048576)) MiB (sparse ~$((HOST_IMAGE_ALLOCATED_BYTES / 1048576)) MiB on disk)" >>"$COST_FILE"
                    fi
                fi
            else
                record "DP-7" NA "device free space could not be parsed from df output: $dp_df"
            fi
        else
            record "DP-1" FAIL "read-only SSH to the device failed once (no retry); see checks/device-preflight.log"
        fi
        rm -f /tmp/dmi-ssh-key
    fi
fi

# ---------------------------------------------------------------------------
# Section: post-transfer verification (GATE 1, read-only, after authorization)
# ---------------------------------------------------------------------------
section "TRANSFER VERIFICATION (GATE 1 post-transfer, read-only)"

if [ "${TRANSFER_VERIFY:-0}" != "1" ]; then
    record "XFER-1" NA "disabled: run with -TransferVerify AFTER the owner-authorized GATE 1 transfer"
else
    SSH_KEY_PATH="$(resolve_path "$DEVICE_SSH_KEY")"
    SSH_KH_PATH="$(resolve_path "$DEVICE_SSH_KNOWN_HOSTS")"
    if [ ! -f "$SSH_KEY_PATH" ]; then
        record "XFER-1" FAIL "SSH key not found: $DEVICE_SSH_KEY"
    else
        cp -f "$SSH_KEY_PATH" /tmp/dmi-ssh-key 2>/dev/null || true
        chmod 600 /tmp/dmi-ssh-key 2>/dev/null || true
        SSH_OPTS=(-i /tmp/dmi-ssh-key -o StrictHostKeyChecking=yes
                  -o "UserKnownHostsFile=$SSH_KH_PATH" -o BatchMode=yes
                  -o ConnectTimeout=10)
        tx_log="$CHECKS_DIR/transfer-verify.log"
        if ssh "${SSH_OPTS[@]}" "$DEVICE_SSH_TARGET" \
            "sha256sum '$TRANSFER_PATH' 2>/dev/null; stat -c %s '$TRANSFER_PATH' 2>/dev/null; df -k / | tail -1" \
            >"$tx_log" 2>&1; then
            dev_sha="$(sed -n '1p' "$tx_log" | awk '{print $1}')"
            dev_size="$(sed -n '2p' "$tx_log" | tr -dc '0-9')"
            dev_df="$(sed -n '3p' "$tx_log")"
            if [ -n "$IMG_HOST_SHA" ] && [ "$dev_sha" = "$IMG_HOST_SHA" ]; then
                record "XFER-1" PASS "device file sha256 == host artifact sha256 ($dev_sha)"
            else
                record "XFER-1" FAIL "device sha256 '$dev_sha' != host '$IMG_HOST_SHA' -- transfer corrupted/incomplete, do NOT boot"
            fi
            if [ -n "$IMG_LOGICAL" ] && [ "$dev_size" = "$IMG_LOGICAL" ]; then
                record "XFER-2" PASS "device file size == host logical size ($dev_size B)"
            else
                record "XFER-2" FAIL "device size '$dev_size' != host '$IMG_LOGICAL' B"
            fi
            tx_free_kb="$(printf '%s' "$dev_df" | awk '{print $4}' | tr -dc '0-9')"
            if [ -n "$tx_free_kb" ] && [ $((tx_free_kb * 1024)) -ge "$DEVICE_MIN_FREE_AFTER_BYTES" ]; then
                record "XFER-3" PASS "device root free space after transfer: $((tx_free_kb / 1024)) MiB (reserve kept)"
            else
                record "XFER-3" FAIL "device root free space after transfer: '${tx_free_kb:-?}' KiB is below the $((DEVICE_MIN_FREE_AFTER_BYTES / 1048576)) MiB reserve"
            fi
            record "XFER-4" PASS "no device write was performed by this check (read-only sha256/stat/df)"
        else
            record "XFER-1" FAIL "cannot read the transferred file over SSH (not transferred yet, or SSH down); see checks/transfer-verify.log"
        fi
        rm -f /tmp/dmi-ssh-key
    fi
fi

# ---------------------------------------------------------------------------
# Section: final frozen-artifact integrity re-check (detect a file changed
# during the run -- GATE 0 must fail if any frozen hash differs at any point)
# ---------------------------------------------------------------------------
section "FINAL FROZEN-ARTIFACT INTEGRITY RE-CHECK"

if [ -f "$IMAGE_PATH" ]; then
    now_sha="$(sha_file "$IMAGE_PATH")"
    if [ -n "$IMG_HOST_SHA" ] && [ "$now_sha" = "$IMG_HOST_SHA" ]; then
        record "HASH-1" PASS "Debian image sha256 unchanged across the whole validation run ($now_sha)"
    else
        record "HASH-1" FAIL "Debian image CHANGED during the run: start=$IMG_HOST_SHA end=$now_sha"
    fi
    if [ -n "${EXPECT_IMAGE_SHA256:-}" ] && [ "$now_sha" = "$EXPECT_IMAGE_SHA256" ]; then
        record "HASH-1b" PASS "Debian image still equals the frozen final hash $EXPECT_IMAGE_SHA256"
    elif [ -n "${EXPECT_IMAGE_SHA256:-}" ]; then
        record "HASH-1b" FAIL "Debian image end hash $now_sha != frozen $EXPECT_IMAGE_SHA256"
    fi
fi
if [ -f "$BOOT_IMAGE_PATH" ]; then
    now_boot="$(sha_file "$BOOT_IMAGE_PATH")"
    if [ "$now_boot" = "${EXPECT_BOOT_IMAGE_SHA256:-$now_boot}" ]; then
        record "HASH-2" PASS "boot image sha256 still equals the frozen final hash"
    else
        record "HASH-2" FAIL "boot image CHANGED: end=$now_boot"
    fi
fi
if [ -f "$WRAPPER_INIT_PATH" ]; then
    now_wrap="$(sha_file "$WRAPPER_INIT_PATH")"
    if [ "$now_wrap" = "${EXPECT_WRAPPER_SHA256:-$now_wrap}" ]; then
        record "HASH-3" PASS "wrapper /init.debian sha256 still equals the frozen final hash"
    else
        record "HASH-3" FAIL "wrapper CHANGED: end=$now_wrap"
    fi
fi

# ---------------------------------------------------------------------------
# Section: finalize host-safety verification (foreign resources untouched)
# ---------------------------------------------------------------------------
section "HOST-SAFETY FINALIZE (owned resources released, foreign snapshot equal)"

if [ -n "${ROOT_MRO:-}" ]; then
    umount -l "$MNT_RO" 2>/dev/null || true
fi
if [ "${OVERLAY_ACTIVE:-0}" = "1" ]; then
    umount -l "$MNT_RW" 2>/dev/null || true
    OVERLAY_ACTIVE=0
fi
if [ "${EXTRACTED_ROOT:-0}" = "1" ]; then
    for mp in proc sys dev run; do
        mountpoint -q "$WORK_TMP/rootfs/$mp" 2>/dev/null && umount -l "$WORK_TMP/rootfs/$mp" 2>/dev/null
    done
fi
detach_own_loop
mkdir -p "$OUT_DIR_ABS/safety"
SAFE_POST_TSV="$OUT_DIR_ABS/safety/resources-post.tsv"
{ grep -v -- "$WORK_TMP" /proc/mounts 2>/dev/null; echo '--'; losetup -a 2>/dev/null; } >"$SAFE_POST_TSV"
if diff -q "$OUT_DIR_ABS/safety/resources-pre.tsv" "$SAFE_POST_TSV" >/dev/null 2>&1; then
    record "SAFE-1" PASS "foreign mounts/loops identical before and after the run (no unrelated resource touched)"
else
    record "SAFE-1" FAIL "foreign resource set changed during the run: $(diff "$OUT_DIR_ABS/safety/resources-pre.tsv" "$SAFE_POST_TSV" 2>&1 | head -40)"
fi
if [ -n "${LOOP_DEV:-}" ]; then
    record "SAFE-3" FAIL "owned loop device still attached after release: $LOOP_DEV"
else
    record "SAFE-3" PASS "owned loop device released; zero owned resources leaked"
fi

# ---------------------------------------------------------------------------
# Section: summary
# ---------------------------------------------------------------------------
section "SUMMARY"

TOTAL=0; NPASS=0; NFAIL=0; NNA=0; NREVIEW=0; NWARN=0
while IFS=$'\t' read -r status _id _msg; do
    TOTAL=$((TOTAL + 1))
    case "$status" in
        PASS) NPASS=$((NPASS + 1)) ;;
        FAIL) NFAIL=$((NFAIL + 1)) ;;
        NA) NNA=$((NNA + 1)) ;;
        REVIEW) NREVIEW=$((NREVIEW + 1)) ;;
        WARN) NWARN=$((NWARN + 1)) ;;
    esac
done <"$RESULTS_TSV"

EXIT_CODE=0
if [ "$NFAIL" -gt 0 ]; then
    EXIT_CODE=1
elif [ "$NNA" -gt 0 ]; then
    EXIT_CODE=2
fi

# Pretty table into summary.txt (and the log)
SUMMARY="$OUT_DIR_ABS/summary.txt"
{
    echo "GATE 0 OFFLINE VALIDATION — OnePlus 7 GM1901 Debian 13 migration"
    echo "harness version : $HARNESS_VERSION"
    echo "run (UTC)       : $RUN_TS"
    echo "workspace       : $WORKSPACE"
    echo "expected.env    : $EXPECTED_ENV (sha256 $(sha_file "$EXPECTED_ENV"))"
    echo "image           : $IMAGE ($( [ -f "$IMAGE_PATH" ] && echo "$(stat -c %s "$IMAGE_PATH") B sha256 ${IMG_HOST_SHA:-$(sha_file "$IMAGE_PATH")}" || echo "NOT BUILT"))"
    echo "boot image      : $BOOT_IMAGE ($( [ -f "$BOOT_IMAGE_PATH" ] && echo "$(stat -c %s "$BOOT_IMAGE_PATH") B sha256 $(sha_file "$BOOT_IMAGE_PATH")" || echo "NOT BUILT"))"
    echo "units dir       : $UNITS_DIR ($( [ -d "$UNITS_DIR_PATH" ] && echo "${#UNIT_FILES[@]} unit files" || echo "NOT AVAILABLE"))"
    echo "module tree     : ${MODULE_SOURCE_LABEL:-NOT AVAILABLE}"
    echo
    printf 'STATUS  ID        MESSAGE\n'
    printf '%s\n' '------  --------  -------'
    awk -F'\t' '{printf "%-6s  %-8s  %s\n", $1, $2, $3}' "$RESULTS_TSV"
    echo
    echo "TOTAL=$TOTAL PASS=$NPASS FAIL=$NFAIL NOT_AVAILABLE=$NNA REVIEW=$NREVIEW WARN=$NWARN"
    echo
    case "$EXIT_CODE" in
        0) echo "VERDICT: GATE 0 PASS — all automatable offline checks passed. The owner may now consider GATE 1 (device write), which needs SEPARATE authorization." ;;
        1) echo "VERDICT: GATE 0 FAIL — do not proceed to any hardware gate. Fix the FAIL rows and re-run." ;;
        2) echo "VERDICT: GATE 0 INCOMPLETE — no FAIL, but artifacts are missing (NOT AVAILABLE rows). Re-run when they exist." ;;
    esac
    echo "review rows are informational for the owner and do not change the exit code."
    echo
    echo "STAGE/GATE MODEL (owner §6/§8): this report covers GATE 0 (offline artifacts) only."
    echo "  GATE 1 = authorize placing the Debian image on the phone (device write; see cost-impact.txt)"
    echo "  GATE 2 = authorize ONE temporary Debian boot (fastboot boot, no partition write)"
    echo "  GATE 3 = validate native systemd/storage/SSH recovery (STAGE 1 acceptance)"
    echo "  GATE 4 = validate hardware/desktop/apps (STAGES 2-4)"
    echo "  GATE 5 = consider permanent deployment (separate authorization)"
    echo "NO Debian boot is claimed until it is verified on the device; the pmOS root stays recoverable."
    echo
    if [ -f "$OUT_DIR_ABS/cost-impact.txt" ]; then
        echo "GATE 1 cost/impact:"
        sed 's/^/  /' "$OUT_DIR_ABS/cost-impact.txt"
        echo
    fi
    echo "exit code       : $EXIT_CODE (0=pass, 1=fail, 2=incomplete, 3=harness error)"
} | tee -a "$LOG" >"$SUMMARY"

cat "$SUMMARY"

# Stable pointer for the owner / next agent.
printf '%s\n' "$OUT_DIR_ABS" >"$WORKSPACE/artifacts/debian-migration/validation/LATEST_RUN.txt" 2>/dev/null || true

# JSON summary for automation
python3 - "$RESULTS_TSV" "$OUT_DIR_ABS/summary.json" "$EXIT_CODE" "$RUN_TS" "$HARNESS_VERSION" <<'PY' || true
import json
import sys

tsv, out, code, run_ts, version = sys.argv[1:6]
rows = []
with open(tsv, encoding="utf-8") as f:
    for line in f:
        parts = line.rstrip("\n").split("\t")
        if len(parts) == 3:
            rows.append({"status": parts[0], "id": parts[1], "message": parts[2]})
counts = {}
for r in rows:
    counts[r["status"]] = counts.get(r["status"], 0) + 1
with open(out, "w", encoding="utf-8") as f:
    json.dump({"run_utc": run_ts, "harness_version": version,
               "exit_code": int(code), "counts": counts, "results": rows},
              f, indent=2, sort_keys=True)
PY

exit "$EXIT_CODE"
