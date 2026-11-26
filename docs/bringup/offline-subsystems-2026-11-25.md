# Offline subsystem implementation — Audio, Sensors/Brightness, Modem, Cameras

Date: 2026-11-25. Target: OnePlus 7 GM1901 (`guacamoleb`, SM8150), device
`37d5a1f7`, Linux `7.0.0-sm8150` line.

**Status: offline implementation complete and build-verified; hardware UNTESTED.**
Nothing in this work touched the device, wrote a partition, changed a slot or
requested a boot. Slot B and the shared calibration/NV partitions were not
accessed. Every hardware-facing claim below is INFERRED or UNTESTED until a
separately authorized session observes it on this unit.

This document is the evidence hub for the work; per-subsystem detail lives in
the recon and hardware-plan documents linked from each section.

## 1. Scope

Five README rows that were "Not tested" now have an end-to-end offline
implementation: kernel drivers/patches for the `7.0.0-sm8150` tree, device-tree
nodes compiled on top of the verified working DTB, userspace packaging and a
reproducible offline build:

| Row | Kernel/DT | Userspace / firmware |
|---|---|---|
| Audio | SLIMbus WCD9340 + 2× TFA9874 (QUATERNARY_MI2S) + QDSP6 ADSP | UCM2 profile, firmware `adsp.mdt` |
| Brightness Sensor (ambient light) | SLPI SSC ALS (STK3x3x-family inferred from OEM vendor configs; no IIO driver) | libssc + `iio-sensor-proxy`, auto-brightness daemon |
| Sensors / auto-rotate | SLPI SSC + FastRPC (1 patch + DT pool/vmids) | `hexagonrpcd`, libssc, mount matrix, auto-rotate daemon |
| Modem / cellular data | IPA v4.1 enable + bounded GSI wait (+ RFC TX mapping) | `ipa_fws.mbn`, qrtr/rmtfs/ModemManager services |
| Cameras | CAMSS SM8150 + C-PHY + CCI, IMX586 + IMX471 + LC898217XC | libcamera tuning data, udev rules, flash LED class |

## 2. What the reference projects contributed

Reviewed: `emilyastranova/guacamole_nura`, `TheDankMan94/oneplus7pro-postmarketos`,
`yuweiyuan8/hotdog-linux-bringup`, `regueiroangel/oneplus7-postmarketos`
(local clones under `artifacts/ksrc/tmp/github/`).

Decisive conclusions:

* The OnePlus 7 Pro kernel patch series (`guacamole_nura` 0007/0008, 0013–0017,
  0025–0047) is the implementation base; patches still relevant on 7.0 were
  ported, patches already upstream were dropped with evidence.
* **IPA v4.1 for SM8150 is already upstream in 7.0** (`ipa_data-v4.1.c`,
  `ipa_reg-v4.1.c`, `qcom,sm8150-ipa` match); only a behavioural GSI wait fix
  and a candidate endpoint-mapping fix remain.
* **Mainline `tfa9872` matches `nxp,tfa9874` but only programs one mono TDM
  slot**; the dedicated TFA9874 driver from the reference port is required for
  stereo, so it was ported.
* **CAMSS SM8150 support is absent from 7.0**; the 17-patch series is the real
  implementation work (CAMSS resources, C-PHY, camnoc/QoS, sensors, actuator,
  CCI binding), plus one 7.0 API adaptation patch found by compiling.
* **The ALS/IMU are not on AP-visible buses.** There is no mainline driver for
  this ALS class at all; the only path is SLPI SSC → FastRPC → `hexagonrpcd` →
  libssc → `iio-sensor-proxy`. The reference port's FastRPC sensor-pool patch
  is still required on 7.0. The OEM vendor sensor configs extracted on
  2026-11-25 point at the STK3x3x family for ALS (with LSM6DSM + MMC5603NJ);
  the earlier TCS3701 assumption came from the 7 Pro and is not supported by
  the GM1901 vendor data (see [sensors recon §7](../sensors/recon.md)).
* **QRTR needs no DT change on 7.0**: the modem opens the `IPCRTR` rpmsg
  channel itself (`qcom_glink_rx_open`), and `qrtr-smd` binds by channel name.

## 3. Device tree

Source of record: `dts/guacamoleb/`.

* `base-working.dtsi` — the verified installed DTB expressed as source
  (decompiled, 869 nodes).
* `sm8150-oneplus-guacamoleb.dts` — top level, includes the base plus four
  plain-DTS fragments (no cpp/dt-bindings, path-based references only).
* `audio.dtsi`, `sensors.dtsi`, `modem.dtsi`, `camera.dtsi` — the subsystem
  additions, every INFERRED property carrying its evidence comment.
* `allowlist.json` — the declared set of intentional differences.

Offline proof (`tools/bringup/build_dtb.py`): the candidate DTB
(`build/bringup/sm8150-oneplus-guacamoleb-subsystems.dtb`, SHA-256
`7d6b1222441b9b7d3b62401412ea9ad4973eb0f92ab955af25853ae71735babc`) compiles
with `dtc`, differs from the installed working DTB (`cddb43da…`) only inside
the allowlist (`added=104, removed=0, unexpected=0`), and contains all 9
expected subsystem nodes. The verified display/touch/UFS/Wi-Fi/DP nodes are
therefore unchanged by construction. Evidence: `build/bringup/evidence.json`.

A deliberate integration correction: the camera fragment originally exposed
PM8150 SMPS4 as an RPMh regulator child. Mainline deliberately models S4 as the
always-on fixed `vreg_s4a_1p8` (`/pm8150-s4`), so the rail now references that
node; a `smps4` child could have failed the whole PM8150A regulator block.

## 4. Kernel patch series

23 patches, applied in order by `patches/kernel/series`
(`tools/bringup/apply_kernel_patches.py`), all dry-run and real-applied cleanly
to the pristine 7.0.0 tree (`23/23 applied, 0 failed`):

| Area | Patches | Origin | Notes |
|---|---|---|---|
| Audio | `audio/0001` TFA9874 codec (new `SND_SOC_TFA9874`, drops the duplicate `nxp,tfa9874` match from `tfa9872`) | nura 0007 | stereo profile |
| Audio | `audio/0002` map every SLIMbus link in `sm8150_dai_init` | nura 0008 (dai_init hunk) | QUAT-MI2S half already upstream |
| Sensors | `sensors/0017` FastRPC sensor-PD message buffers from the reserved pool | nura 0017 / hotdog 0148 | prevents sensor-PD IOVA fault/stall |
| Modem | `modem/0001` bound `gsi_trans_commit_wait` | nura 0015 (still a 7.0 gap) | SSR path holds rproc lock |
| Modem | `modem/0002` IPA v4.1 `AP_MODEM_TX` ch3/ep2 (RFC) | own analysis | droppable; see modem recon |
| Cameras | `camera/0001–0016` CAMSS SM8150 + C-PHY + camnoc/QoS/HF-AXI + IMX586 + IMX471 + LC898217XC + VFE required-opp | nura 0025–0046 | 4 hunks re-ported to 7.0 |
| Cameras | `camera/0017` CCI dt-binding adds `qcom,sm8150-cci` | own | schema consistency |
| Cameras | `camera/0018` adapt SM8150 CAMSS tables to the 7.0 API (`regulator_bulk_data[]`, no `link_entities`) | found by this build | required, compile-verified |

Dropped with evidence: nura 0013/0014/0016 (already upstream), 0035/0036
(S5K3M5 already upstream, no telephoto on guacamoleb), 0039/0040 (no IMX481),
0042, 0045, 0047 (7.0 already has the DRM GEM fix), hotdog board/pop-up hunks.

## 5. Offline build

Config fragment: `tools/bringup/config-fragment.aarch64` (merged over the
verified `build/matched/config-panel-matched.aarch64`). Build harness:
`tools/bringup/build-kernel.ps1` + `build_kernel_inside.sh` (Docker volume,
toolchain `pmos-kbuild:7.0`, clang/LLD 19.1.7).

| Artifact | Value |
|---|---|
| `Image.gz` | `95c3c041b420fb74a9d9067ae0fbadd90cf214d80f78db4fc68ac2cd996029bc` (17 017 432 B) |
| `System.map` | `07d80516067f55182e37e8d0229b723f1373666050ec90295bcf5803458d732f` |
| effective config | `f538c8cc6213b50555fe2a6ece5050e0dd5791c2c8ff718cb638f174f12fdb17` |
| module tree | 832 modules (`.ko.gz`, 217 MiB installed); tarball `modules-7.0.0-sm8150-subsys.tar.gz` 213.4 MiB, SHA-256 `e9897fe97d63bf2443a30d26bba4076185968e291f983372f3198628447034f7` |
| config/module checks | PASS — 28/28 required config symbols, 15/15 required modules present (`build/bringup-kernel/verify.json`) |
| candidate boot image | `build/bringup-kernel/boot-subsystems.img`, SHA-256 `4a4976535602003ae087092cbfcf3bcb61a36a3d223280e53af26d03d639642e` (27 602 944 B), page-aligned ABL layout, assembled from the installed DP-2p baseline `45055780…` preserving header, cmdline and initramfs; **not flashed, no slot change** |
| hardware session 001 | 2026-11-26: firmware package + 832-module `-subsys` tree + device package installed on the running unit over Wi-Fi; per-unit `persist/sensors/registry` dumped read-only (STK2232 ALS/PS, LSM6DSM accel/gyro, MMC5603x mag). Boot test pending USB attachment — see [evidence](../evidence/2026-11-26-hardware-session-001/README.md) |
| firmware bundle | 92 files, SHA-256 `197ac65caff18554d2b5a5baf5408655719fd659c7eb972a5ed6f8df9c48024f`; ADSP.HT.5.0.1-00196-SM8150-1, SLPI.HY.2.2-00121-SM8150AZL-1, CDSP.HT.2.0.1-00172-SM8150-2; `ipa_fws.mbn` + 5 PD `.jsn`; verified Wi-Fi/modem merged |
| firmware APK | `firmware-oneplus-guacamoleb-20261125-r0.apk`, 48.33 MiB, SHA-256 `30820824dafbf0f3c43c66c9746c62dfb561c46c385c5da4b9f6972b6ef000bf` (107 package entries; `adsp.mdt`, `slpi.mbn`, `ipa_fws.mbn`, `modem.mdt`, ath10k verified inside) |
| device APK | r3 `device-oneplus-guacamoleb-1-r3.apk` (main `f5524a9c…`, openrc `54cf355f…`); UCM at `conf.d/sm8150/snd-sm8150.conf`, sensor tree + sdsp, udev rules, daemons; installed on the device 2026-11-26 |

Required modules that must be present for the five rows: `qcom-camss`,
`i2c-qcom-cci`, `camcc-sm8150`, `imx586`, `imx471`, `lc898217xc`,
`leds-qcom-flash`, `ipa`, `qcom_q6v5_pas`, `fastrpc`, `snd-soc-sm8150`,
`snd-soc-wcd934x`, `snd-soc-tfa9874`, `slim-qcom-ngd-ctrl`. All present.

Build-environment deviations, recorded so the image build is reproducible:

* The `pmos-kbuild:7.0` container has no `zstd`/`depmod`, so modules were
  installed with the `MODULE_COMPRESS_GZIP` choice and `DEPMOD=true`
  (the kernel supports gzip modules). A final device module tree must either
  keep that config or be built in an image with `zstd`+`kmod`, and `depmod -a`
  has to run on the target after installation.
* `CONFIG_MODULE_COMPRESS_ALL=y` keeps every module compressed.

Reproduce:

```powershell
python tools/bringup/build_dtb.py
powershell -File tools/bringup/build-kernel.ps1 -Reset
python tools/bringup/build_subsystem_boot_image.py `
  build/matched/boot-dp2p-btf.img build/bringup-kernel/Image.gz `
  build/bringup/sm8150-oneplus-guacamoleb-subsystems.dtb `
  build/bringup-kernel/boot-subsystems.img
```

## 6. Userspace and firmware packaging

`packaging/device-oneplus-guacamoleb/` — UCM2 `HiFi.conf` (installed at
`conf.d/sm8150/snd-sm8150.conf`, matching the mainline machine driver's
`driver_name`/`card` name), sensor chain (`hexagonrpcd`, registry, mount
matrix, iio-sensor-proxy config), auto-rotate and auto-brightness daemons with
Sxmo hooks, radio/ModemManager service ordering, camera udev rules and libcamera
tuning YAMLs, OpenRC init scripts and an APKBUILD.
`packaging/firmware-oneplus-guacamoleb/` — extended recipe with `VERSIONS` and a
firmware manifest (`manifests/firmware-subsystems.lock`, 176 file entries).
`tools/firmware/extract-subsystem-firmware.py` automates extraction from the
vendor OTA payload; `tools/firmware/make-firmware-versions.py` generates the
provenance file; `tools/userspace/fill-apkbuild-checksums.py` fills the offline
checksums. Proprietary binaries stay out of git.

**Done on 2026-11-25 (offline):**

* Full-OTA extraction: modem + dsp + vendor partitions rebuilt read-only, all
  65 vendor sensor configs + `sns_reg_config` + 17 `sdsp` files dumped
  (`guacamoleb-sensors-20261115.tar.gz`, 83 files, SHA-256 `9fa7cf29…`).
* Firmware bundle generated and merged with the verified Wi-Fi/modem set.
* Both pmOS packages **built offline** with pmbootstrap 3.12.1
  (`--offline --as-root`, privileged container, after mounting `binfmt_misc`):
  firmware APK 48.33 MiB and device APK 3.41 MiB, contents verified by listing
  the APKs.

**Still required before any hardware test** (all owner actions):

1. Install the firmware + device packages on the pmOS rootfs (they are built,
   not installed) and copy the matching module tree for the candidate kernel.
2. Read-only per-unit sensor registry read (`persist/sensors/registry`) to
   confirm the exact serviced sensor list and ALS part (OEM configs point at
   STK3x3x-family, LSM6DSM, MMC5603NJ; see sensors recon §7).
3. Fresh owner authorization for every boot/flash operation; temporary
   boot/DTOB rules unchanged.

## 7. Hardware validation gates

Each area has a separate owner-authorized plan with commands, acceptance and
stop/rollback rules; none of them has been executed:

* Audio: [docs/audio/hardware-plan.md](../audio/hardware-plan.md)
* Sensors + Brightness: [docs/sensors/hardware-plan.md](../sensors/hardware-plan.md)
* Modem: [docs/modem/hardware-plan.md](../modem/hardware-plan.md)
* Cameras: [docs/cameras/hardware-plan.md](../cameras/hardware-plan.md)

No README row may move past WIP until the corresponding plan's acceptance
criteria are observed on this GM1901 and the result survives the regression
suite in `docs/hardware-support-roadmap.md`.

## 8. Evidence labels

| Claim | Basis |
|---|---|
| Reference implementations, upstream symbols/lines, OEM DTBO/fragment facts | OBSERVED (source / this unit's stock images) |
| gm1901 sensor and camera part identities | INFERRED (stock DTBO + family knowledge) |
| Build results (patches, DTB semantics, modules) | OBSERVED (offline build, 2026-11-25) |
| Every hardware function (sound, ALS, rotation, data, capture) | UNTESTED |
