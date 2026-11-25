#!/usr/bin/env bash
# Offline kernel build for the GM1901 subsystem bring-up
# (audio, sensors/brightness, modem, cameras).
#
# The kernel tree lives in a Docker volume (native Linux filesystem) because a
# full 7.0 build over a Windows bind mount is dominated by per-file I/O. The
# tree is seeded once from build/kernel-src.tar, patches are applied there, and
# only the resulting artifacts are copied back to the repository.
#
# Usage:
#   tools/bringup/build_kernel.sh [--src-tar FILE] [--volume NAME] [--out DIR]
#                                 [--jobs N] [--base-config FILE]
#                                 [--fragment FILE] [--localversion STR]
#                                 [--fresh] [--no-patches]
#
# Defaults:
#   src tar        build/kernel-src.tar   (create: tar -cf build/kernel-src.tar -C build/kernel-src .)
#   volume         gm1901-kbuild
#   out            build/bringup-kernel
#   base config    build/matched/config-panel-matched.aarch64
#   fragment       tools/bringup/config-fragment.aarch64
#   localversion   -sm8150-subsys
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

VOLUME="gm1901-kbuild"
SRC_TAR="build/kernel-src.tar"
OUT="build/bringup-kernel"
JOBS="8"
BASE_CONFIG="build/matched/config-panel-matched.aarch64"
FRAGMENT="tools/bringup/config-fragment.aarch64"
LOCALVERSION="-sm8150-subsys"
FRESH=0
APPLY_PATCHES=1
DOCKER_IMAGE="pmos-kbuild:7.0"

while [ $# -gt 0 ]; do
    case "$1" in
        --src-tar) SRC_TAR="$2"; shift 2 ;;
        --volume) VOLUME="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        --jobs) JOBS="$2"; shift 2 ;;
        --base-config) BASE_CONFIG="$2"; shift 2 ;;
        --fragment) FRAGMENT="$2"; shift 2 ;;
        --localversion) LOCALVERSION="$2"; shift 2 ;;
        --fresh) FRESH=1; shift ;;
        --no-patches) APPLY_PATCHES=0; shift ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

mkdir -p "$OUT"
docker volume create "$VOLUME" >/dev/null

if [ "$FRESH" = "1" ] || ! docker run --rm -v "$VOLUME:/build" "$DOCKER_IMAGE" \
        test -f /build/src/Makefile 2>/dev/null; then
    if [ ! -f "$SRC_TAR" ]; then
        echo "source tarball missing: $SRC_TAR" >&2
        echo "create it with: tar -cf build/kernel-src.tar -C build/kernel-src ." >&2
        exit 1
    fi
    echo "=== seeding kernel tree into volume $VOLUME from $SRC_TAR ==="
    docker run --rm -v "$VOLUME:/build" -v "$ROOT:/w:ro" "$DOCKER_IMAGE" \
        bash -c 'rm -rf /build/src && mkdir -p /build/src && tar -xf /w/'"$SRC_TAR"' -C /build/src'
fi

echo "=== building in $DOCKER_IMAGE (volume $VOLUME, $JOBS jobs) ==="
PATCH_FLAG=""
[ "$APPLY_PATCHES" = "1" ] || PATCH_FLAG="--no-patches"
docker run --rm \
    -v "$VOLUME:/build" -v "$ROOT:/w" \
    -e BRINGUP_INSIDE=1 -e REPO=/w \
    "$DOCKER_IMAGE" bash /w/tools/bringup/build_kernel_inside.sh \
        --src /build/src --out /build/out --jobs "$JOBS" \
        --base-config "/w/$BASE_CONFIG" --fragment "/w/$FRAGMENT" \
        --localversion "$LOCALVERSION" $PATCH_FLAG

echo "=== copying artifacts from volume to $OUT ==="
mkdir -p "$OUT"
docker run --rm -v "$VOLUME:/build" -v "$ROOT/$OUT:/out" "$DOCKER_IMAGE" \
    bash -c 'mkdir -p /out && cp -a /build/out/. /out/'
echo "BUILD_EVIDENCE=$OUT"
