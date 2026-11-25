# Phase 0 — baseline and recovery: CLOSED, Gate 0 PASSED

Updated 2026-11-20 (Asia/Yekaterinburg), end of the bootloader rehearsal.
Device `37d5a1f7`, OnePlus 7 GM1901 (`guacamoleb`), LineageOS
`22.2-20250504-NIGHTLY-guacamoleb`, slot `_b`, bootloader unlocked (`orange`),
verified back in Android after the rehearsal.

**Gate 0 passed on 2026-11-20.** All gate requirements are either evidenced or
waived by an explicit owner decision (recorded below). Next open work is Phase 1
(build host and reproducible build) and Phase 2 (diagnostic `fastboot boot`
image).

Evidence: `docs/evidence/2026-11-20-phase0/` (index at the end), exact partition
dumps in `docs/evidence/2026-11-20-phase0/device-dump/`, binaries under
`artifacts/device/2026-11-20-slot-b/`, kit under
`artifacts/lineageos/lineage-24.0-20261115/`.

## Gate 0 checklist — final

| Gate 0 requirement | State | Evidence |
|---|---|---|
| Phone charged before bootloader work | **PASS by owner decision** — work continued at 40 % (owner: "продолжай работу при текущем заряде"); bootloader round trip completed without power issues (battery-voltage 4.125 V, `battery-soc-ok: yes`) | `battery.txt`, `bootloader-rehearsal/README.md` |
| Personal data backed up and readable on PC | **WAIVED by owner** — "не нужен, телефон не используется" (no personal data in use on this unit) | journal entry |
| Matching recovery build + required images, checksums verified | **PASS** — official LineageOS 24.0-20261115 kit (`boot.img`/`dtbo.img`/`vbmeta.img`/ROM zip), all SHA-256 match the publisher; exact 22.2 build is unpublished (see below) | `artifacts-lineageos-24.0.sha256` |
| Vendor firmware requirement recorded | **PASS** — Android 12 required; installed vendor fingerprint is Android 12 (`SKQ1.211113.001`) | `wiki-install.html`, `getprop-baseline.txt` |
| Per-partition record: slot, source, digest, restoration, success test | **PASS** — exact installed `boot`/`dtbo`/`vbmeta` on both slots captured read-only, plus replacement kit digests and restore paths | `device-dump/README.md`, table below |
| Bootloader accessible, layout queried, successful return to Android | **PASS** — rehearsal: `current-slot: b`, `slot-count 2`, `has-slot:boot: yes`, `unlocked: yes`, `secure: yes`, `oem device-info`; `fastboot reboot` returned to the same LineageOS build in 50 s | `bootloader-rehearsal/README.md` |
| Package inspected offline | **PASS** — boot header v2, 20-DTB selection table, DTBO table (10 overlays), AVB descriptors/flags; bootloader selection confirmed live (`dtb_idx=4`, `dtbo_idx=1`) | `selection-analysis.md`, `device-dump/README.md` |
| Destructive restore drill | **NOT EXERCISED** — requires its own authorization; not needed for the write-free Phase 2 experiment | — |

## Owner decisions recorded

| Decision | Owner answer | Effect on plan |
|---|---|---|
| Proceed at the current battery level | Yes ("продолжай работу при текущем заряде") | Bootloader rehearsal done at 40 %; later hardware steps still require a fresh battery reading |
| Personal-data backup | Not needed ("не нужен, телефон не используется") | Backup gate waived; `userdata` will still be treated as disposable only after owner confirmation at Phase 6 |
| Rooted debugging | "Готово" | Not required — exact images were already captured via the same `service.adb.root` switch and reverted; `adbd` is back to non-root |
| Bootloader rehearsal | Permission granted | Rehearsal executed and passed |
| Restore target (D1) | "Номер текущей сборки не важен, в случае восстановления установить актуальный LineageOS" | **D1 resolved**: use the current official LineageOS (24.0-20261115 kit, already verified) for any full restore; exact 22.2 builds are not needed |
| Phase 1 build host (D2) | not answered yet | **Open** — needs a Linux host (WSL2 Ubuntu / Hyper-V VM / external Linux PC) before Phase 1 can start |

## Bootloader rehearsal summary

| Query | Result |
|---|---|
| `fastboot devices` | `37d5a1f7 fastboot` (same serial as ADB) |
| `current-slot` / `slot-count` | `b` / `2` |
| `has-slot:boot` | `yes` |
| `has-slot:dtbo`, `has-slot:vbmeta` | unsupported by this ABL (`GetVar Variable Not found`) |
| `unlocked` / `secure` | `yes` / `yes` |
| `product` / `variant` | `msmnile` / `SDM UFS` |
| `battery-voltage` / `battery-soc-ok` | 4125 mV / yes |
| `max-download-size` | 805 306 368 B |
| `oem device-info` | Verity mode true; Device unlocked true; critical unlocked false; Charger screen enabled true |
| `getvar all`, `is-userspace`, `version-bootloader` | unsupported (`unknown command` / not found) |
| `partition-size:dtbo` / `:system` | 24 MiB / 3 640 655 872 B (match sysfs) |
| `fastboot reboot` → Android | ADB after 16 s, `sys.boot_completed=1` after 50 s, build/slot unchanged, battery 40 % |

Host prerequisite fixed during the rehearsal: Windows had no driver for
`USB\VID_18D1&PID_D00D`; the owner installed the "Android Bootloader Interface"
driver (Google, Inc., WinUSB service). It must stay installed for Phase 2
`fastboot boot`.

## Captured installed images (exact, read-only `dd`)

| Image | SHA-256 | Bytes | Build |
|---|---|---|---|
| `boot_b` | `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d` | 100 663 296 | installed 22.2-20250504 (ramdisk 2025-05-04 02:03:48 UTC) |
| `dtbo_b` | `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75` | 25 165 824 | DT table 3 213 651 B |
| `vbmeta_b` | `b2b061535dac070dbc9a2796e1e0d2bee71f96fc565702e4ec21dd987adb8bbe` | 65 536 | fingerprint `…/6837089661…`, AVB flags 3 |
| `boot_a` | `d90e1de43a0b3d201a0fa0c12ee1016827acb3fa963cd0ae2582c6f7851d5b70` | 100 663 296 | previous nightly 22.2-20250427 |
| `dtbo_a` | `4e03b331fb34ce3d65cf63d976cc0f630eee8d2c97568cdc2288a696b6dd8d43` | 25 165 824 | DT table identical to slot b |
| `vbmeta_a` | `90973d2b1492acc367e3989f77472690286b3ec5e98e6d0a91d788bf56a5135e` | 65 536 | fingerprint `…/29db2f8f96…`, AVB flags 3 |

Read-only partition map: `boot_{a,b}` 96 MiB (`sde11`/`sde39`), `dtbo_{a,b}`
24 MiB (`sde18`/`sde46`), `vbmeta_{a,b}` 64 KiB (`sde17`/`sde45`),
`system_{a,b}` 3 640 655 872 B (`sda13`/`sda14`), `vendor_{a,b}`
1 073 741 824 B (`sde16`/`sde44`), `metadata` 16 MiB (`sda17`), `misc` 1 MiB
(`sda3`), `userdata` 243 561 607 168 B (`sda19`). No `super` partition (legacy
A/B with static slot-select `system`/`vendor`).

## Bootloader selection — OBSERVED

`/proc/cmdline`: `androidboot.dtb_idx=4`, `androidboot.dtbo_idx=1`,
`prjname=18857`, `hw_version=14`, `platform_id=339`, `platform_name=SM8150`,
`project_codename=guacamoleb`, `slot_suffix=_b`, `verifiedbootstate=orange`,
`secboot=enabled`, `enable_dm_verity=1`, `lk_version=V1.0`. Live device tree:
`model` "Qualcomm Technologies, Inc. SM8150 MTP 18857", `qcom,msm-id
<339 0x20000>`, `qcom,board-id <8 0>`, `oplus,dtsi_no <18857>`,
`oplus,pcb_range <12 55>`. Matches the offline artifact analysis exactly.

## Affected partitions (Phase 2/6 touch points)

| Partition | Block dev | Installed (b) | Replacement kit / restore | Restoration interface | Success test |
|---|---|---|---|---|---|
| `boot_a`/`boot_b` | `sde11`/`sde39` | `09f1d4fe…` (b), `d90e1de4…` (a) | `boot.img` `4e4bfc61…` = Lineage Recovery | `fastboot flash boot <img>`; exact restore with the dumped images | recovery UI appears, sideload succeeds, system boots |
| `dtbo_a`/`dtbo_b` | `sde18`/`sde46` | `9ddc90cf…` (b), `4e03b331…` (a); payload identical | `dtbo.img` `22d4c42a…` | `fastboot flash dtbo <img>` | boot proceeds, no DTBO error |
| `vbmeta_a`/`vbmeta_b` | `sde17`/`sde45` | `b2b06153…` (b), `90973d2b…` (a), flags 3 | `vbmeta.img` `0f814b61…`, flags 3 | `fastboot flash vbmeta <img>` | bootloader accepts, device boots |
| `system_a`/`system_b` | `sda13`/`sda14` | 22.2-20250504 / 22.2-20250427 | current LineageOS zip (owner decision) | Lineage Recovery → `adb -d sideload` | sideload success, first boot |
| `vendor_a`/`vendor_b` | `sde16`/`sde44` | same builds | current LineageOS zip | Lineage Recovery → `adb -d sideload` | sideload success, first boot |
| `userdata` | `sda19` | 226.8 GiB, owner says not needed | owner decision | rebuild/format acceptable per Phase 6 authorization | — |
| `metadata`, `misc`, `frp` | `sda17`, `sda3`, `sda6` | untouched by Linux experiments | — | not needed | — |

Phase 2's first experiment is `fastboot boot` — temporary, writes **no**
partition; the table above is the Phase 6 safety net.

## Why the exact 22.2 build is not downloadable

The LineageOS API lists only `24.0-20261115`, `24.0-20261108`, `23.2-20261004`
for `guacamoleb`; `/full/guacamoleb/20250504/*` returns HTTP 404; archive.org and
public mirrors do not carry it. The installed build survives as the on-device
images captured above (sufficient for `boot`/`dtbo`/`vbmeta` restore); full-ROM
restore uses the current official build per the owner's decision.

## Evidence index (`docs/evidence/2026-11-20-phase0/`)

| File / dir | Content |
|---|---|
| `bootloader-rehearsal/` | owner-permission rehearsal: raw `getvar`/`oem` transcript, `getvar all` failure, return-to-Android proof, driver note |
| `device-dump/` | exact installed boot/dtbo/vbmeta: method, hashes, partition map, live cmdline/DT values |
| `selection-analysis.md` | board-ID/DTB/DTBO/AVB offline analysis + live confirmation |
| `getprop-baseline.txt`, `battery.txt`, `block-by-name.txt` | initial device baseline |
| `lineageos-api-builds-guacamoleb.json`, `wiki-install.html` | publisher build list and official install guide |
| `artifacts-lineageos-24.0.sha256` | local hashes of the verified replacement kit |
| `boot-24.0.json`, `dtbo-24.0.json`, `boot-dtb-table-24.0.json`, `vbmeta-24.0.json` | machine-readable parses of the kit |
| `device-dump/*.json`, `device-dump/*-dtb-table.json` | machine-readable parses of the installed images |
| `avbtool-info-vbmeta-24.0.txt` | AOSP avbtool report for the replacement vbmeta |
| `upstream-port/` | pinned upstream port files with SHA-256 |

Tools: `tools/inspect_android_images.py`, `tools/enumerate_dtb.py`,
`tools/report_images.py`, `tools/vendor/avbtool.py` (AOSP, unmodified),
`tools/vendor/usb_driver*` (Google USB driver packages kept for host reference).

## Next

1. **Phase 1** — decide the Linux build host (D2), pin `pmbootstrap` and
   `pmaports` revisions, apply patches 0004/0006 to the kernel package, build
   kernel + device package, `pmbootstrap install`/`export`, record hashes; see
   `docs/phase1-notes.md`.
2. **Phase 2** — build the RAM-only diagnostic image and prepare the owner-run
   `fastboot boot` experiment against the exact stock pair recorded here.
