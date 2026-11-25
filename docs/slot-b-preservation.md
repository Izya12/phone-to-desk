# Android slot B preservation policy — GM1901 (owner decision, 2026-11-21)

**Status: MANDATORY, effective 2026-11-21.** Slot B is the original Android
recovery/boot environment. It is **not** available for Linux experiments.

## 1. Rules

1. Linux development and experiments are restricted to **slot A**.
2. Never flash, erase, format, repurpose or overwrite any slot-B partition,
   including `boot_b`, `dtbo_b`, `vbmeta_b`, `system_b`, `vendor_b`, `modem_b`,
   `dsp_b`, `bluetooth_b` and every other `_b` partition.
3. Never execute `fastboot set_active b`, `fastboot --set-active=b`,
   `bootctl set-active-boot-slot 1` or any equivalent slot switch without a
   **separate explicit owner request**.
4. Slot B is never a temporary boot-image test target, rollback target or
   staging area.
5. Preserve shared firmware, calibration and NV partitions: `persist`, `fsg`,
   `modemst1`, `modemst2` and all other shared partitions.
6. The shared `userdata` partition has **already been overwritten** by the
   postmarketOS installation. Android slot-B bootability is therefore
   **unverified**; do not claim Android remains fully operational because the
   slot-B boot partitions are intact.
7. Do not attempt an Android boot test or let Android initialise/format shared
   `/data`; that could destroy the installed Linux root filesystem.
8. All future USB-C, Type-C, DisplayPort and DRM/KMS patches target the existing
   **slot-A Linux baseline only**.
9. Preserve the current working slot-A image (UFS HS-G3, Bluetooth GPIO46,
   Wi-Fi). Every new slot-A image requires explicit owner authorization before
   flashing.
10. Do not modify A/B slot metadata, bootloader retry counters, Android AVB
    metadata or partition layouts as part of offline experimentation.

## 2. Verified slot-B material (OBSERVED)

Backups made in Phase 0, before any Linux write, stored at
`artifacts/device/2026-11-20-slot-b/` (with `SHA256SUMS`):

| File | Bytes | SHA-256 |
|---|---|---|
| `boot_b.img` | 100 663 296 | `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d` |
| `dtbo_b.img` | 25 165 824 | `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75` |
| `vbmeta_b.img` | 65 536 | `b2b061535dac070dbc9a2796e1e0d2bee71f96fc565702e4ec21dd987adb8bbe` |
| `boot_a.img` (original Android slot-A image) | 100 663 296 | `d90e1de43a0b3d201a0fa0c12ee1016827acb3fa963cd0ae2582c6f7851d5b70` |
| `dtbo_a.img` (original) | 25 165 824 | `4e03b331fb34ce3d65cf63d976cc0f630eee8d2c97568cdc2288a696b6dd8d43` |
| `vbmeta_a.img` (original) | 65 536 | `90973d2b1492acc367e3989f77472690286b3ec5e98e6d0a91d788bf56a5135e` |

**Device integrity re-check, 2026-11-21 16:41 UTC (read-only):**

| Device node | SHA-256 read from the device | Matches backup |
|---|---|---|
| `/dev/disk/by-partlabel/boot_b` | `09f1d4fe…2c612d` | **yes** |
| `/dev/disk/by-partlabel/dtbo_b` | `9ddc90cf…5b4f8e75` | **yes** |
| `/dev/disk/by-partlabel/vbmeta_b` | `b2b06153…987adb8bbe` | **yes** |

Evidence file:
`artifacts/displayport/20261121-1640/slot-b-integrity-check-20261121T1642Z.txt`.

## 3. Slot-B partition inventory (read-only, 2026-11-21 16:40 UTC)

`boot_b` 100 663 296 B · `dtbo_b` 25 165 824 B · `vbmeta_b` 65 536 B ·
`system_b` 3 640 655 872 B · `vendor_b` 1 073 741 824 B · `odm_b` 104 857 600 B ·
`modem_b` 314 572 800 B · `dsp_b` 67 108 864 B · `bluetooth_b` 1 048 576 B ·
`abl_b` 8 388 608 B · `xbl_b` 3 670 016 B; the full `*_b` list also contains
`LOGO_b aop_b cmnlib64_b cmnlib_b devcfg_b fw_ufs1…5_b hyp_b imagefv_b
keymaster_b mdtp_b mdtpsecapp_b multiimgoem_b qupfw_b storsec_b tz_b
uefisecapp_b xbl_config_b`.

Only `boot_b`, `dtbo_b` and `vbmeta_b` have byte-exact local backups. The other
`_b` partitions were **never written** by this project and are **not backed up
locally**; they must not be touched.

## 4. Shared firmware / calibration partitions

`persist` (33 554 432 B), `fsg` (2 097 152 B), `modemst1` (2 097 152 B),
`modemst2` (2 097 152 B), plus the shared `modem`, `bluetooth`, `modemst*` and
other vendor partitions: preserved, never written, and excluded from every
experiment.

## 5. Preserved vs unverified — keep the distinction

| Statement | Status |
|---|---|
| Slot-B partitions (`boot_b`, `dtbo_b`, `vbmeta_b`, `system_b`, `vendor_b`, …) are preserved | **OBSERVED** — hashes above match the Phase-0 backups; no `_b` write exists in the project audit |
| Android is fully operational / bootable from slot B | **NOT VERIFIED — DO NOT CLAIM.** The shared `userdata` now holds the pmOS GPT image; Android user data and FBE keys are gone, so a normal Android boot cannot succeed without formatting `/data` |
| Shared Android `userdata` was replaced by Linux | **OBSERVED** — pmOS installation step |
| Slot B is protected from all further Linux experiments | **POLICY** — this document |

## 6. Write audit (journal-based)

Actual destructive operations in the project so far: `fastboot erase dtbo_a`,
`fastboot flash boot_a` (initial install and one recovery restore),
`fastboot flash userdata` (pmOS combined image), `fastboot set_active a`
(initial slot selection and one recovery). **No `_b` partition was ever
written.** Slot switches were performed in earlier phases before this rule; from
now on they are prohibited without a separate explicit owner request.

## 7. Rollback assets for Linux (slot A only)

| Asset | SHA-256 | Where |
|---|---|---|
| Validated Stage A image (current Linux baseline) | `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` | device `/home/pmos/ufs-production-stageA.img`, local `artifacts/displayport/20261121-1640/candidate-stage-a/` |
| Production BT/G3 image | `8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b` | device `/home/pmos/ufs-production-bt4.img` |
| Android-era `boot_a` rollback image (untouched) | `470b330172236b3dcf872886cbc3d9139e91609fead706990bb8b585152a3e1d` | device `/home/pmos/boot_a-rollback.img` |

Rollback for a future slot-A experiment = re-flash an authorized `boot_a` image
(`fastboot flash boot_a <image>` or on-device `dd`), **never** a slot switch.
Flashing requires explicit owner authorization.

## 8. Verification commands (read-only)

```sh
# device side (root read-only)
sudo sha256sum /dev/disk/by-partlabel/boot_b /dev/disk/by-partlabel/dtbo_b \
                 /dev/disk/by-partlabel/vbmeta_b
# host side
sha256sum artifacts/device/2026-11-20-slot-b/{boot_b,dtbo_b,vbmeta_b}.img
```

The three values must match the table in §2. A mismatch means an unauthorized
write happened: stop and investigate before any further work.
