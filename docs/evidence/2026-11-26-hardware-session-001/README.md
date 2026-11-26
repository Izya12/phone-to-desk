# Hardware session 001 — device installs + persist registry (2026-11-26 00:18–00:35 local)

Owner authorization: "разрешаю, дополнительно разрешаю вводить пароль от sudo:
pmos, если это потребуется" (2026-11-26 00:18 local). The session used the
existing Wi-Fi SSH path; **no USB write, no flash, no reboot happened**.
`sudo` on the device runs with the owner-provided password.

Device: `37d5a1f7`, reachable at `10.187.1.109` (Wi-Fi), running
`7.0.0-sm8150-panel #6` on slot A. Battery 99 %, `Full`/`Charging` at start.

## 1. Pre-flight OBSERVED state (read-only)

| Check | Result |
|---|---|
| `/proc/cmdline` | `androidboot.slot_suffix=_a`, `androidboot.serialno=37d5a1f7`, `androidboot.prjname=18857`, `root=PARTUUID=…`, `printk.disable_uart=1` |
| Kernel | `7.0.0-sm8150-panel #6` (pre-subsystem build) |
| Remoteproc | only `remoteproc0` = `modem` (`qcom/sm8150/oneplus7/modem.mdt`, state running) — the current DT has **no ADSP/SLPI/CDSP nodes** |
| IIO | only `iio:device0..2` = `c440000.spmi:pmic@N:adc@3100` (PMIC ADCs); **no light/accel IIO device** (expected: sensors are behind the SSC) |
| ALSA | `--- no soundcards ---` |
| Media | no `/dev/video*`, no `/dev/media*` |
| LED class | none |
| Firmware | only `modem.*` / `wlanmdsp.mbn` present before this session |
| Modules | `7.0.0-sm8150-panel` (825 `.ko`) and empty `7.0.0-sm8150`; no `-subsys` |
| Packages | `device-oneplus-guacamoleb-1-r1` installed (minimal 3-file package); no `firmware-oneplus-guacamoleb` |

## 2. Per-unit sensor registry (OBSERVED, read-only)

`persist` was opened read-only with `debugfs` (never mounted) and
`/sensors/registry` was `rdump`ed to `/tmp` and copied to
`artifacts/evidence/2026-11-26-persist-registry/` (442 files, 118 KiB).

Decisive per-unit calibration pointers (`registry/registry/devinfo.*`):

| File | Calibration path | Part |
|---|---|---|
| `devinfo.als` | `stk2232_0_platform.als.fac_cal` | **STK2232** ambient light |
| `devinfo.ps` | `stk2232_0_platform.ps.fac_cal` | **STK2232** proximity |
| `devinfo.gsensor` | `lsm6dsm_0_platform.accel.fac_cal.bias` | **LSM6DSM** accelerometer |
| `devinfo.gyro` | `lsm6dsm_0_platform.gyro.fac_cal.bias` | **LSM6DSM** gyroscope |

Magnetometer: `mmc5603x_0_platform.mag.fac_cal_3.corr_mat` contains a real
non-identity per-unit matrix (`0.9681 0.2494 0.0210 / …`), while
`ak0991x_0_platform.mag.fac_cal_2.corr_mat` is the identity placeholder →
**MMC5603x** is the calibrated part. `sns_reg_config` additionally lists the
SSC config set (`msmnile_lsm6dsm_0`, `msmnile_stk2232_0`, `mmc5603x_0`,
`msmnile_sx9324`, …); the SX9324 SAR entry exists but is not asserted as present
here.

This supersedes the earlier "TCS3701 INFERRED" assumption (which came from the
7 Pro reference port) and refines the OEM-image inference "STK3x3x family" to
the concrete **STK2232**. Docs updated: `docs/sensors/recon.md` §7/§8,
README rows.

## 3. Installs performed (OBSERVED on the device)

Transferred over Wi-Fi (`scp`), then installed as root:

| Artifact | SHA-256 | Result |
|---|---|---|
| `firmware-oneplus-guacamoleb-20261125-r0.apk` | `30820824dafbf0f3…` | installed; 92 firmware files; `adsp.mdt dceba834…`, `slpi.mbn c5c7fd90…`, `ipa_fws.mbn 492fac95…`, `adsp.mbn 6b77ed64…` verified on the device |
| `modules-7.0.0-sm8150-subsys.tar.gz` | `e9897fe9…` | extracted to `/lib/modules/7.0.0-sm8150-subsys` (832 `.ko.gz`), `depmod -a` clean |
| `device-oneplus-guacamoleb-1-r2.apk` → r3 | `f5524a9c…` | installed with repo dependencies (`hexagonrpcd`, `qrtr`, `msm-modem`, `modemmanager`, `libcamera-tools`, …); UCM at `conf.d/sm8150/snd-sm8150.conf`, sensor tree + `sdsp/`, daemons, init scripts |

Notes / incidents:

* Installing the new device package made apk purge 9 packages that the *old*
  repo device package had pulled in as dependencies (`linux-postmarketos-qcom-sm8150`,
  `linux-firmware-ath10k`, `soc-qcom`, `bootmac`, `bluez-btmgmt`,
  `bluez-deprecated`, `swclock-offset`, `mkbootimg-osm0sis`). This was detected
  immediately, the needed ones were reinstalled with `apk add` (kernel package,
  `soc-qcom`, `bootmac`, `bluez-*`, `swclock-offset`, `mkbootimg-osm0sis`), and
  `/boot` + `mkinitfs`/`boot-deploy` were verified working again
  (`/boot/{vmlinuz,linux.efi,boot.img,initramfs,dtb}` restored). No existing
  kernel modules were lost (`7.0.0-sm8150-panel` still has 825 `.ko`), so the
  currently installed kernel remains bootable.
* `hexagonrpcd-udev` and the device package both shipped
  `/usr/lib/udev/rules.d/10-fastrpc.rules`; apk flagged the overwrite. Fixed in
  packaging r3: the device package no longer ships the rule (hexagonrpcd-udev
  owns it); after removing the stale file, `apk info -W` shows
  `hexagonrpcd-udev` as owner.
* `guacamoleb-sensors` and `guacamoleb-radio` are enabled in the `default`
  runlevel by the package; they will only do useful work after the new
  kernel/DT boot (SLPI + ADSP nodes).
* No soundcard/video/SSC device appears yet — expected, the running kernel is
  the pre-subsystem build.

## 4. Boot candidate (prepared, NOT booted)

`build/bringup-kernel/boot-subsystems.img`

* 27 602 944 B, SHA-256 `4a4976535602003ae087092cbfcf3bcb61a36a3d223280e53af26d03d639642e`
* built from the installed DP-2p baseline (`45055780…`): header, kernel
  addresses, cmdline and initramfs preserved; kernel replaced by
  `Image.gz 95c3c041…` + DTB `7d6b1222…`
* ABL layout fixed during this session: kernel area is page-aligned, ramdisk
  starts at `4096 + round_up(ksize,4096)`; a first draft mis-placed the ramdisk
  and was rejected before any device interaction (layout bug in
  `tools/bringup/build_subsystem_boot_image.py`, fixed and re-verified:
  ramdisk zstd magic at the aligned offset, total matches header arithmetic).

**Still blocked on USB:** the phone is not attached as a USB device right now
(`adb devices` empty, no OnePlus/Android USB device on the host), so neither
`fastboot boot` (preferred: RAM-only, no partition write) nor a recovery flash
is possible. USB + fastboot mode is the next owner action; see the session plan
in `docs/bringup/offline-subsystems-2026-11-25.md` §7.

## 5. Rollback

* Running system stays as-is unless a boot is attempted; `boot_a` content is
  unchanged so far.
* If `fastboot boot` is used, a plain power-cycle returns to slot A's current
  image; nothing was written.
* If a flash of `boot_a` is later authorized, rollback is the verified DP-2p
  image `build/matched/boot-dp2p-btf.img` (SHA-256 `45055780…`) via one
  authorized `fastboot flash boot_a`; slot B and NV partitions are never
  touched.
