# Phase 3 — upstream postmarketOS installation: readiness and command plan

Date: 2026-11-20. Method: the original upstream procedure
[`regueiroangel/oneplus7-postmarketos@ca85c2a0`](https://github.com/regueiroangel/oneplus7-postmarketos/tree/ca85c2a02549be25db542186e1cb4ee3bd7a12d7):
device tree patch `0004`, charging patch `0006`, package
`device-oneplus-guacamoleb`, root filesystem on `userdata`, kernel boot image on
`boot_a`, `dtbo_a` erased.

**Status: DESTRUCTIVE STAGE STARTED — three writes DONE, slot activation
PENDING (2026-11-20 22:01–22:14).**
Owner instruction "start" was given; `dtbo_a` erased, `boot_a` flashed with the
pmOS image, `userdata` flashed with the combined image (after fixing an ABL
download limitation with `-S 128M`). The final step `set_active a` was **not
accepted** because the ABL fastboot session degrades after the large write; the
active slot is still `b`. A fresh fastboot session (hardware key combo) is
needed to finish. Full run log and current state:
[phase3-install-run-1.md](phase3-install-run-1.md).

Pre-installation verification (second bounded pass, 2026-11-20): **all five
mandatory checks PASS** — kernel config and final initramfs inspected for loop/
GPT/UFS/ext4 and `losetup --sector-size`, fastboot sparse splitting confirmed
from the installed client, Windows 11 NCM driver confirmed, LineageOS A/B
recovery procedure checked, automatic rootfs expansion proven offline. Details:
[phase3-boot-path-verification.md](phase3-boot-path-verification.md).

Evidence labels: **OBSERVED** (measured on this unit or produced in this
session), **UPSTREAM** (author's repository/README at the pinned commit),
**INFERRED** (reasoning, basis given), **UNVERIFIED** (not yet exercised).

---

## 0. What changed relative to the earlier project phases

The earlier Phase 1 build used `pmbootstrap install --split`, which produces a
separate `root.img`/`boot.img` partition pair (the `fastboot-bootpart` flow).
The upstream method is the **combined** image flow: `pmbootstrap install`
without `--split` produces `<device>.img`, a GPT disk image with a
`pmOS_boot` + `pmOS_root` pair, which is flashed **as a whole** into the
Android `userdata` partition. The postmarketOS initramfs detects this layout
by `losetup --partscan --sector-size 4096` inside `userdata`
(`mount_subpartitions()`), which is exacty what the pinned upstream device tree
and deviceinfo are written for.

The split Phase 1 artifacts (`oneplus-guacamoleb-root.img`, `…-boot.img`,
`boot.img 148b90de…`) are therefore **superseded as install payload**; they are
kept as history. The new combined image and the matching boot image were built
again from the same pinned sources, the same cached kernel/device APKs and the
same pmbootstrap configuration — **no source, kernel config or package was
changed or rebuilt**.

---

## 1. Upstream parity (Phase 1 of the task)

| Item | Required by upstream | Verified here | Label |
|---|---|---|---|
| Port revision | `ca85c2a02549be25db542186e1cb4ee3bd7a12d7` | build volume `/root/port` HEAD = pin, worktree clean | OBSERVED |
| `0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch` | present, unmodified | git blob `0bc029f2…` (= GitHub blob), sha256 `581b0ec0…` | OBSERVED |
| `0006-power-supply-qcom-smbx-smb5-limits-and-aicl.patch` | present, unmodified | git blob `3ec279d4…` (= GitHub blob), sha256 `cea483b2…` | OBSERVED |
| `patches/device-oneplus-guacamoleb/{APKBUILD,deviceinfo}` | present, unmodified | git blobs `902819ed…`/`b8c9505a…` (= GitHub), byte-identical to `device/testing/device-oneplus-guacamoleb/` | OBSERVED |
| Patch order in kernel APKBUILD | 0004 then 0006 after 0001–0003 | `source=` list: 0001, 0002, 0003, **0004, 0006**; `sha512sums` match the files on disk (`13866bb6…`, `bf0a3c23…`) | OBSERVED |
| Kernel package | `linux-postmarketos-qcom-sm8150` 7.0 series | 7.0.0-r3, source tag `v7.0.0-sm8150` (`8e126dbc…`), apk sha256 `166c203a…` | OBSERVED |
| Kernel build really contains patch 0006 | SMB5 float/FCC/ICL logic | unpatched kernel image (from the built apk): 10/10 new markers present, 2/2 pre-patch markers absent (`tools/phase3/verify_install_images.py`) | OBSERVED |
| DTB `qcom,msm-id` | `<339 0x20000>` | `<0x153 0x20000>` = `<339 0x20000>` in the appended DTB of the new `boot.img` | OBSERVED |
| DTB `qcom,board-id` | `<0 0>` | `<0x0 0x0>` | OBSERVED |
| DTB model/compatible | OnePlus 7 / `oneplus,guacamoleb` | `"OnePlus 7"`, `["oneplus,guacamoleb","oneplus,oneplus7","qcom,sm8150"]` | OBSERVED |
| `deviceinfo_append_dtb="true"` | yes | kernel field is exactly `vmlinuz (16 998 183 B)` + `DTB (98 028 B)`; DTB region sha256 `8bcbe47d…` | OBSERVED |
| boot-image offsets/page size | base `0x0`, kernel `0x8000`, ramdisk `0x01000000`, second `0x00f00000`, tags `0x100`, page 4096 | boot header: page_size 4096, kernel_addr 0x8000, ramdisk_addr 0x01000000, tags 0x100, second_size 0, header v0 | OBSERVED |
| UFS rootfs sector size | `deviceinfo_rootfs_image_sector_size="4096"` | image GPT/logical sector size 4096; both filesystems block size 4096; initramfs deviceinfo carries the same value and `losetup --sector-size 4096` uses it | OBSERVED |
| fastboot settings | `deviceinfo_flash_method="fastboot"`, no partition overrides → `boot`/`userdata` | confirmed in rootfs `/usr/share/deviceinfo/deviceinfo`, byte-identical to upstream | OBSERVED |
| Charger/battery limits | 4.10 V float, 1 A charge, AICL rerun | kernel markers above **and** DTB `battery` node: `constant-charge-voltage-max-microvolt = 4100000`, `constant-charge-current-max-microamp = 1000000`; `pm8150b_charger`/`pm8150b_fg` bound to it in the pinned DTS | OBSERVED |
| No experimental Variant B / synthetic DTB / stock-DTB carrier | must not appear | install images contain only the pinned `sm8150-oneplus-guacamoleb.dtb` (`8bcbe47d…`); the Phase 2 experiment files live under `artifacts/pmos/2026-11-20-diag/` and are **not** referenced by this plan | OBSERVED |

Conclusion: **upstream parity PASS**. The kernel, both patches, the device
package, the deviceinfo and all image packaging parameters match the pinned
upstream revision.

---

## 2. Installation payload (Phase 2 of the task)

Built 2026-11-20 14:42 UTC in the existing `pmos-build:2026-11-20` Docker
environment with the existing pinned pmaports checkout and cached packages:

```
python3 pmbootstrap.py --as-root -y install --password pmos
```

(non-split, default sector size from deviceinfo = 4096; log:
`artifacts/pmos/2026-11-20-upstream/install-nosplit-20261120-run2.log`).

| File | Bytes | SHA-256 | Role | Target |
|---|---|---|---|---|
| `artifacts/pmos/2026-11-20-upstream/oneplus-guacamoleb.img` | 1 357 905 920 | `e15704ed482d63317d1093314a937eb2fbfe0d32ded053da26b3f971c8bea8b0` | combined GPT image: pmOS_boot + pmOS_root | **`userdata`** |
| `artifacts/pmos/2026-11-20-upstream/boot.img` | 27 566 080 | `220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9` | Android boot image: kernel + initramfs + appended DTB | **`boot_a`** |
| `…/vmlinuz` (inside boot.img) | 16 998 183 | `47ae11ef122b0da4c7dd7051ba30abac25460eea67fbbcab8744360cdec5311a` | kernel `Image.gz` | — |
| `…/initramfs` (inside boot.img) | 10 464 295 | `6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe` | standard pmOS boot initramfs (zstd cpio) | — |
| `…/sm8150-oneplus-guacamoleb.dtb` (appended) | 98 028 | `8bcbe47d60a2f07299cb891699c492d01a80c73bbe34acc0d342ffef85f55e6a` | device tree | — |

Machine-readable manifest: [`manifests/install-manifest-2026-11-20.json`](../manifests/install-manifest-2026-11-20.json).

### 2.1 Combined image internals — OBSERVED

* GPT, logical/physical sector size **4096 B**, exactly **2 partitions**
  (the initramfs `mount_subpartitions()` rule requires exactly two).
* Partition 1: start LBA 2048 (byte 8 388 608), 122 880 sectors =
  503 316 480 B, **ext2**, label `pmOS_boot`, UUID `2c7390a1-0a2c-45ac-a723-457f7fd3dd65`.
* Partition 2: start LBA 124 928, 206 336 sectors = 845 152 256 B, **ext4**,
  label `pmOS_root`, UUID `1068bfc7-40ba-43ec-89d3-d3be21571a70`, block size 4096.
* The image is 1 357 905 920 B = 1295 MiB; the target partition `userdata` is
  243 561 607 168 B, so the image uses < 1 % of it. Flashing writes only the
  image bytes; the filesystem stays 806 MiB until it is grown later.

### 2.2 Boot image internals — OBSERVED

* Android boot header **v0**, page size 4096, header_version 0,
  os_version field `0x00000000` (unsigned, no AVB footer — exactly the
  upstream shape; slot-A `vbmeta_a` has AVB flags 3 = verification disabled).
* cmdline:
  `quiet splash plymouth.ignore-serial-consoles plymouth.prefer-fbcon pmos_boot_uuid=2c7390a1-… pmos_root_uuid=1068bfc7-… pmos_rootfsopts=defaults`
* kernel field = `Image.gz` (16 998 183 B) + DTB (98 028 B) == 17 096 211 B ✓
* ramdisk = standard postmarketOS boot initramfs (no diagnostic init).

### 2.3 Root filesystem discovery — OBSERVED

`/etc/fstab` (inside the image) contains exactly:

```
UUID=1068bfc7-40ba-43ec-89d3-d3be21571a70 /      ext4 defaults 0 0
UUID=2c7390a1-0a2c-45ac-a723-457f7fd3dd65 /boot  ext2 nodev,nosuid,noexec 0 0
```

The initramfs carries `usr/share/deviceinfo/deviceinfo` with
`deviceinfo_rootfs_image_sector_size="4096"` and its `init_functions.sh`
implements `mount_subpartitions()` with
`losetup --show -Pf --direct-io=on --sector-size 4096`, then finds the root by
`pmos_root_uuid`. That is the mechanism by which the initramfs will mount the
rootfs out of the flashed `userdata` partition. The UUIDs in the cmdline, in
the image partitions and in `/etc/fstab` are the same three values above.

### 2.4 Other rootfs content — OBSERVED

* headless console image: `postmarketos-ui-console`, hostname `gm1901`;
* `sshd` enabled in the default runlevel; `/home/pmos/.ssh/authorized_keys`
  holds exactly the build key
  `ssh-ed25519 AAAA…B66S gm1901-build` (private key copy:
  `artifacts/pmos/2026-11-20/ssh/id_ed25519`, the same key as Phase 1);
* `unudhcpd.usb0` enabled (USB networking), 826 kernel modules for
  `7.0.0-sm8150` (`ath10k_snoc`, `qcom_q6v5_pas`, `qrtr*` present);
* generic `linux-firmware` ath10k files only (`board-2.bin.zst`,
  `firmware-5.bin.zst`, generic `wlanmdsp.mbn.zst`) — see §7.

### 2.5 Verification tool result

`python tools/phase3/verify_install_images.py` → **31/31 checks PASS**
(report: `artifacts/pmos/2026-11-20-upstream/reports/verify-install-images.json`).
It re-derives the boot header, the append_dtb layout, the DTB properties, the
SMB5 patch markers, the GPT, the ext superblocks and the UUID/label match
directly from the files on disk, with no root and no device access.

---

## 3. Target partitions, slot handling and device preflight (Phase 3)

### 3.1 Read-only fastboot preflight — OBSERVED (2026-11-20 19:48 local)

Evidence: `tools/phase3/out/preflight-20261120-194808/preflight.txt`
(`getvar` only; no `flash`, `erase`, `set_active`, `oem` was issued — the script
asserts this on its own command log).

| Query | Answer |
|---|---|
| `current-slot` | **b** |
| `slot-count` | 2 |
| `product` / `variant` | `msmnile` / `SDM UFS` |
| `serialno` | `37d5a1f7` (same as ADB) |
| `unlocked` / `secure` | **yes** / yes |
| `battery-voltage` / `battery-soc-ok` | 4326 mV / yes (Android: 100 %, 4382 mV, 34.2 °C) |
| `max-download-size` | **805 306 368 B (768 MiB)** |
| `partition-type:boot_a` / `partition-size:boot_a` | `raw` / **0x6000000 = 100 663 296** |
| `partition-type:dtbo_a` / `partition-size:dtbo_a` | `raw` / **0x1800000 = 25 165 824** |
| `partition-type:vbmeta_a` / `partition-size:vbmeta_a` | `raw` / 0x10000 = 65 536 |
| `partition-type:boot_b` / `partition-size:boot_b` | `raw` / 0x6000000 |
| `partition-type:dtbo_b` / `partition-size:dtbo_b` | `raw` / 0x1800000 |
| `partition-type:userdata` / `partition-size:userdata` | `f2fs` / **0x38B5673000 = 243 561 607 168** |
| `partition-size:system` / `partition-size:metadata` | 0xD9000000 / 0x1000000 |
| `has-slot:dtbo`, `has-slot:vbmeta`, `is-userspace` | **FAILED (GetVar Variable Not found)** — ABL limitation, see below |

Interpretation:

* **The explicit names this plan writes are understood by the ABL.**
  `partition-type/size:dtbo_a` and `partition-size:boot_a` answered with the
  correct sizes, so `erase dtbo_a` / `flash boot_a` target slot A explicitly and
  cannot fall back to the active slot B. `partition-size:boot_b`/`dtbo_b` are
  identical to A, which is expected for the pair.
* `has-slot:dtbo` is simply not implemented by this ABL (it also failed in the
  Phase 0 rehearsal). This does **not** affect explicit `_a`/`_b` names; it
  only means an *unqualified* `dtbo` cannot be probed. The plan therefore never
  uses an unqualified name.
* The image is larger than `max-download-size` (1.36 GB vs 768 MiB); the
  fastboot client splits `flash` into sparse chunks automatically (two
  downloads). This is normal for large rootfs images and is the reason for the
  transport-stability rules in §4.4.
* `fastboot` client: version `37.0.0-14910828`, which supports
  `set_active SLOT`, `--slot` and `--set-active=`.

### 3.2 Slot activation (the one step upstream does not need to name)

The upstream device is documented to boot from `boot_a`; this unit's ABL
currently reports `current-slot: b`. Writing `boot_a` alone does **not** make
the ABL boot slot A. The standard A/B operation is `fastboot set_active a`
(writes the bootloader control block in `misc`, not a boot partition).
**UNVERIFIED** on this ABL until executed; the plan verifies it immediately with
`getvar current-slot` and stops if it does not read back `a`.

### 3.3 Size safety

| Target | Partition | Payload | Fits |
|---|---|---|---|
| `userdata` | 243 561 607 168 B | 1 357 905 920 B | yes (< 1 %) |
| `boot_a` | 100 663 296 B | 27 566 080 B | yes (27 %) |
| `dtbo_a` | 25 165 824 B | erase only | n/a |

---

## 4. Installation command plan (Phase 4 of the task)

Windows host, verified fastboot client, direct USB cable, owner present.
Set once per shell:

```powershell
$fb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\fastboot.exe"
$id = '37d5a1f7'
$img = 'C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-upstream\oneplus-guacamoleb.img'
$boot = 'C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-upstream\boot.img'
```

### 4.0 Preconditions (read-only, must all pass)

1. Re-hash both images on disk and compare to
   `e15704ed…` (combined) and `220cb07f…` (boot):
   `Get-FileHash -Algorithm SHA256 $img,$boot`.
2. `& $fb -s $id getvar current-slot` = `b`, `getvar unlocked` = `yes`,
   `getvar secure` = `yes`, `getvar battery-voltage` ≥ 4200,
   `getvar partition-size:userdata` = 0x38B5673000.
3. Battery ≥ 95 % (currently 100 %), direct cable, no hub/dock, PC not
   sleeping, USB power saving disabled for that port.
4. Backups present and hash-verified (§6).

### 4.1 Step A1 — erase `dtbo_a` (slot A overlay)

```powershell
& $fb -s $id erase dtbo_a
```

Expected: `Erasing 'dtbo_a'  OKAY` / `Finished. Total time: …`.
Effect: slot A loses its vendor overlay; slot B is untouched. This is the
upstream `fastboot erase dtbo_a` step. Verification available from fastboot is
limited to the command result and an unchanged
`partition-size:dtbo_a`; there is no read-back command on this ABL.
Abort if `FAILED` — do not substitute another target.

### 4.2 Step A2 — flash the pmOS boot image to `boot_a`

```powershell
& $fb -s $id flash boot_a $boot
```

Expected: `Sending 'boot_a' (26920 KB)  OKAY` / `Writing 'boot_a'  OKAY`.
Verification: `getvar partition-size:boot_a` still 0x6000000; the write is
idempotent and can be repeated if the transfer fails.
Effect: only `boot_a`. Android on slot B is unchanged and (optionally) can be
booted once here to prove slot B is healthy **before** the irreversible step:
`& $fb -s $id reboot`, then after Android is up,
`& $adb -s $id reboot bootloader`, re-verify identity and continue. This
one-cycle check is recommended; it is the only read-back of "slot B untouched"
that the environment allows.

### 4.3 Step B — flash the combined image to `userdata` (destructive)

**MANDATORY after the first run (2026-11-20 22:02): `-S 128M`.**

```powershell
& $fb -S 128M -s $id flash userdata $img
```

Why: without `-S`, the client resparses the 1 357 905 920 B raw image into a
**single ~619 MB sparse chunk** and this ABL rejects the corresponding
`download` command immediately (`FAILED (remote: 'unknown command')`), even
though `max-download-size` is 805 306 368 B. With `-S 128M` the same image was
written successfully as **5 chunks** (`Sending sparse 'userdata' 1/5 … 5/5
OKAY`, `Writing 'userdata' OKAY`, total 54.3 s). The line
`Invalid sparse file format at header magic` printed by the client while
importing the raw image is a **benign warning** of its sparse importer.
Chunk count `N` is computed at run time; require every `i = 1…N` to be `OKAY`.

Expected output shape:

```
Invalid sparse file format at header magic      <- benign client warning
Sending sparse 'userdata' 1/N (… KB)            OKAY
Writing 'userdata'                              OKAY
...
Finished. Total time: …
```

The image is larger than `max-download-size`, so **at least two** transfers
occur; N is not fixed in advance — read it from the output.
Effect: **Android user data is destroyed** (both slots share `userdata`).
Verification: every reported chunk `OKAY`, no `FAILED`, `getvar
partition-size:userdata` unchanged.
If any chunk or the write fails: **STOP. Do not retry automatically.** Leave the
device in fastboot, record the exact output and the last reported chunk,
reassess the device state (`getvar current-slot`, `getvar
partition-size:userdata`, is the fastboot interface still present?) and report
to the owner. A partially written `userdata` cannot boot either OS; a further
write attempt is a new decision, not an automatic continuation.

### 4.4 Transport- and ABL-state rules (observed 2026-11-20)

Phase 2 observed one spontaneous USB transport failure (`Too many links`) during
a plain `fastboot boot` transfer; the 2026-11-20 installation run observed a
different failure mode (see [phase3-install-run-1.md](phase3-install-run-1.md)):
**after a large multi-chunk sparse write, the ABL fastboot command state can
degrade** — `getvar` answers become inconsistent (`GetVar Variable Not found`,
`unknown command`) and `set_active` then fails client-side with
`Device does not support slots`. Treat the ABL session as disposable after the
big write.

Rules:

* direct rear USB port, preferably USB 2.0; no hub, no dock, no extension;
* close Android Studio/other fastboot users; only one fastboot process;
* before each write, `fastboot devices` must list `37d5a1f7`;
* a transport error is **not** a transfer success: never continue to
  `set_active` on a failed write, and never boot a partially written target;
* on any transport failure: **STOP.** Do not automatically retry an incomplete
  write. Keep the device in fastboot (if the interface is gone, re-enter with
  **Vol Up + Vol Down + Power**), read `getvar current-slot` and
  `getvar partition-size:userdata`, save the transcript, and report to the
  owner. Any further write requires a fresh explicit authorization;
* the same STOP rule applies to the small writes (`erase dtbo_a`,
  `flash boot_a`);
* **after the `userdata` write, force a fresh ABL session before `set_active`**:
  `fastboot reboot-bootloader`, wait for `fastboot devices`, then re-read
  `current-slot`/`slot-count`. Only issue `set_active` on a session where those
  `getvar`s answer normally. (In the 2026-11-20 run this step was missing and
  `set_active` was lost to the degraded session.)

### 4.5 Step C — activate slot A and verify

Prerequisite: a **fresh, healthy** fastboot session (see §4.4): after the
`userdata` write run `fastboot reboot-bootloader`, wait for `fastboot devices`,
and require `getvar current-slot` and `getvar slot-count` to answer normally.
Only then:

```powershell
& $fb -s $id set_active a
& $fb -s $id getvar current-slot        # MUST answer "a"
& $fb -s $id reboot
```

Observed failure mode (2026-11-20 run): on a degraded session `set_active`
fails client-side with `fastboot: error: Device does not support slots`
(its `getvar` pre-check cannot read the slot variables). This is **not** proof
that the bootloader lacks slot support — it is the ABL session state. Recovery:
force a clean fastboot session, re-read the slot getvars, retry `set_active a`.

If `set_active` still reports `FAILED`/unknown command on a clean session:
**stop**; do not improvise with `oem` commands; report with the exact output.
The slot can be restored to `b` with `set_active b` at any time (that is also
the Android-recovery path).

### 4.6 Exact translation of the upstream commands

| Upstream step | What pmbootstrap runs | Exact command here |
|---|---|---|
| `fastboot erase dtbo_a` (README) | — (manual) | `fastboot -s 37d5a1f7 erase dtbo_a` |
| `pmbootstrap flasher flash_rootfs --partition userdata` | `fastboot flash userdata /home/pmos/rootfs/oneplus-guacamoleb.img` | `fastboot -s 37d5a1f7 flash userdata C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-upstream\oneplus-guacamoleb.img` |
| `pmbootstrap flasher flash_kernel --partition boot_a` | `fastboot flash boot_a <rootfs-chroot>/boot/boot.img` | `fastboot -s 37d5a1f7 flash boot_a C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-upstream\boot.img` |
| (implicit on the author's slot-A device) | — | `fastboot -s 37d5a1f7 set_active a` |

The container cannot reach the USB fastboot device, so the pmbootstrap flasher
commands are executed by exporting the exact files they would use (hashes
above) and issuing the equivalent Windows fastboot commands. No image content
differs from what `pmbootstrap flasher` would have written.

### 4.7 What is deliberately NOT in the plan

* no `--slot`/`--set-active` combined with a flash (only the explicit
  `set_active a` after all writes);
* no unqualified `boot`/`dtbo`/`userdata` name and no `--slot all`;
* no `vbmeta` write, no `format`, no `-w`, no `oem` command, no unlock/relock;
* no write to `modemst1/2`, `persist`, `fsg`, `modem*`, `dsp*`, `bluetooth*`,
  `system*`, `vendor*`, `metadata` or `misc` (except the bootloader's own
  `misc` update performed by `set_active`).

---

## 5. Data loss and Android recovery

* `userdata` is shared by both slots. Flashing the pmOS image into it destroys
  **all Android user data and the file-based-encryption state**. The owner has
  already waived the personal-data backup for this phone.
* Preserving slot B does **not** keep Android bootable: with `userdata` replaced
  by the pmOS image, Android cannot mount `/data`. After installation the phone
  boots Linux only while slot A is active.
* `dtbo_a` erase makes the *old* slot-A Android build unbootable; slot B's
  `boot_b`/`dtbo_b`/`vbmeta_b` are untouched.
* Full restore plan (two routes, exact commands, what is verified vs untested):
  [phase3-android-restore-plan.md](phase3-android-restore-plan.md).
* EDL/QDL: **not** used and not assumed to exist. The only verified recovery
  interface is fastboot (OBSERVED today) plus the published LineageOS 24.0 kit.
* Never relock the bootloader; never touch the modem/persist partitions.

---

## 6. Backup and recovery readiness (Phase 3 of the task)

All six partitions were captured read-only on 2026-11-20 and were re-hashed
today; they match the recorded values:

| Partition | File | Bytes | SHA-256 | Restore command (write — only under a recovery authorization) |
|---|---|---|---|---|
| `boot_a` | `artifacts/device/2026-11-20-slot-b/boot_a.img` | 100 663 296 | `d90e1de4…5b70` | `fastboot flash boot_a boot_a.img` |
| `dtbo_a` | `…/dtbo_a.img` | 25 165 824 | `4e03b331…8d43` | `fastboot flash dtbo_a dtbo_a.img` |
| `vbmeta_a` | `…/vbmeta_a.img` | 65 536 | `90973d2b…135e` | `fastboot flash vbmeta_a vbmeta_a.img` |
| `boot_b` | `…/boot_b.img` | 100 663 296 | `09f1d4fe…612d` | `fastboot flash boot_b boot_b.img` |
| `dtbo_b` | `…/dtbo_b.img` | 25 165 824 | `9ddc90cf…8e75` | `fastboot flash dtbo_b dtbo_b.img` |
| `vbmeta_b` | `…/vbmeta_b.img` | 65 536 | `b2b06153…8bbe` | `fastboot flash vbmeta_b vbmeta_b.img` |

Restoring `boot`/`dtbo`/`vbmeta` does **not** restore Android by itself: the
`userdata` partition must be reformatted (Android FBE state) before Android can
boot again — see the restore plan.

LineageOS 24.0 kit (documented compatible replacement, hash-verified on disk):
`boot.img 4e4bfc61…` (100 663 296 B), `dtbo.img 22d4c42a…` (25 165 824 B),
`vbmeta.img 0f814b61…` (4096 B), ROM zip `f746438e…` (1 206 107 809 B).

---

## 7. Charging and firmware safety (before the first boot)

* **Charging.** The installed kernel is proven to contain patch 0006 (SMB5
  limits) and the DTB caps the pack at **4.10 V float / 1.0 A** charge with AICL
  rerun; without the patch the driver would program ~4.85 V / 3.9 A on PM8150B
  (upstream analysis). First boot must confirm this from userspace
  (`/sys/class/power_supply/*/` voltage/current limits) before the phone is left
  charging unattended; until then treat long unattended charging as UNVERIFIED.
* **Wi-Fi firmware.** The image ships the **generic** `linux-firmware` ath10k
  files (`board-2.bin.zst`, generic `wlanmdsp.mbn.zst`). UPSTREAM warns that a
  mismatched combination (OxygenOS 11 `WLAN.HL.3.2.0` + generic `board-2.bin`)
  crashes the WLAN PD and takes the modem down. In this first-boot image the
  Wi-Fi userspace PD stack is **not installed/started**, so the WLAN PD cannot
  be brought up and no Wi-Fi link is expected; Wi-Fi is deliberately **not**
  configured. The verified firmware bundle + APK
  (`firmware-oneplus-guacamoleb-20261120-r0.apk`, sha256 `90945de9…`, OOS 11
  modem + OOS 12 `wlanmdsp.mbn` + OnePlus `bdwlan.bin` → `board-2.bin`) is
  reserved for Phase 6 and must be installed **before** Wi-Fi is enabled.
  No modem/NV partition is written at any point.
* **Do not write** `modemst1/2`, `persist`, `fsg` or any modem firmware
  partition; `rmtfs` (which could touch NV storage) stays unconfigured.

---

## 8. Expected first-boot observations (Phase 5, after authorization only)

Boot with the direct USB cable. Success is **not** "`Booting OKAY`" and **not**
USB disappearing. Expected sequence:

1. ABL boots slot A (`ro.boot.slot_suffix` equivalent is not available in
   Linux; use `/proc/cmdline`/dmesg and the bootloader's earlier
   `getvar current-slot` = a).
2. Kernel starts; the simple-framebuffer console may show text on the internal
   panel (`stdout-path = "display0"`); a blank screen is not failure.
3. USB gadget enumerates on the PC (initramfs `setup_usb_network`: NCM
   `ncm.usb0`, fallback `rndis.usb0`, VID/PID defaults `18d1:d001`); Windows 11
   has the inbox CDC-NCM driver (`usbncm.inf`, match
   `USB\Class_02&SubClass_0d&Prot_00`, description **"UsbNcm Host Device"**) and
   the RNDIS driver as fallback (OBSERVED). Find the adapter with
   `Get-NetAdapter` (InterfaceDescription = `UsbNcm Host Device`) or
   `ipconfig /all`; the host expects **172.16.42.2** by DHCP. Actual
   enumeration on this unit is UNTESTED; the Linux-host alternative is in the
   verification document §3.2.
4. Host side: `ping 172.16.42.1`, then `ssh -i artifacts/pmos/2026-11-20/ssh/id_ed25519 pmos@172.16.42.1`.
5. **First boot performs the automatic rootfs grow**: the initramfs runs
   `resize_root_partition` + `resize_root_filesystem`, expanding the 806 MiB
   root filesystem to fill `userdata` (~226 GiB). This can take noticeably
   longer than later boots — do not power off. Verify with `df -h /`,
   `cat /proc/partitions` and `dmesg | grep -iE "subpartition|Resize root"`.
6. On the phone: `dmesg` shows UFS discovery, the `userdata` partition,
   `loop` + `pmOS_root` mount, and the SMB5 charger probe
   (`charge limits: float=4100000 uV fast=1000000 uA input=…`); then
   `/sys/class/power_supply`, CPU/memory, thermal and battery telemetry.
7. Only after SSH and storage are stable: Phase 6 firmware, then Phase 7
   display/desktop as a separate milestone (the upstream port is documented
   **headless**; do not claim DP/HDMI/touch/desktop support).

If the expected boot does not happen: stop, collect the fastboot transcript,
screen photos and host USB state, and diagnose. No automatic re-flash, no
repartitioning, no new variant.

---

## 9. Open items / risks (nothing blocks the gate technically)

| Item | Status | Impact / handling |
|---|---|---|
| ABL write-acceptance of explicit `dtbo_a`/`boot_a` | **UNVERIFIED** (names resolve for `getvar`) | measured in step A1/A2; stop on `FAILED` |
| `set_active a` support | **UNVERIFIED** | verified immediately by `getvar current-slot`; stop if not `a` |
| 1.36 GB chunked transfer over the previously flaky link | risk | client-side sparse split confirmed (fastboot 37.0.0, dynamic `i/N`); on any failure **STOP** per §4.4 — no automatic retry of an incomplete write |
| Windows USB-NCM driver for the phone gadget | driver **OBSERVED** present (Win11 inbox `usbncm.inf`, class 02/0d/00) | adapter expected as "UsbNcm Host Device", host 172.16.42.2; actual enumeration UNTESTED; Linux-host alternative prepared in the verification document |
| Automatic rootfs expansion (806 MiB → ~226 GiB) | **OBSERVED** mechanism + offline simulation PASS | first boot takes longer; do not interrupt; verify with `df -h /` and `dmesg` |
| Runtime UFS 4K logical sector size on this unit | **UPSTREAM** only (SELinux blocks the Android read) | consistent with all artifacts; confirmed by first-boot `dmesg`; failure signature is a visible initramfs error, not silent |
| Android restore not yet exercised | **UNTESTED** | documented in the restore plan; EDL is not relied upon |
| `pmbootstrap flasher` cannot reach USB from Docker | OBSERVED limitation | replaced by equivalent Windows fastboot commands on the exported, hash-verified files |

---

## 10. Authorization requested (gate)

The following three writes plus one slot change are the complete destructive
stage. Each line is the exact command; approval must name these commands and the
two SHA-256 values.

```
fastboot -s 37d5a1f7 erase  dtbo_a
fastboot -s 37d5a1f7 flash  boot_a  boot.img              # sha256 220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9
fastboot -s 37d5a1f7 flash  userdata oneplus-guacamoleb.img  # sha256 e15704ed482d63317d1093314a937eb2fbfe0d32ded053da26b3f971c8bea8b0
fastboot -s 37d5a1f7 set_active a
fastboot -s 37d5a1f7 reboot
```

Accepted consequences: Android user data is destroyed; Android does not boot
normally afterwards; slot B partitions are preserved but that alone does not
restore Android; `dtbo_a` is erased; recovery is the multi-step procedure in
[phase3-android-restore-plan.md](phase3-android-restore-plan.md).

**No command above has been executed. The installation stage remains
unauthorized until the owner approves it explicitly.**
