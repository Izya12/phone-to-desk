# USB-only RAM boot — attempt 1 (FAILED) and corrected image

> **RETRACTION NOTICE (added 2026-11-20 after the evidence review).**
> This file was written during the hardware loop and contains two claims that
> have since been **withdrawn**: the "ABL HANDOFF ACHIEVED" section for v5 and the
> "ABL does not require AVB" conclusion. Neither is supported by the recorded
> evidence. See [phase2-experiment-matrix.md](phase2-experiment-matrix.md) and
> [phase2-root-cause-analysis.md](phase2-root-cause-analysis.md); the current
> decision is in [phase2-next-decision.md](phase2-next-decision.md).
> No mainline kernel execution is demonstrated by any attempt in this file.

Date: 2026-11-20, run `usbone-run-1`. Owner authorized the boot; this file
records the actual attempt, its evidence and the corrected image prepared for a
retry (retry needs a new approval because the image hash changes).

## What was executed

1. Pre-boot checks (fresh): ADB `37d5a1f7` authorized, `GM1901`, slot `_b`,
   build `6837089661`, vendor fingerprint `P.202303230244`, battery 100 % +
   USB powered; image sha256 `6e242a24…` MATCH.
2. `adb reboot bootloader` → fastboot device present after ~6 s.
   `getvar current-slot: b`, `battery-voltage: 4320`, `unlocked: yes`,
   `secure: yes`.
3. `fastboot boot oneplus7-gm1901-test-ram.img`:
   ```
   Sending 'boot.img' (18200 KB)      OKAY [  0.459s]
   Booting                            OKAY [  0.081s]
   Finished. Total time: 0.546s
   ```
4. Polled USB/fastboot/ADB for 60 s: device remained in **Fastboot Mode**
   (Windows PnP still `Android Bootloader Interface USB\VID_18D1&PID_D00D`,
   `fastboot devices` still lists `37d5a1f7`; owner photo of the phone shows the
   OnePlus "Fastboot Mode" screen). No kernel boot, no USB gadget, no ADB.
5. Recovery: `fastboot reboot` (also owner manually rebooted) → Android came
   back: `build=6837089661`, `slot=_b`, `boot=1`, fingerprint unchanged,
   battery 100 %, fresh uptime. No partition writes occurred at any point.

Raw evidence: `artifacts/pmos/2026-11-20-diag/usbone-run-1/`
(`preboot.txt`, `boot.txt`, `wait-1.txt`, `restore2.txt`, `postboot.txt`,
`fail-fastboot-mode.png`).

## Result: FAILED (hardware gate not passed)

The bootloader accepted and "started" the image but the device ended up back in
Fastboot Mode; the kernel never produced a USB gadget and no diagnostics could
be collected. Per project rules, a failed hardware attempt is reported as
FAILED and is not followed by Wi-Fi tests.

## Root-cause analysis (INFERRED, supported by header comparison)

The stock `boot` images use **Android boot header v2 with a separate `dtb`
section**, while the diagnostic image was built with **header v0 and the DTB
appended to the kernel blob**:

| Field | stock `boot_b` (dump) | diag image (v0) | corrected image (v2hdr) |
|---|---|---|---|
| header version | 2 | 0 | **2** |
| kernel_size | 50 057 924 | 17 096 278 (kernel+dtb) | 16 998 250 |
| ramdisk_size | 18 688 215 | 1 533 219 | 1 533 219 |
| second_addr | 0x0 | 0xf00000 | 0x0 |
| tags_addr | 0x100 | 0x100 | 0x100 |
| kernel_addr | 0x8000 | 0x8000 | 0x8000 |
| ramdisk_addr | 0x1000000 | 0x1000000 | 0x1000000 |
| dtb_size / dtb_addr | 10 134 168 / 0x1f00000 | absent | **98 028 / 0x1f00000** |

`mkbootimg` (v2) now produces a header whose addresses and `dtb` placement match
the stock layout (`base 0`, kernel `0x8000`, ramdisk `0x1000000`, tags `0x100`,
dtb `0x1f00000`, second `0x0`), so the ABL can hand the mainline DTB to the
kernel. This is the most plausible reason for the fallback to Fastboot Mode.

Alternative possibility (not yet excluded): OnePlus ABL may not support the
`fastboot boot` command for this device at all. A one-command sanity check
(`fastboot boot` the already-dumped stock `boot_b.img`, which only boots the
normal Android system and writes nothing) would separate the two causes.

## Attempt 5 (v5, `compatible` reordered): INCONCLUSIVE → FAILED (claim withdrawn)

> **WITHDRAWN.** The original text below claimed "ABL HANDOFF ACHIEVED" and
> "the ABL gate is solved ... `compatible` ordering was the discriminating
> change". The evidence does not support this:
> (1) no USB gadget, ADB, screen observation or kernel log was ever captured;
> (2) the only changed variable (47 bytes of `compatible` ordering) has no known
> ABL code path — selection uses `qcom,msm-id`, `qcom,board-id` and the OnePlus
> project keys, and the upstream port's DTB has the same oneplus-first order and
> boots (with `dtbo` erased);
> (3) the repeat lost USB at t≈48 s vs t≈70 s, which a deterministic change
> cannot explain;
> (4) the file `usbone-run-6/screen-photo-resent.png` is byte-identical
> (`be38dacf…`, mtime 16:08:51) to the run-1 "Fastboot Mode" photo, so it is not
> evidence for this run;
> (5) no recovery command was recorded, while Android's boot history shows
> sessions starting 16:43:22 and 16:47:46.
> The text below is retained only as a historical record.

`fastboot boot oneplus7-gm1901-test-ram-v5hdr-compat.img` (sha256 `c6095bd1…`):
`Sending OKAY / Booting OKAY`. Polling showed the fastboot device still present
through t+65 s, then a transient garbled serial at t+70 s and **fastboot
disappeared from t+75 s onward** — for the first time our image passed the ABL
(the `qcom,sm8150`-first `compatible` ordering was the discriminating change).
However, no replacement USB device appeared (no RNDIS gadget, no ADB, no PnP
`VID_18D1/05C6/22D9` entry) through t+130 s: the kernel either crashed/rebooted
or hung before USB initialisation, so no diagnostics could be collected.

Device state at that point: nothing enumerates on USB (the phone is not visible
to the host at all). Recovery requires a physical action (Power long-press) —
the owner was asked to check the screen and reboot to Android.

Interpretation (INFERRED): the ABL gate is solved (DTB `compatible` must start
with `qcom,sm8150`); the remaining failure is inside the kernel/initramfs
handoff on real hardware — visibility is the next requirement (screen console
or an earlier USB gadget), because a hung early boot without USB leaves no
remote evidence.

## Attempt 4 (v4, board-id patch): FAILED — next candidates prepared

`fastboot boot oneplus7-gm1901-test-ram-v4hdr-board8.img` (sha256 `226bcf11…`,
mainline DTB with `qcom,board-id = <0x8 0x0>`) → `Sending OKAY / Booting OKAY`,
but the device stayed in **Fastboot Mode** for 120 s (no USB gadget, no ADB).
Android restored cleanly (`build=6837089661`, slot `_b`). No writes.

So matching `qcom,board-id` alone is not sufficient. Remaining candidate
differences vs the booting discriminator (stock content, unsigned, booted):
kernel/ramdisk content and size, and the DTB section layout. Two next
candidates were prepared (offline only, not booted):

| Candidate | Change (single variable) | Size | SHA-256 |
|---|---|---|---|
| `oneplus7-gm1901-test-ram-v5hdr-compat.img` | v4 + root `compatible` reordered to start with `qcom,sm8150` (as in the stock FDT; same 48-byte value, order only) | 18 636 800 | `c6095bd19643ad4b0ad938bdc3de66207b889afb35c82bd97cd159cf8265010b` |
| `oneplus7-gm1901-test-ram-v6hdr-stockdtb.img` | mainline kernel/ramdisk with the **stock 10 134 168-byte DTB container** (20 FDT variants) as the header-v2 `dtb` section — diagnostic for "does ABL accept a mainline kernel if the DTB section is stock-shaped" | 28 676 096 | `556b3dd78e087eed0f5b20572c8b9b83ecbcde897e7008e8366cc94d59fec44b` |

`v6` is diagnostic: if the ABL hands off (fastboot disappears) with a stock DTB
container, the ABL is selecting/validating the DTB section shape, and the fix
is to wrap the mainline DTB in the same container convention; if it also stays
in fastboot, the blocker is the kernel/ramdisk content itself.

## Discriminator result: UNVERIFIED — the image may or may not have executed

> **CORRECTION.** The heading below originally read "ABL does NOT enforce AVB" and
> the conclusion was stated as OBSERVED. It is **UNVERIFIED**: the added token was
> a bare `diagtest=1` (Android imports only `androidboot.*` into `ro.boot.*`), so
> no property could ever confirm execution; `/proc/cmdline` is SELinux-denied to
> `shell`; the later check ran on a different Android session; and — importantly —
> a fastboot interface disappearing followed by Android booting is equally
> consistent with a reset/fallback boot of the flashed slot `_b`, whose content is
> identical to this repack's kernel/ramdisk/DTB. The channel that would have
> proven execution is `androidboot.diagtest=1` (property `ro.boot.diagtest`); it
> was never used. See [phase2-next-decision.md](phase2-next-decision.md) §1.

Owner approved the discriminator boot (`disc-stock-repack-modcmdline.img`,
sha256 `57220555…`, stock boot content with one cmdline token added, AVB
signature destroyed):

- `fastboot boot` → `Sending OKAY / Booting OKAY`; at t+5 s fastboot reported a
  transient garbled serial, at t+10 s fastboot was gone, at t+20 s **Android
  was back over ADB** (`37d5a1f7 device`). The repacked unsigned stock image
  boots.
- **Conclusion (OBSERVED):** the ABL does not require a valid AVB signature for
  `fastboot boot` on this device; the failure of our images is caused by their
  content, not by the missing signature.
- Offline DTB analysis (OBSERVED): the stock boot image's header-v2 `dtb`
  section is a **10 134 168-byte container with 20 concatenated FDT variants**,
  each with `qcom,board-id = <0x8 0x0>`; `qcom,msm-id` is either
  `<0x153 0x20000>` (SM8150 v2.0, our SoC) or `<0x169 0x20000>`. Our mainline
  DTB has the matching `qcom,msm-id = <0x153 0x20000>` but
  `qcom,board-id = <0x0 0x0>`. The most plausible content-level rejection is
  ABL matching the DTB's board id (or the container layout) before handing the
  image to the kernel.

## Attempt 4 prepared (not booted): mainline DTB patched to board-id 0x8

One-variable change: same mainline kernel/ramdisk, same header v2 and
`os_version`, DTB is the Phase 1 `sm8150-oneplus-guacamoleb.dtb` with only the
root `qcom,board-id` cells patched `<0x0 0x0>` → `<0x8 0x0>` (98 028 B,
structure and totalsize unchanged; patch verified by re-parsing):

| Item | Value |
|---|---|
| Image | `artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-v4hdr-board8.img` |
| Size | 18 636 800 B |
| SHA-256 | `226bcf11bf4ee3c9523f5ddd56103a8dc1e963a805835d482de61ae39c21ce29` |
| DTB | `artifacts/pmos/2026-11-20-diag/sm8150-oneplus-guacamoleb-board8.dtb`, 98 028 B |
| Header | v2, os_version 15.0.0 (2025-04), dtb 98 028 B @ `0x1f00000` |

If v4 boots, the ABL was selecting/validating the DTB by board id and the
mainline DT now matches the platform; if it still fails, the next variable is
the DTB container layout (single FDT vs the 20-variant container the stock
image ships) — a padded/wrapped DTB can be tested next.

## Attempt 3 (after owner approval): v3hdr FAILED, ABL/A-VB discriminator prepared

Run `usbone-run-3` (image `oneplus7-gm1901-test-ram-v3hdr-osver.img`, sha256
`684ffdeb…`, header v2 + stock `os_version 15.0.0/2025-04`):

- fastboot vars re-read: `current-slot: b`, `secure: yes`, `unlocked: yes`,
  `product: msmnile`, `max-download-size: 805306368`, `battery-voltage: 4306`.
- `fastboot boot` → `Sending OKAY / Booting OKAY`, but the device again stayed
  in **Fastboot Mode** for 100 s (no USB gadget, no ADB). `fastboot reboot`
  restored Android (`build=6837089661`, slot `_b`). No writes.
- Read-only Android checks (OBSERVED): `ro.boot.verifiedbootstate=orange`,
  `ro.build.type=userdebug`, `ro.debuggable=1`; the Android kernel is
  `4.14.356-openela` with `CONFIG_IKCONFIG=y` but **`CONFIG_KEXEC` not set**, so
  a no-write kexec path from the running Android system is impossible.
- Conclusion at this point: the stock AVB-signed boot image boots via
  `fastboot boot`, every unsigned mainline variant does not, while the
  bootloader reports orange/unlocked state. The remaining candidate causes are
  (a) AVB signature verification specifically in the `fastboot boot` path, or
  (b) content constraints (DTB the ABL accepts, image padding).

### Discriminator prepared (not booted): stock image with modified cmdline

To separate (a) from (b): the stock `boot_b` image was unpacked (v2 header,
kernel 50 057 924 B, ramdisk 18 688 215 B, dtb 10 134 168 B) and rebuilt with
`mkbootimg` with identical sections and header fields, **only the cmdline
changed** (one added token `diagtest=1`), producing an image that is
byte-identical in kernel/ramdisk/dtb/padding to a known-booting image but whose
AVB signature is destroyed:

| Item | Value |
|---|---|
| File | `artifacts/pmos/2026-11-20-diag/disc-stock-repack-modcmdline.img` |
| Size | 78 893 056 B (exactly stock `original_image_size`) |
| SHA-256 | `57220555e8532fe7be8c559706e4c415e840975df50ad8e57211cbbc25869159` |
| AVB footer | none (signature intentionally broken) |
| Difference from stock | cmdline `…androidboot.boot_devices=soc/1d84000.ufshc diagtest=1` only |

Interpretation of the next (single) hardware operation:
- **boots** → ABL does not require AVB for `fastboot boot`; our mainline image
  fails for content reasons (DTB/kernel/format) and the next variable to change
  is the DTB/kernel payload, not the container.
- **fails** → ABL enforces AVB signature on `fastboot boot`; unsigned mainline
  images cannot boot without a partition write, and the no-write constraint
  makes Phase 2 RAM-boot hardware gate unachievable without a new owner decision.

## Attempt 2 (after owner approval): stock sanity PASS, v2hdr FAILED

Run `usbone-run-2`:

1. **Stock `boot_b.img` sanity boot PASSED**: `fastboot boot
   artifacts/device/2026-11-20-slot-b/boot_b.img` (sha256 `09f1d4fe…`) →
   Android came back as a normal system within ~12 s (`build=6837089661`,
   slot `_b`). This proves the `fastboot boot` command works on this ABL and
   that the failure is specific to our image, not the command.
2. **v2hdr diagnostic image FAILED**: `fastboot boot
   oneplus7-gm1901-test-ram-v2hdr.img` (sha256 `04a8d420…`) returned
   `Sending 'boot.img' (18200 KB) OKAY / Booting OKAY`, but the device stayed in
   **Fastboot Mode** for 75 s (PnP kept `Android Bootloader Interface`, no USB
   gadget, no ADB). Recovered with `fastboot reboot` → Android healthy again.
   No writes were performed.

### New evidence from the stock images (offline parse)

All stock/Lineage boot images are **AVB-signed with an embedded footer**; our
image is not:

| Image | AVB footer | os_version | dtb_size |
|---|---|---|---|
| stock `boot_b` | `AVBf` @100 663 232, v1.0, vbmeta 704 B, original_image_size 78 893 056 | **15.0.0 (2025-04)** | 10 134 168 |
| stock `boot_a` | `AVBf` @100 663 232, v1.0, vbmeta 704 B | 15.0.0 (2025-04) | 10 134 168 |
| LineageOS 24 `boot.img` | `AVBf` @100 663 232, v1.0, vbmeta 704 B | 17.0.0 (2026-11) | 9 053 968 |
| our v2hdr | **none** | 0.0.0 (2000-00) | 98 028 |

So the remaining differences between a booting stock image and the failing
diagnostic image are: (a) no AVB footer/signature, (b) `os_version` zero
(possible rollback/anti-downgrade rejection), (c) much smaller `dtb`. The
`fastboot boot` sanity test rules out a broken fastboot path.

### Attempt 3 prepared (not booted): v3hdr with stock os_version

One-variable experiment to separate the rollback hypothesis from the
signature hypothesis: same v2hdr layout, plus `os_version 15.0.0 / patch
2025-04` (matching the installed LineageOS boot), no AVB (we cannot sign with
Lineage/OnePlus keys):

| Item | Value |
|---|---|
| File | `artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-v3hdr-osver.img` |
| Size | 18 636 800 B |
| SHA-256 | `684ffdeb9d8e224228c712ff3771f2e84b3b696c50a3bfa82f07cab1115d18e1` |
| Header | v2, os_version 15.0.0 (2025-04), dtb 98 028 B @ `0x1f00000` |

If v3 also fails, the likely blocker is AVB signature verification in the ABL
(`secure: yes`), i.e. this device may refuse `fastboot boot` of unsigned
mainline images unless a partition-writing step (e.g. flashing a
verification-disabled vbmeta or the boot partition) is authorized — which the
current safety constraints prohibit. That decision, if reached, is for the
owner: continue with host-side-only work, or explicitly authorize an
inactive-slot write as a separate, documented risk.

## Corrected image prepared (not yet booted)

| Item | Value |
|---|---|
| File | `artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-v2hdr.img` |
| Size | 18 636 800 B |
| SHA-256 | `04a8d4206a04f1d7d910dd40a93f70923298e6061ced9d6f60a1260c5238ec11` |
| Header | v2, page 4096, header_size 1660, dtb_size 98 028, dtb_addr `0x1f00000` |
| Ramdisk | identical to the baseline `initramfs-diag.gz` (sha256 `240f247e…`, gzip OK) |
| Cmdline | `console=tty0 loglevel=7 rdinit=/init panic=10 diag=1` |
| Kernel/DTB | same Phase 1 `vmlinuz` (16 998 250 B) + `sm8150-oneplus-guacamoleb.dtb` |

The previously approved baseline image (`6e242a24…`) and both Wi-Fi images are
untouched; this is a new artifact under a new name and new SHA-256.

## Proposed retry (needs owner approval)

1. Optional sanity check: `fastboot boot artifacts/device/2026-11-20-slot-b/boot_b.img`
   (stock boot image, boots the existing Android; no writes). This tells us
   whether `fastboot boot` works at all on this ABL.
2. If `fastboot boot` works, retry with
   `oneplus7-gm1901-test-ram-v2hdr.img` (sha256 `04a8d420…`), same evidence
   collection (kernel/init/USB gadget/SSH/sysfs/dmesg, RAM log export) and the
   same recovery path (Power long-press / VolUp+VolDown+Power / `fastboot
   reboot`, `panic=10`).
3. Wi-Fi tests remain blocked until a USB-only success.
