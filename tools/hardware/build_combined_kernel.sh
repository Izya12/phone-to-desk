#!/bin/bash
# Combined GM1901 kernel: M2 baseline + RMI4 touchscreen + BTF tolerance.
#
# The release string is left at 7.0.0-sm8150-panel on purpose: the installed
# rootfs only carries modules for that release, so a matching string keeps
# Wi-Fi, Bluetooth and USB working during the RAM-only trial. The kernel is a
# different build than the one those modules came from, which is why
# CONFIG_MODULE_ALLOW_BTF_MISMATCH is enabled (same approach as Candidate B).
#
# RMI4 is built in, so the touchscreen driver needs no module on the rootfs.
#
# Run in the isolated pmos-kbuild:7.0 container with the M2 source read-only.
set -euo pipefail
export ARCH=arm64 LLVM=1

cd /build
test ! -e src
cp -a /baseline/src src
cd src
echo '498c7381d73fa90510f014625f5ba9fbc5afad4d7b8bfb73ab7d92f704a41fe3  /m2/config-m2-dp2p.aarch64' | sha256sum -c -
cp /m2/config-m2-dp2p.aarch64 .config
git apply /recipe/rmi-i2c-reset.patch
# drm/msm memory-management backports taken from the guacamole_nura reference:
# 0051 fixes a vm_bo use-after-free in the shrinker unwind loop, which corrupts
# GPU mappings under memory reclaim (a plausible source of the observed
# translation faults). Each patch is checked and applied individually.
for patch in /recipe/patches/*.patch; do
    [ -e "$patch" ] || continue
    echo "Applying $(basename "$patch")"
    git apply "$patch"
done
scripts/kconfig/merge_config.sh -m .config /recipe/touchscreen.config
scripts/config --enable MODULE_ALLOW_BTF_MISMATCH
make olddefconfig
for setting in \
    'CONFIG_RMI4_CORE=y' \
    'CONFIG_RMI4_I2C=y' \
    'CONFIG_RMI4_F11=y' \
    'CONFIG_RMI4_F12=y' \
    'CONFIG_MODULE_ALLOW_BTF_MISMATCH=y' \
    'CONFIG_LOCALVERSION="-sm8150-panel"'
do
    grep -Fx "${setting}" .config
done
make -s syncconfig
release=$(make -s kernelrelease)
if [[ "$release" != '7.0.0-sm8150-panel' ]]; then
    echo "Unexpected kernel release: $release" >&2
    exit 1
fi
make -j"${JOBS:-8}" Image.gz

cp arch/arm64/boot/Image.gz /out/Image-combined.gz
cp .config /out/config-combined.aarch64
cp System.map /out/System.map-combined
echo "Combined build complete for $release"
