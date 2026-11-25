# GM1901 board/overlay selection — offline analysis (Phase 0)

Date: 2026-11-20 (Asia/Yekaterinburg). Artifacts analysed: official LineageOS
`lineage-24.0-20261115-nightly-guacamoleb-signed` `boot.img`, `dtbo.img`, `vbmeta.img`
(hashes re-verified locally against the publisher API; see
`docs/evidence/2026-11-20-phase0/artifacts-lineageos-24.0.sha256`).

Labels: OBSERVED = measured on this unit/artifact in this session; UPSTREAM =
third-party source; INFERRED = reasoning from the two; UNTESTED = not yet executed.

## 1. This unit (OBSERVED, ADB read-only)

| Property | Value | Source |
|---|---|---|
| Serial | `37d5a1f7` | `adb devices -l` |
| Model / device | GM1901 / OnePlus7 | `ro.product.model`, `ro.product.device` |
| Installed OS | LineageOS `22.2-20250504-NIGHTLY-guacamoleb` (Android 15) | `ro.lineage.version` |
| Build id / date | `BP1A.250405.007`, 2025-05-04 02:03:48 UTC | `ro.build.id`, `ro.build.date.utc` |
| Security patch | 2025-04-05 | `ro.build.version.security_patch` |
| Build type | userdebug, `ro.debuggable=1`, tags release-keys | `getprop` |
| Vendor fingerprint | `OnePlus/OnePlus7/OnePlus7:12/SKQ1.211113.001/P.202303230244:user/release-keys` | `ro.vendor.build.fingerprint` |
| Slot | `_b` | `ro.boot.slot_suffix` |
| Boot state | `orange` (unlocked bootloader), `ro.boot.flash.locked` unset | `ro.boot.verifiedbootstate` |
| Battery | 18 %, USB powered, max charge current 500 mA, 4.102 V, 32.3 °C | `dumpsys battery` |
| Boot reason | `shutdown,battery` (previous shutdown was battery depletion) | `ro.boot.bootreason` |
| `ro.boot.prjname` | **18857** (project / dtsi number) | `getprop` |
| `ro.boot.hw_version` | **14** (PCB revision used by `oplus,pcb_range`) | `getprop` |
| `ro.boot.rf_version` | 1 | `getprop` |
| `soc_id` / `revision` | **339** / **2.2** | `/sys/devices/soc0/` |
| `platform_version` | 65536 | `/sys/devices/soc0/platform_version` |
| `hw_platform` / `chip_name` | MTP / SDM855 | `/sys/devices/soc0/` |
| `image_variant` | OnePlus7-userdebug | `/sys/devices/soc0/` |

Not readable as `shell` (SELinux): `/proc/device-tree/*`, `/proc/cmdline`,
`/dev/block/by-name/*` contents. `adb root` is refused: "ADB Root access is
disabled by system setting" (LineageOS *Rooted debugging* toggle is off).

## 2. Stock boot image DTB table (OBSERVED, `boot.img`)

Android boot header v2, 4096-byte pages, kernel 49 111 064 B, ramdisk 18 968 243 B
(LZ4), appended DTB section 9 053 968 B at file offset 68 087 808, command line:

```
androidboot.hardware=qcom androidboot.memcg=1 androidboot.usbcontroller=a600000.dwc3
loop.max_part=7 lpm_levels.sleep_disabled=1 msm_rtb.filter=0x237
service_locator.enable=1 swiotlb=2048 androidboot.boot_devices=soc/1d84000.ufshc
```

The DTB section contains **20 concatenated DTBs** — the ABL selection table:

| idx | model | `qcom,msm-id` | `qcom,board-id` | `oplus,dtsi_no` | `oplus,pcb_range` |
|---|---|---|---|---|---|
| 0 | SM8150 v2 SoC | 339 0x20000 | 8 0 | 18821 | 0 55 |
| 1 | SM8150 v1 SoC | 339 0x10000 | 8 0 | 18821 | 0 55 |
| 2 | SM8150P v2 SoC | 361 0x20000 | 8 0 | 18821 | 0 55 |
| 3 | SM8150P v1 SoC | 361 0x10000 | 8 0 | 18821 | 0 55 |
| 4 | SM8150 v2 SoC | **339 0x20000** | 8 0 | **18857** | 0 55 |
| 5 | SM8150 v1 SoC | 339 0x10000 | 8 0 | 18857 | 0 55 |
| 6 | SM8150P v2 SoC | 361 0x20000 | 8 0 | 18857 | 0 55 |
| 7 | SM8150P v1 SoC | 361 0x10000 | 8 0 | 18857 | 0 55 |
| 8–11 | SM8150/P v1/v2 | 339/361 | 8 0 | 18865 | 0 55 |
| 12–15 | SM8150/P v1/v2 | 339/361 | 8 0 | 19801 | 0 55 |
| 16–19 | SM8150/P v1/v2 | 339/361 | 8 0 | 19863 | 0 55 |

Every stock base DTB declares `qcom,board-id = <8 0>` (hardware platform MTP)
and `oplus,pcb_range = <0 55>`. OnePlus's own selection is therefore
`oplus,dtsi_no` (project) plus `oplus,pcb_range` (PCB revision), with
`qcom,msm-id` distinguishing SoC version (v1 0x10000 / v2 0x20000) and
SM8150 (339) from SM8150P (361).

Expected match for this unit (INFERRED from the observed table):
index 4 (`dtsi_no` 18857, `msm-id` 339 0x20000, SM8150 v2) because
`ro.boot.prjname` = 18857 and `soc_id` = 339 with revision 2.2.

**Live confirmation (OBSERVED, same session, read-only root):** the kernel
command line carries the bootloader's own indices — `androidboot.dtb_idx=4`,
`androidboot.dtbo_idx=1` — and the merged live device tree reports
`model = "Qualcomm Technologies, Inc. SM8150 MTP 18857"`,
`qcom,msm-id = <339 0x20000>`, `qcom,board-id = <8 0>`,
`oplus,dtsi_no = <18857>`, `oplus,pcb_range = <12 55>`. The offline prediction
matches the bootloader's actual choice exactly. Details and the full command
line: `device-dump/README.md`.

## 3. Stock DTBO overlay table (OBSERVED, `dtbo.img`)

DTBO table v0: big-endian header, 32-byte entries, entries offset 32, page size
4096, `total_size` 3 213 651 B inside a 25 165 824 B file. Ten overlay fragments:

| idx | model | `oplus,dtsi_no` | `oplus,pcb_range` | `qcom,board-id` |
|---|---|---|---|---|
| 0 | SM8150 MTP 18821 | 18821 | 0 55 | 8 0 |
| 1 | SM8150 MTP 18857 | **18857** | **12 55** | 8 0 |
| 2 | SM8150 MTP 18865 EVT PVT DVT second | 18865 | 43 55 | 8 0 |
| 3 | SM8150 MTP 18865 EVT PVT DVT | 18865 | 12 43 | 8 0 |
| 4 | SM8150 MTP 18865 T0 11 | 18865 | 0 12 | 8 0 |
| 5 | SM8150 MTP 19801 EVT PVT DVT | 19801 | 12 55 | 8 0 |
| 6 | SM8150 MTP 19801 T0 11 | 19801 | 0 12 | 8 0 |
| 7 | SM8150 MTP 19863 EVT PVT DVT second | 19863 | 43 55 | 8 0 |
| 8 | SM8150 MTP 19863 EVT PVT DVT | 19863 | 12 43 | 8 0 |
| 9 | SM8150 MTP 19863 T0 11 | 19863 | 0 12 | 8 0 |

Expected overlay entry for this unit: index 1 (dtsi 18857, pcb range 12–55
contains observed PCB revision 14).

## 4. Upstream mainline requirement (UPSTREAM)

The postmarketOS port patch `0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch`
(`regueiroangel/oneplus7-postmarketos@ca85c2a0`) declares:

```
qcom,msm-id = <339 0x20000>;
qcom,board-id = <0 0>;
```

with the comment that the stock ABL picks such a DTB only for these IDs and
only after `dtbo` is erased. The README's install outline is
`fastboot erase dtbo_a`, rootfs to `userdata`, boot image to `boot_a`.

## 5. Interpretation

- The mainline DTB's `msm-id <339 0x20000>` matches the observed SoC
  (`soc_id` 339, revision 2.2 → SM8150 v2). OBSERVED table above supports it.
- The mainline DTB has no `oplus,dtsi_no`/`oplus,pcb_range`, so the OnePlus
  project/PCB selection path cannot match it. Its `board-id <0 0>` is therefore
  a fallback-match key, not a copy of a stock entry (no stock DTB in this
  artifact declares `board-id <0 0>`; all declare `<8 0>`). INFERRED: the ABL's
  OnePlus-specific match is skipped when the oplus keys are absent, and the
  Qualcomm fallback compares against board id 0/0.
- Why `dtbo` erasure is required is still only UPSTREAM-reported: with the
  overlay present, ABL applies the OnePlus overlay selected for project 18857 /
  PCB 14 to the mainline DTB, and the overlay assumes stock nodes. UNTESTED on
  this unit; the safe first experiment (plan Phase 2) keeps the overlay intact
  and uses `fastboot boot`, which writes nothing.

## 6. Gap and next action

The *exact installed* 22.2-20250504 `boot_b`/`dtbo_b`/`vbmeta_b` cannot be
obtained from the official mirror: LineageOS keeps only the current builds
(device API now lists 23.2 and 24.0 only), and `20250504` URLs return HTTP 404
(checked 2026-11-20). Two ways to close Gate 0's "original image source +
verified digest" requirement:

1. Read-only dump of `boot_b`, `dtbo_b`, `vbmeta_b` via `adb exec-out dd` after
   the owner enables **Settings → System → Developer options → Rooted debugging**
   (`ro.debuggable=1` is already set; only the toggle is off). No partition
   writes, no reboot. This yields the byte-exact installed images and their
   SHA-256 values.
2. Documented compatible replacement kit: official `lineage-24.0-20261115`
   `boot.img` (the official recovery image for this A/B device — install guide:
   "the latest recovery file, named boot.img", `fastboot flash boot boot.img`),
   plus `dtbo.img` and `vbmeta.img`, plus the signed ROM zip for
   `adb -d sideload`. All four SHA-256 values match the publisher. Firmware
   requirement for every current guacamoleb build is **Android 12**; the
   installed vendor fingerprint is Android 12 (`SKQ1.211113.001`), so the
   requirement is believed satisfied (INFERRED from the fingerprint).

## 7. vbmeta-24.0 (OBSERVED, AOSP `avbtool info_image`)

- Header: minimum libavb 1.0; **Flags: 3** → `disable_verity` + `disable_verification`.
- Algorithm `SHA256_RSA4096`; public key sha1 `2597c218aae470a130f61162feaae70afd97f011`.
- Descriptors: hash for `boot` (77 144 064 B) and `dtbo` (3 215 360 B);
  hashtree for `system` (3 583 123 456 B) and `vendor` (1 056 714 752 B).
- Build props in descriptors: OS 17 (`CP2A.260605.016`), system patch 2026-11-01,
  vendor patch 2022-12-05 (OnePlus vendor blobs).

## 8. Recovery identity and partition layout (OBSERVED from the artifact and the device)

The official install guide calls the recovery image "the latest recovery file,
named boot.img" and flashes it with `fastboot flash boot boot.img`; `dtbo.img`
and `vbmeta.img` are the "additional partitions". The artifact confirms this:
`boot.img` ramdisk decompresses (legacy LZ4, 603 cpio entries, 328 regular files)
and contains

```
system/bin/recovery
system/etc/recovery.fstab
system/etc/init/init.qcom.recovery.rc
system/etc/init/servicemanager.recovery.rc
system/etc/init/android.hardware.boot-service.qti.recovery.rc
first_stage_ramdisk/system/etc/fstab.qcom
```

So the published `boot.img` is the boot+recovery image (A/B "recovery as boot").
`ro.bootimage.build.fingerprint` = the same OnePlus Android-12 vendor fingerprint.

`first_stage_ramdisk/system/etc/fstab.qcom` (key rows):

| mount | device | flags |
|---|---|---|
| `/system` | `/dev/block/by-name/system` ext4 | `slotselect,avb,first_stage_mount` |
| `/vendor` | `/dev/block/by-name/vendor` ext4 | `slotselect,avb,first_stage_mount` |
| `/metadata` | `.../metadata` ext4 | `check,formattable,fsverity` |
| `/data` | `.../userdata` ext4 **and** f2fs | `latemount,check,fileencryption=ice,...` |
| `/misc` | `.../misc` emmc | defaults |
| firmware | `modem` vfat, `dsp` ext4, `bluetooth` vfat | `slotselect` |

`system` and `vendor` are real A/B partitions on this unit
(`device: sda13/sda14`, `vendor: sde16/sde44`); there is **no `super`
partition** in `/dev/block/by-name` (122 entries checked), i.e. this is a legacy
A/B device with static system/vendor, and the OTA zip writes those partitions
plus boot/dtbo/vbmeta. This matches the two hashtree descriptors in vbmeta.


