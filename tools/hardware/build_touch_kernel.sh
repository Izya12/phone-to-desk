#!/bin/bash
# Run in the isolated pmos-kbuild:7.0 container with the M2 source mounted read-only.
set -euo pipefail
export ARCH=arm64 LLVM=1

cd /build
test ! -e src
cp -a /baseline/src src
cd src
echo '498c7381d73fa90510f014625f5ba9fbc5afad4d7b8bfb73ab7d92f704a41fe3  /m2/config-m2-dp2p.aarch64' | sha256sum -c -
cp /m2/config-m2-dp2p.aarch64 .config
git apply /recipe/rmi-i2c-reset.patch
scripts/kconfig/merge_config.sh -m .config /recipe/touchscreen.config
scripts/config --set-str LOCALVERSION '-sm8150-panel-touch'
make olddefconfig
while IFS= read -r setting; do
    grep -Fx "${setting%$'\r'}" .config
done < /recipe/touchscreen.config
make -s syncconfig
release=$(make -s kernelrelease)
if [[ "$release" != 7.0.0-sm8150-panel-touch ]]; then
    echo "Unexpected kernel release: $release" >&2
    exit 1
fi
make -j"${JOBS:-8}" Image.gz modules

install -m 755 /out/host-tools/zstd /tmp/gm1901-zstd
staging=$(mktemp -d /build/touch-modules.XXXXXX)
make -j1 INSTALL_MOD_PATH="$staging" INSTALL_MOD_STRIP=1 STRIP=llvm-strip \
    ZSTD=/tmp/gm1901-zstd DEPMOD=true modules_install
test -d "$staging/lib/modules/$release/kernel"
tar -cf "/out/modules-$release.tar" -C "$staging" lib
cp System.map /out/System.map-touch
cp .config /out/config-touch.aarch64
cp arch/arm64/boot/Image.gz /out/Image-touch.gz
echo "Touch build complete for $release"
