# Phase 1 — reproducible build: build host, pins, progress

Started 2026-11-20. Owner provided a Linux host for the plan; after evaluation the
build runs in a **Docker Desktop privileged container** (the provided LXC had no
loop devices and 1 GB RAM; the Windows WSL Debian had broken networking and
pmbootstrap upstream states WSL is unsupported; Docker Desktop exposes 8 CPUs,
3.9 GB RAM, loop devices and aarch64 binfmt/QEMU).

## Upstream rename discovered

postmarketOS was renamed **Nura**. Current repositories:

- pmaports: `https://gitlab.nura.eco/nura/pmaports` (default branch `main`,
  `channels.cfg` recommended `edge`)
- pmbootstrap: `https://gitlab.nura.eco/nura/pmbootstrap`
- kernel fork: `https://gitlab.postmarketos.org/soc/qualcomm-sm8150/linux`
  (redirects to `gitlab.nura.eco`; tag `v7.0.0-sm8150`)
- The old `gitlab.com/postmarketOS/*` repos are frozen (master still shows the
  6.4 kernel) — not used.
- Both GitLab instances sit behind Anubis for browser requests; `git clone` and
  `/-/archive/` downloads work, so no browser workaround is needed.
- `mirror.postmarketos.org` is dead (redirect, connection dropped). Working
  mirrors used: Alpine `https://mirror.yandex.ru/mirrors/alpine/`, pmaports
  binaries `https://ftp.halifax.rwth-aachen.de/postmarketos/`.

## Build environment

`docker/Dockerfile.pmos-build` → image `pmos-build:2026-11-20` (Debian 13
trixie + git, python3, kpartx, util-linux, e2fsprogs, dosfstools, mtools,
parted, qemu-user-static, binfmt-support, build-essential). Persistent named
volume `pmos-data` mounted at `/root` holds pmbootstrap, pmaports, chroots,
sources and images.

Run pattern (privileged container, binfmt_misc mounted inside):

```powershell
docker run --rm --privileged -v pmos-data:/root pmos-build:2026-11-20 bash -c "<commands>"
```

pmbootstrap is executed from source: `python3 /root/pmbootstrap/pmbootstrap.py
--as-root -y …` (pip install fails only because pypi.org is unreachable; no
runtime dependencies are missing on Python 3.13).

## Pinned revisions

| Component | Pin |
|---|---|
| pmbootstrap | tag `3.12.1`, commit `7d23010a125ca7386fec4e390d14128b6c24d266` (2026-10-13) |
| pmaports | `main` commit `31061f0c56c87c3b4061b836b1f83b2523b524da` (2026-11-20 07:51 UTC), `pmaports.cfg` version 7, `pmbootstrap_min_version=3.11.0` |
| port | `regueiroangel/oneplus7-postmarketos@ca85c2a02549be25db542186e1cb4ee3bd7a12d7` (2026-11-08) |
| kernel package | `linux-postmarketos-qcom-sm8150` `pkgver=7.0.0`, `pkgrel=3`, source tag `v7.0.0-sm8150` (commit `8e126dbc4044ef2cec3ebe5754ddb05faa554af6`) |
| kernel config | `config-postmarketos-qcom-sm8150.aarch64` from pmaports pin, sha512 `3c2f9f6b…` |

## Changes applied to the pmaports working tree (channel `edge`, marked dirty)

1. `device/testing/device-oneplus-guacamoleb/` — the port's device package
   (APKBUILD sha512/`deviceinfo`), `deviceinfo` pins `deviceinfo_generate_bootimg`,
   fastboot method, offsets, `dtb="qcom/sm8150-oneplus-guacamoleb"`,
   `append_dtb=true`, sector size 4096.
2. Kernel package source list extended with
   `0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch` and
   `0006-power-supply-qcom-smbx-smb5-limits-and-aicl.patch`; checksums refreshed
   with `pmbootstrap checksum` (sha512 of the two patches:
   `13866bb6deb15756cbff99b3e7000e9fc48b242c0186d21e80900db45f3d205e0751aac589f4923b34bd796cb95e4aefd43a565205150bdc95039e9822594cc0`
   and
   `bf0a3c23a6b316487a79c5637d2437d539c430658d04703d8fb4cd9c54d75f4f24272b0f7dd971eda199f00ed3de6efb513fbc365d8cd911c7374a9d768acf77`).
3. pmaports git remote rewritten to the canonical
   `https://gitlab.postmarketos.org/postMarketOS/pmaports.git` URL and a local
   `main` branch created at the pinned commit (pmbootstrap requires both).
4. Work folder `/root/.local/var/pmbootstrap` with `version=8`.
5. `~/.config/pmbootstrap_v3.cfg`: device `oneplus-guacamoleb`, user `pmos`,
   aarch64, UI `console`, service manager `openrc`, kernel `mainline`,
   `jobs=4`, ssh keys enabled, hostname `gm1901`, timezone UTC, locale
   `en_US.UTF-8`, mirrors as above.

`pmbootstrap status` output: `Channel: edge (pmaports: main, dirty)`,
`Device: oneplus-guacamoleb (aarch64)`, `UI: console`, `systemd: no`.

## Progress log

- 08:09–08:28 UTC container time: native chroot created (298 MB), Alpine and
  pmaports APKINDEX updated, kernel source tarball downloaded
  (`linux-v7.0.0-sm8150.tar.gz`, 157+ MB), checksums generated — `checksum` exit 0.
- 08:28:54–08:53:25: kernel build (`-j 3`) — **success, 24.5 min**. Artifacts:
  - `arch/arm64/boot/dts/qcom/sm8150-oneplus-guacamoleb.dtb` exists in the build
    tree (98 028 B) — patch 0004 applied and compiled;
  - `vmlinux` 415 328 808 B; 6 697 objects.
- Kernel package: `packages/edge/aarch64/linux-postmarketos-qcom-sm8150-7.0.0-r3.apk`,
  48 232 973 B, sha256
  `3e45023d04899a09559c9277ca55eab23535ed5f84f7faf793e2a7e164bb3e39`;
  confirmed contents `boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` (plus
  guacamole/hotdogb), modules and `kernel.release`.
- Device package: `device-oneplus-guacamoleb-1-r1.apk`, 2 341 B, built with
  `devicepkg-dev` (crossdirect) in 6 s.
- Install started: `pmbootstrap install --split --password pmos --sector-size
  4096` with a generated ed25519 SSH key in the container (`/root/.ssh/
  id_ed25519`, copied into the rootfs by `ssh_keys=true`).

## Remaining steps (Gate 1)

1. ~~Kernel build~~ — done 08:53 UTC (24.5 min cold).
2. ~~Build `device-oneplus-guacamoleb`~~ — done 08:54 UTC.
3. ~~`pmbootstrap install` + `export`~~ — done 08:58 UTC; exported `boot.img`,
   `vmlinuz`, `initramfs`, `dtbs/`, split boot/root images; copied to
   `artifacts/pmos/2026-11-20/`.
4. ~~Gateway checks~~ — `bootimg_analyze`, `kconfig check`, boot image DTB
   verification (model/`msm-id`/`board-id`), rootfs content checks, initramfs
   inventory, two-build reproducibility comparison. Full results:
   [phase1-gate1-report.md](phase1-gate1-report.md).
5. Wi-Fi firmware preparation (OxygenOS 11/12 `modem`/`wlanmdsp` + OnePlus
   `bdwlan.bin`) — **blocked: vendor images not available locally**; not
   required for the first USB-networking diagnostic boot.
6. Gate 1 manifest (`manifests/sources.lock`) — filled except the firmware
   digests; reproducibility documented (only the kernel `UTS_VERSION`
   timestamp differs between builds).

Next phase: Phase 2 — RAM-only diagnostic boot image + owner-run
`fastboot boot`.
