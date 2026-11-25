#!/usr/bin/env bash
# In-container part of tools/bringup/build_kernel.sh.
# Runs inside the pmos-kbuild:7.0 container with:
#   BRINGUP_INSIDE=1  REPO=/w (repository bind mount)
#   --src /build/src  --out /build/out
set -euo pipefail

INSIDE="${BRINGUP_INSIDE:-0}"
if [ "$INSIDE" != "1" ]; then
    echo "run tools/bringup/build_kernel.sh on the host instead" >&2
    exit 2
fi

REPO="${REPO:-/w}"
SRC="/build/src"
OUT="/build/out"
JOBS="8"
BASE_CONFIG="$REPO/build/matched/config-panel-matched.aarch64"
FRAGMENT="$REPO/tools/bringup/config-fragment.aarch64"
LOCALVERSION="-sm8150-subsys"
APPLY_PATCHES=1

while [ $# -gt 0 ]; do
    case "$1" in
        --src) SRC="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        --jobs) JOBS="$2"; shift 2 ;;
        --base-config) BASE_CONFIG="$2"; shift 2 ;;
        --fragment) FRAGMENT="$2"; shift 2 ;;
        --localversion) LOCALVERSION="$2"; shift 2 ;;
        --no-patches) APPLY_PATCHES=0; shift ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

mkdir -p "$OUT"

# Always leave the build logs behind, even when the build fails.
trap 'cp -f /tmp/build.log "$OUT/build.log" 2>/dev/null || true; \
      cp -f /tmp/olddefconfig.log "$OUT/olddefconfig.log" 2>/dev/null || true' EXIT

if [ "$APPLY_PATCHES" = "1" ] && [ -f "$REPO/patches/kernel/series" ]; then
    echo "=== applying subsystem kernel patches to $SRC ==="
    python3 "$REPO/tools/bringup/apply_kernel_patches.py" \
        --target "$SRC" --out "$OUT" --series "$REPO/patches/kernel/series"
else
    echo "=== patch series skipped ==="
fi

echo "=== configuring $SRC ==="
cd "$SRC"
# Windows tar loses POSIX exec bits; restore them before Kbuild runs.
chmod -R u+x "$SRC" 2>/dev/null || true
chmod +x scripts/config scripts/setlocalversion 2>/dev/null || true
cp "$BASE_CONFIG" .config
if [ -s "$FRAGMENT" ]; then
    while IFS= read -r line; do
        case "$line" in
            ""|"#"*) continue ;;
            CONFIG_*=y)  bash ./scripts/config --file .config --enable  "${line%%=*}" ;;
            CONFIG_*=m)  bash ./scripts/config --file .config --module  "${line%%=*}" ;;
            "# CONFIG_"*" is not set")
                bash ./scripts/config --file .config --disable "$(printf '%s' "$line" | sed -e 's/^# //' -e 's/ is not set$//')" ;;
        esac
    done < "$FRAGMENT"
fi
bash ./scripts/config --file .config --set-str LOCALVERSION "$LOCALVERSION"
make ARCH=arm64 LLVM=1 olddefconfig > /tmp/olddefconfig.log 2>&1

echo "=== building kernel + modules ($JOBS jobs) ==="
make -j"$JOBS" ARCH=arm64 LLVM=1 Image.gz modules > /tmp/build.log 2>&1
echo "=== installing module tree ==="
make ARCH=arm64 LLVM=1 modules_install INSTALL_MOD_PATH="$OUT/modules" >> /tmp/build.log 2>&1

cp -f .config "$OUT/config-final.aarch64"
cp -f arch/arm64/boot/Image.gz "$OUT/Image.gz"
cp -f System.map "$OUT/System.map"
cp -f /tmp/build.log "$OUT/build.log"
cp -f /tmp/olddefconfig.log "$OUT/olddefconfig.log"
cd "$REPO"

python3 "$REPO/tools/bringup/verify_kernel_build.py" --out "$OUT" --localversion "$LOCALVERSION" \
    || echo "VERIFY_FAILED (see $OUT/verify.json)"
echo "BUILD_EVIDENCE=$OUT"


