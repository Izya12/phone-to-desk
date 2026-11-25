# Phase 3 — Android restoration plan for the GM1901

Companion to [phase3-installation-plan.md](phase3-installation-plan.md).
Applies **after** the authorized upstream postmarketOS installation (erase
`dtbo_a`, flash `boot_a`, flash the combined image to `userdata`,
`set_active a`).

Labels: **OBSERVED**, **UPSTREAM**, **INFERRED**, **UNTESTED**.

---

## 1. What the installation changes, and what survives

| Area | After the installation | Notes |
|---|---|---|
| `dtbo_a` | erased | slot A overlay gone; slot B overlay untouched |
| `boot_a` | pmOS Android-boot image | replaced |
| `userdata` | pmOS GPT image | **all Android user data destroyed**; shared by both slots |
| `misc` | bootloader control block updated | written by `set_active a`, not by us |
| `boot_b`, `dtbo_b`, `vbmeta_b` | **byte-identical to today** | hashes in §5 |
| `vbmeta_a` | unchanged | AVB flags 3 = verification disabled; not needed by pmOS |
| `system_a/b`, `vendor_a/b`, `product`, `odm` | **unchanged** | Android system images and the Android 12 vendor firmware remain |
| `modem*`, `dsp*`, `bluetooth*`, `persist`, `fsg`, `modemst1/2` | **never touched** | explicit prohibition |

Consequences:

* With slot A active, the phone boots postmarketOS; Android is not reachable.
* With slot B active, the ABL would load the untouched Android `boot_b` — but
  Android cannot boot normally because `/data` no longer exists as Android
  knows it (the partition holds a pmOS GPT image, and the FBE keys are gone).
  **Keeping slot B therefore preserves the Android system, not a bootable
  Android state.** A data format is required; the boot/dtbo/vbmeta restore is
  normally *not* needed for route A.

---

## 2. Route A (preferred, fastest): back to the existing Android build on slot B

Requirements: working fastboot (OBSERVED today), the LineageOS 24.0 kit
`boot.img` (hash-verified, §5), USB cable.

1. Enter fastboot from a powered-off phone: hold **Vol Up + Vol Down + Power**
   until the OnePlus Fastboot Mode screen appears (standard OnePlus ABL key
   combo; manual key-combo entry on this unit is **UNTESTED** — the two ADB-
   initiated entries were OBSERVED).
2. Verify identity, then select slot B:

   ```powershell
   $fb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
   $id = '37d5a1f7'
   & $fb -s $id getvar current-slot        # currently a after the install
   & $fb -s $id set_active b
   & $fb -s $id getvar current-slot        # MUST answer b
   ```

3. Enter the recovery **without writing any partition** — two candidates:

   ```powershell
   # (a) preferred: byte-exact backup of the Android boot_b partition (the
   #     recovery/kernel pair that matches the installed 22.2 system)
   & $fb -s $id boot C:\AI\phone-to-desk\artifacts\device\2026-11-20-slot-b\boot_b.img

   # (b) alternative: the LineageOS 24.0 kit recovery image
   & $fb -s $id boot C:\AI\phone-to-desk\artifacts\lineageos\lineage-24.0-20261115\boot.img
   ```

   Background (UPSTREAM, saved wiki page
   `docs/evidence/2026-11-20-phase0/wiki-install.html`): for this A/B device the
   recovery **is** the file named `boot.img` (recovery-as-boot) and the official
   procedure is `fastboot flash boot boot.img`, then reboot and **select
   Recovery in the boot menu**. RAM-booting with `fastboot boot` is the
   project-side alternative that writes nothing; `fastboot boot` executes
   supplied images on this ABL (OBSERVED, Phase 2 Control A), but RAM-booting
   **this recovery image is UNTESTED**. The official flash path (separate write
   authorization required) is `fastboot -s 37d5a1f7 flash boot_b …\boot.img` —
   explicit slot-B name, because the wiki's unqualified `flash boot` targets
   whatever slot is active.
   Recovery status of each operation (no recovery test was executed):

   | Operation | Status |
   |---|---|
   | fastboot entry by key combo (Vol Up + Vol Down + Power) | documented (UPSTREAM), **UNTESTED** on this unit |
   | `fastboot boot` of the recovery image (backup or kit) | `fastboot boot` executes images OBSERVED; this recovery image **UNTESTED** |
   | `fastboot flash boot_b` + boot-menu Recovery | documented (UPSTREAM), **UNTESTED** |
   | Format data / factory reset | documented (UPSTREAM), **UNTESTED** |
   | `adb sideload` of the kit ROM | documented (UPSTREAM), **UNTESTED** |

4. In recovery: **Factory reset → Format data/factory reset**, confirm. This
   recreates the Android filesystems and FBE state in `userdata`
   (and clears the encryption metadata).
5. Reboot to system. First Android boot performs the normal factory-reset
   setup. The running build is the original 22.2 nightly `6837089661` on slot B
   (system/vendor never changed).

If the recovery-as-boot route does not work, use route B.

Notes:
* `fastboot -w` (erase `userdata`/`metadata`) is an alternative in principle,
  but it leaves the partition unformatted and Android's own reformat is not
  guaranteed on this Android 12 vendor; recovery format is the safer documented
  path. `fastboot -w` is therefore **not** part of the plan.
* The RAM-boot variant of route A writes nothing. The official route (flashing
  the recovery to `boot_b` before entering recovery) and route B do write
  slot-B `boot`/`dtbo`/`vbmeta`; those writes need their own authorization.

---

## 3. Route B (clean reinstall, if slot B Android does not return): LineageOS 24.0 kit

The installed 22.2 nightly is no longer published; the 24.0 kit is the
documented compatible replacement (firmware requirement Android 12, satisfied by
the installed Android 12 vendor). Exact files and hashes in §5.

1. Enter fastboot, verify `getvar product` = `msmnile`, `current-slot`, battery.
2. Put recovery on slot B and install the kit (all writes to slot B):

   ```powershell
   & $fb -s $id set_active b
   & $fb -s $id flash boot_b  C:\AI\phone-to-desk\artifacts\lineageos\lineage-24.0-20261115\boot.img
   & $fb -s $id flash dtbo_b  C:\AI\phone-to-desk\artifacts\lineageos\lineage-24.0-20261115\dtbo.img
   & $fb -s $id flash vbmeta_b C:\AI\phone-to-desk\artifacts\lineageos\lineage-24.0-20261115\vbmeta.img
   ```

3. Reboot into recovery. The documented (UPSTREAM) way is: reboot, then
   **select Recovery in the boot menu** with the Volume keys.
   `fastboot -s $id reboot recovery` is a convenience whose ABL support here is
   **UNTESTED**; if it does not land in recovery, use the boot menu (last
   resort: `fastboot boot` the kit `boot.img`).
4. In recovery, choose **Apply update → Apply from ADB**, then:

   ```powershell
   & "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" -s $id sideload `
       C:\AI\phone-to-desk\artifacts\lineageos\lineage-24.0-20261115\lineage-24.0-20261115-nightly-guacamoleb-signed.zip
   ```

   The A/B OTA installs into the *inactive* slot and activates it. Recovery will
   then ask to wipe data — accept (userdata must be reformatted anyway).
5. Reboot. Result: fresh LineageOS 24.0; the original 22.2 system on slot B
   remains as the fallback slot until the new system takes over.

---

## 4. Restoring the exact original boot/dtbo/vbmeta (if ever needed)

Only under a separate recovery authorization. All six images are byte-exact
backups of today's partitions and were re-hashed on 2026-11-20.

```powershell
# preferred: restore everything exactly as captured, both slots
& $fb -s $id flash boot_a   C:\AI\phone-to-desk\artifacts\device\2026-11-20-slot-b\boot_a.img
& $fb -s $id flash dtbo_a   C:\AI\phone-to-desk\artifacts\device\2026-11-20-slot-b\dtbo_a.img
& $fb -s $id flash vbmeta_a C:\AI\phone-to-desk\artifacts\device\2026-11-20-slot-b\vbmeta_a.img
& $fb -s $id flash boot_b   C:\AI\phone-to-desk\artifacts\device\2026-11-20-slot-b\boot_b.img
& $fb -s $id flash dtbo_b   C:\AI\phone-to-desk\artifacts\device\2026-11-20-slot-b\dtbo_b.img
& $fb -s $id flash vbmeta_b C:\AI\phone-to-desk\artifacts\device\2026-11-20-slot-b\vbmeta_b.img
```

Then select the slot to boot (`set_active b`) and format `userdata` via recovery
as in route A/B. Restoring these three partitions on slot B is normally
unnecessary because the installation never writes them.

---

## 5. Verified material for the restore

| Item | Bytes | SHA-256 |
|---|---|---|
| `artifacts/device/2026-11-20-slot-b/boot_a.img` | 100 663 296 | `d90e1de43a0b3d201a0fa0c12ee1016827acb3fa963cd0ae2582c6f7851d5b70` |
| `…/dtbo_a.img` | 25 165 824 | `4e03b331fb34ce3d65cf63d976cc0f630eee8d2c97568cdc2288a696b6dd8d43` |
| `…/vbmeta_a.img` | 65 536 | `90973d2b1492acc367e3989f77472690286b3ec5e98e6d0a91d788bf56a5135e` |
| `…/boot_b.img` | 100 663 296 | `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d` |
| `…/dtbo_b.img` | 25 165 824 | `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75` |
| `…/vbmeta_b.img` | 65 536 | `b2b061535dac070dbc9a2796e1e0d2bee71f96fc565702e4ec21dd987adb8bbe` |
| `artifacts/lineageos/lineage-24.0-20261115/boot.img` | 100 663 296 | `4e4bfc6117cf3121e0d7b5cd15dfd43f4d286529df6687e573167fd9b2767cca` |
| `…/dtbo.img` | 25 165 824 | `22d4c42a08cb56c5a48bece8548f7654636d71a485111dd0d64e00e809c1ada9` |
| `…/vbmeta.img` | 4 096 | `0f814b617f73ce112e1a61451be02c5ed7d47cfcea85a9453ba13c58bd84c7a3` |
| `…/lineage-24.0-20261115-nightly-guacamoleb-signed.zip` | 1 206 107 809 | `f746438e9d6b68c86ba19b9dbe2445ecc0fc47faafc3b3a7a490b48a2971a782` |

---

## 6. What is not a recovery path

* **EDL/QDL** (`05c6:900e` Sahara/Firehose): no verified programmer, no verified
  loader for this unit, and the repository's `sahara_reset.py` only *resets* out
  of crash-dump mode; it does not flash. Do not plan around EDL.
* **Relocking the bootloader**: prohibited; it would change the security state
  and may brick the installation.
* **`fastboot oem` commands**: unknown semantics on this ABL; not used.
* **Writing modem/persist partitions from backups**: no such backups exist and
  none are needed for this installation or its rollback.

---

## 7. Honest assessment

| Route | Complexity | Exercise status |
|---|---|---|
| A — set_active b + recovery format data | one fastboot session + recovery UI + one boot | **UNTESTED**; every component (fastboot, kit boot.img, boot_b) is independently verified |
| B — LineageOS 24.0 kit + sideload | one fastboot session + recovery + sideload + first boot | **UNTESTED**; kit and ROM zip hash-verified; official documented flow |
| Exact partition restore | six fastboot writes | images **OBSERVED** byte-exact; write path **UNTESTED** |

Route A is expected to be enough because the Android system partitions are never
written by the pmOS installation. Route B exists for the case where the old
system partition or vendor firmware turns out to be unusable.
