# Phase 1 — sources and reproducible build: notes (2026-11-20)

Status: **not started** — needs a Linux build host (decision D2 in
`docs/phase0-status.md`) and a pmaports revision pin. This file records what was
verified offline so far and the exact open questions.

## Verified offline

- Port repository `regueiroangel/oneplus7-postmarketos` at
  `ca85c2a02549be25db542186e1cb4ee3bd7a12d7` contains exactly 7 blobs:
  `README.md`,
  `patches/0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch` (sha256
  `581b0ec0…`), `patches/0006-power-supply-qcom-smbx-smb5-limits-and-aicl.patch`
  (sha256 `cea483b2…`), `patches/device-oneplus-guacamoleb/{APKBUILD,deviceinfo}`
  (sha256 `01b9fbab…`, `88657591…`), and `tools/{fdt_dump.py,fdt_ids.py,
  payload_extract.py,sahara_reset.py}`. Raw copies and hashes are in
  `docs/evidence/2026-11-20-phase0/upstream-port/`.
- The port has **no kernel APKBUILD**: Phase 1 step 2 requires editing the
  pmaports kernel package recipe (`linux-postmarketos-qcom-sm8150`) to include
  the two patches and refresh checksums.
- `patches/device-oneplus-guacamoleb/deviceinfo` pins `deviceinfo_arch=aarch64`,
  `fastboot` flash method, `deviceinfo_generate_bootimg=true`,
  `dtb="qcom/sm8150-oneplus-guacamoleb"`, `append_dtb="true"`,
  `rootfs_image_sector_size=4096`, `flash_kernel_on_update=true`, kernel/ramdisk
  offsets `0x8000`/`0x01000000`, page size 4096.
- Patch 0004 adds `sm8150-oneplus-guacamoleb.dts` (108 lines) with
  `qcom,msm-id = <339 0x20000>`, `qcom,board-id = <0 0>`, a `simple-framebuffer`
  at `0x9c000000` (1080×2340×4), a 3700 mAh `simple-battery` capped at 4.1 V /
  1 A, `&wifi` regulator supplies, PM8150B charger/fuel-gauge nodes, the
  `qcom,dload-mode` TCSR workaround, and it includes `sm8150-oneplus-common.dtsi`
  from the mainline kernel tree. Its comment states the stock ABL requires those
  IDs and an erased `dtbo` (UPSTREAM, consistent with the observed stock DTBO
  table in `docs/evidence/2026-11-20-phase0/selection-analysis.md`).

## Open questions for Phase 1

1. **pmaports revision pin.** `https://gitlab.com/postmarketOS/pmaports` `master`
   `device/testing/linux-postmarketos-qcom-sm8150/APKBUILD` currently reports
   `pkgver=6.4`, while the port README says the author used the 7.0 kernel
   series. Determine the exact pmaports commit (branch `master` vs another
   branch/tag) whose kernel package the patches apply to, then pin it in
   `manifests/sources.lock`.
2. **pmbootstrap revision pin.** The GitHub repository was migrated
   (`README.md` points to <https://postmarketos.org/source-code/>); fetch the
   current release/commit from the new host and pin it.
3. **Build host.** pmbootstrap needs a Linux kernel with loop devices and root.
   This PC has Docker Desktop (Linux VM) and WSL2 infrastructure but no general
   Linux distro installed, and the shell is not elevated (`Get-VM` denied).
   Options: (a) `wsl --install -d Ubuntu` (no elevation needed once WSL2 is
   present), (b) Hyper-V VM (needs admin), (c) external Linux PC/VM.
   Per project rules, build with USB and device/network passthrough disabled.
4. **Wi-Fi firmware sources.** Requires local copies of OxygenOS 11 `modem`
   (`modem.mdt` + `modem.bNN`) and OxygenOS 12 `wlanmdsp.mbn`, plus OnePlus
   `bdwlan.bin` for `board-2.bin` (README of the port). Sourcing and hashing
   these proprietary files is a Phase 1 deliverable.

## Sequence once a host exists

```sh
git clone https://github.com/regueiroangel/oneplus7-postmarketos.git
cd oneplus7-postmarketos && git checkout --detach ca85c2a02549be25db542186e1cb4ee3bd7a12d7
git rev-parse HEAD            # record in manifests/sources.lock
# install pmbootstrap at the pinned revision, clone pmaports at the pinned revision
# copy patches into pmaports, edit kernel APKBUILD source list, `pmbootstrap checksum linux-postmarketos-qcom-sm8150`
pmbootstrap init              # device oneplus-guacamoleb, aarch64, minimal user env, SSH keys
pmbootstrap status
pmbootstrap build --force linux-postmarketos-qcom-sm8150
pmbootstrap build device-oneplus-guacamoleb
pmbootstrap install
pmbootstrap export
```

Gate 1 requires a build manifest with host/toolchain, package snapshot, kernel
config hash, patch order, firmware digests, packaging parameters, two clean
builds compared by hash, plus `bootimg_analyze`, `kconfig check`,
`initfs extract` and `export` reports.
