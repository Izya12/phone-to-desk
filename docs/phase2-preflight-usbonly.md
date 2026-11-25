# Phase 2 USB-only RAM boot — preflight (not executed)

Date: 2026-11-20. Image: `oneplus7-gm1901-test-ram.img` (baseline, unchanged).
No boot, no fastboot command, no partition access was performed for this report.

## Device identity and power — OBSERVED (read-only ADB)

| Item | Value |
|---|---|
| Serial / model | `37d5a1f7`, GM1901 (OnePlus 7, `guacamoleb`) |
| ADB state | `device` (authorized), `sys.boot_completed=1` |
| Android build | LineageOS `22.2-20250504-NIGHTLY-guacamoleb`, incremental `6837089661` |
| Vendor firmware | `OnePlus/OnePlus7/OnePlus7:12/SKQ1.211113.001/P.202303230244:user/release-keys` |
| Baseband | `Q_V1_P14,Q_V1_P14` |
| Current slot | `_b` |
| Battery | **100 %**, `USB powered: true` |
| fastboot binary | `fastboot version 37.0.0-14910828` (adb 1.0.41) |

`fastboot` *device-side* identity can only be confirmed after booting the
bootloader, which this preflight does not do (requires the separate approval).

## Image

| Item | Value |
|---|---|
| File | `artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram.img` |
| Size | 18 636 800 B (boot partition limit 100 663 296 B; max-download 805 306 368 B) |
| SHA-256 (recomputed) | `6e242a24ff1160992c4e3f0d275516338ebf3b62e8a68f057ee0be265c9c11a4` |
| Expected | `6e242a24…` → **MATCH** |
| Header / cmdline | Android header v0, page 4096; `console=tty0 loglevel=7 rdinit=/init panic=10 diag=1` |
| Appended DTB | `oneplus,guacamoleb`, `msm-id <339 0x20000>`, `board-id <0 0>` |

## Verified dumps / recovery materials — OBSERVED (hashes recomputed on disk)

`artifacts/device/2026-11-20-slot-b/`:
- `boot_a.img` 100 663 296 B `d90e1de43a0b3d201a0fa0c12ee1016827acb3fa963cd0ae2582c6f7851d5b70`
- `boot_b.img` 100 663 296 B `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d`
- `dtbo_a.img` 25 165 824 B `4e03b331fb34ce3d65cf63d976cc0f630eee8d2c97568cdc2288a696b6dd8d43`
- `dtbo_b.img` 25 165 824 B `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75`
- `vbmeta_a.img` 65 536 B `90973d2b1492acc367e3989f77472690286b3ec5e98e6d0a91d788bf56a5135e`
- `vbmeta_b.img` 65 536 B `b2b061535dac070dbc9a2796e1e0d2bee71f96fc565702e4ec21dd987adb8bbe`

Replacement kit (owner-approved restore target) `artifacts/lineageos/lineage-24.0-20261115/`:
`boot.img` 100 663 296 B `4e4bfc61…`, `dtbo.img` 25 165 824 B `22d4c42a…`,
`vbmeta.img` 4 096 B `0f814b61…`, signed zip 1 206 107 809 B `f746438e…`.

## Recovery path if USB networking does not come up

The image writes nothing, so no data can be lost; the only failure modes are
"bootloader rejects image" or "kernel hangs". Recovery options (physical, no PC
needed):
1. **Force reboot**: hold Power ~10–15 s → device reboots; unmodified Android
   (slot `_b`) comes back.
2. **Bootloader**: hold **Volume Up + Volume Down + Power** → fastboot mode;
   `fastboot reboot` then returns to Android. This also works when USB
   networking inside the RAM system is broken.
3. If the screen stays black but the device is alive, wait for `panic=10` to
   reboot automatically (cmdline), or use option 1.
4. If the bootloader rejects the image, it stays in fastboot; `fastboot reboot`
   is enough.

Only *after* an approved boot will the host side run `adb reboot bootloader`,
`fastboot getvar current-slot`, and `fastboot boot <image>` (single command;
no flashing, no erase, no slot change, DTBO untouched).

## Diagnostic initramfs write-audit — OBSERVED (packed image, scripts only)

Scanned `/init`, `/bin/collect.sh`, `/bin/udhcpc.script` from the actual packed
image (`preflight-usbonly-audit.txt` in the same artifact directory):

- executable mount lines: exactly 6 — `proc`, `sysfs`, `devtmpfs`, `devpts`,
  `tmpfs` (64 MiB, on `/tmp`), `configfs`; **no block devices**;
- no `mkfs`/`fsck`/`swapon`/`mkswap`/`blkid`/`partprobe`/`dd`/`tee`/`flash`
  invocations; the only `/dev/block` reference is `ls /dev/block` in the
  collector (read-only directory listing, kept for the evidence trail);
- initramfs contains **no firmware and no kernel modules** (0 entries);
- memory allocation is tmpfs only (`/tmp`, 64 MiB), console is `tty0`.

## Preflight result

**READY, awaiting explicit owner permission.** All identity/hash/battery/dump/
recovery/audit checks pass. No boot performed. On approval the next commands
are exactly: `adb -s 37d5a1f7 reboot bootloader` → `fastboot -s 37d5a1f7
getvar current-slot` → `fastboot -s 37d5a1f7 boot
artifacts\pmos\2026-11-20-diag\oneplus7-gm1901-test-ram.img`; afterwards:
kernel boot/init/USB gadget/SSH/sysfs/dmesg inspection, export RAM logs before
reboot, then return to Android and re-check the boot/dtbo/vbmeta dump hashes.
