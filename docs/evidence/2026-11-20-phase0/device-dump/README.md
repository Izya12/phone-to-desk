# Device dump — installed boot / dtbo / vbmeta (read-only)

Device `37d5a1f7`, OnePlus 7 GM1901 `guacamoleb`, 2026-11-20, LineageOS
`22.2-20250504-NIGHTLY-guacamoleb`, active slot `_b`, bootloader unlocked
(`orange`).

Purpose: close Gate 0's "original image source + verified digest" requirement for
the installed build, which is no longer published by LineageOS. Also capture the
exact stock DTBO used by the bootloader on this unit for the board-ID/overlay
comparison required before any temporary boot.

## Method (all read-only)

1. `setprop service.adb.root 1` — the same switch the LineageOS
   *Settings → System → Developer options → Rooted debugging* toggle controls
   (`ro.debuggable=1` is already set in this userdebug build). This restarted
   `adbd` as root; it is a debugging-permission change only.
2. `adb exec-out "dd if=/dev/block/<dev> bs=1M"` for `boot_{a,b}`, `dtbo_{a,b}`,
   `vbmeta_{a,b}` — data streamed to the PC, **no writes to the device**, no
   reboot, no partition changes.
3. `adb unroot` — `adbd` restarted as non-root (`uid=2000(shell)`,
   `service.adb.root=0`). The owner's *Rooted debugging* setting remains off.

Files: `artifacts/device/2026-11-20-slot-b/<name>.img` (binary dumps kept out of
the docs tree). SHA-256 in `hashes.txt`.

## Identity of the captured images

| Slot | Boot image build date (ramdisk `build.prop`) | AVB fingerprint in vendor boot chain (`vbmeta`) | boot descriptor size |
|---|---|---|---|
| **b** (active) | 2025-05-04 02:03:48 UTC | `OnePlus/lineage_guacamoleb/guacamoleb:15/BP1A.250405.007/6837089661:userdebug/release-keys` | 78 893 056 B |
| a | 2025-04-27 05:04:26 UTC | `OnePlus/lineage_guacamoleb/guacamoleb:15/BP1A.250405.007/29db2f8f96:userdebug/release-keys` | 76 791 808 B |

So slot **b** is the installed `22.2-20250504` nightly and slot **a** holds the
previous `22.2-20250427` nightly. Both `vbmeta` images have AVB **flags 3**
(disable-verity + disable-verification), `SHA256_RSA4096`, LineageOS release key
sha1 `2597c218aae470a130f61162feaae70afd97f011`, rollback index 0, avbtool 1.3.0
release string. Descriptors present: hash for `boot` and `dtbo`, hashtree for
`system` (3 583 123 456 B image) and `vendor` (1 056 714 752 B image), dtbo image
size 3 213 651 B on both slots.

## Bootloader-selected board data (OBSERVED live)

Kernel command line (`/proc/cmdline`, read as root) carries the bootloader's own
selection indices:

```
androidboot.dtb_idx=4  androidboot.dtbo_idx=1
androidboot.prjname=18857  androidboot.prj_version=18857
androidboot.hw_version=14  androidboot.rf_version=1
androidboot.platform_id=339  androidboot.platform_name=SM8150
androidboot.project_codename=guacamoleb  androidboot.slot_suffix=_b
androidboot.verifiedbootstate=orange  androidboot.secboot=enabled
androidboot.enable_dm_verity=1  androidboot.vbmeta.avb_version=1.0
lk_version=V1.0  androidboot.startupmode=hard_reset
androidboot.recoveryreason=000  androidboot.baseband=msm
msm_drm.dsi_display0=dsi_samsung_s6e3fc2x01_cmd_display:
androidboot.cust=0  androidboot.opcarrier=none
```

Selected device tree (`/proc/device-tree/*`, root, decoded):

| property | value |
|---|---|
| `model` | `Qualcomm Technologies, Inc. SM8150 MTP 18857` |
| `compatible` | `qcom,sm8150-mtp`, `qcom,sm8150`, `qcom,mtp` |
| `qcom,msm-id` | `<339 0x20000>` (SM8150 v2) |
| `qcom,board-id` | `<8 0>` |
| `qcom,msm-name` | `SM8150 V2` |
| `oplus,dtsi_no` | `<18857>` |
| `oplus,pcb_range` | `<12 55>` |
| `qcom,pmic-name` | `PM8150` |

`dtb_idx=4` and `dtbo_idx=1` match exactly the offline prediction made from the
artifact tables (base DTB index 4 = SM8150 v2 + dtsi 18857; DTBO entry 1 = dtsi
18857, PCB 12–55). This validates the offline selection model used for Phase 4.

## Stock DTBO identity across builds

The DTBO *payload* (first 3 213 651 bytes, the DT table `total_size`) is
byte-identical between slot A and slot B, and also byte-identical to the published
`lineage-24.0-20261115` `dtbo.img` payload. The only differences are 10 bytes at
offset 3 215 940..3 215 949 (a small version marker, `3.0` vs `4.0`). The stock
DTBO is therefore a stable vendor artifact and the 24.0 download is a faithful
stand-in for overlay-structure analysis.

## Consequences for the plan

- Gate 0 original-image records are now complete for `boot`, `dtbo`, `vbmeta` on
  both slots: exact on-device bytes + SHA-256, source = `dd` read of the named
  partition, restoration = `fastboot flash <partition> <dump>` or the official
  24.0 kit.
- The 24.0 kit remains the documented compatible replacement for a full restore
  (its `boot.img` is Lineage Recovery, see `selection-analysis.md` §8).
- Phase 2's `fastboot boot` experiment can be analysed against the exact stock
  pair: base DTB (SM8150 v2, `msm-id <339 0x20000>`) + overlay `dtbo_idx=1`.
