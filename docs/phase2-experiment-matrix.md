# Phase 2 — hardware experiment matrix (attempts 1–8)

Date: 2026-11-20 (Asia/Yekaterinburg, +05). Board: OnePlus 7 **GM1901**
`guacamoleb`, serial `37d5a1f7`, LineageOS 22.2 build `6837089661`, slot `_b`,
unlocked (`orange`), `secure: yes`.

This file is the single ground-truth record for the Phase 2 `fastboot boot`
attempts. It was reconstructed from the on-disk raw evidence after the hardware
loop was stopped. Every statement carries one of:

- **OBSERVED** — recorded by a tool or a photo on this unit at a known time;
- **UPSTREAM** — published by the port author for the same board family;
- **INFERRED** — derived offline, basis stated;
- **UNVERIFIED** — asserted earlier but not supported by the evidence;
- **WITHDRAWN** — an earlier claim that the evidence contradicts.

Reproducible offline analysis: [`tools/phase2_forensics.py`](../tools/phase2_forensics.py),
[`tools/overlay_compat.py`](../tools/overlay_compat.py). Machine-readable output:
[`docs/evidence/2026-11-20-phase2-forensics/`](evidence/2026-11-20-phase2-forensics/)
(`images.json`, `overlay-compat.json`, `dtbo.json`, `kernel-config.txt`).

> **Rule used throughout:** `Booting OKAY` is a fastboot protocol reply, not a
> kernel event. Loss of the fastboot USB interface is a host-side observation,
> not a kernel event. Android returning afterwards is not proof that the supplied
> image executed. Only a kernel-side or screen-side observation counts as
> execution evidence, and no such observation exists for any mainline image.

## 1. Controls

| ID | Control | Why it is a control |
|---|---|---|
| C0 | Stock `boot_b` partition dump, `09f1d4fe…` | Byte-exact content of the currently flashed, booting Android boot image. Defines the "known-good" packaging: header v2, addresses, `os_version`, DTB container shape, AVB footer. |
| C1 | Stock `boot_b` re-flashed to RAM once (`usbone-run-2`, step 1) | Positive control for the `fastboot boot` command itself. |
| C2 | Repacked stock `boot_b` with only a cmdline token added, `57220555…` | Positive control for "stock content, AVB signature destroyed" (discriminator). |
| C3 | Phase 1 pmOS `boot.img`, `148b90de…` | Packaging reference produced by pmbootstrap (`append_dtb`), not a diagnostic image. Never booted. |

## 2. Artifact inventory (verified with SHA-256 today)

| ID | File (`artifacts/…`) | Size (B) | SHA-256 | Header / key fields | DTB section | Booted? |
|---|---|---|---|---|---|---|
| C0 | `device/2026-11-20-slot-b/boot_b.img` | 100 663 296 | `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d` | v2, page 4096, hdr 1660, os 15.0.0 (2025-04), kernel 50 057 924 (`UNCOMPRESSED_IMG`), ramdisk 18 688 215, kernel/ramdisk/dtb/tags `0x8000/0x1000000/0x1f00000/0x100`, second 0 | 10 134 168 B, 20 FDTs, base FDT #4 has `__symbols__` (1 626 labels) | (flashed) |
| C0a | `device/2026-11-20-slot-b/boot_a.img` | 100 663 296 | `d90e1de43a0b3d201a0fa0c12ee1016827acb3fa963cd0ae2582c6f7851d5b70` | v2, kernel 47 958 724, same DTB sha | same | no |
| C2 | `pmos/2026-11-20-diag/disc-stock-repack-modcmdline.img` | 78 893 056 | `57220555e8532fe7be8c559706e4c415e840975df50ad8e57211cbbc25869159` | v2, os 15.0.0, kernel/ramdisk/DTB **byte-identical** to C0 (`5df9970d…`/`e84e9c95…`/`f3afd969…`), cmdline = stock + ` diagtest=1`, **no AVB footer** | 10 134 168 B, 20 FDTs (identical to C0) | `usbone-run-4` |
| C3 | `pmos/2026-11-20/boot.img` | 27 566 080 | `148b90de267293f264f2f382f03d8dca159fdb086d8b4fd7afa2d9b0c9ae9969` | v0, os 0, kernel blob 17 096 278 (`Image.gz` + appended DTB), ramdisk 10 464 295, second `0xf00000` | appended to kernel | **no** |
| A0 | `pmos/2026-11-20-diag/oneplus7-gm1901-test-ram.img` | 18 636 800 | `6e242a24ff1160992c4e3f0d275516338ebf3b62e8a68f057ee0be265c9c11a4` | v0, os 0, kernel 17 096 278 (`Image.gz` 16 998 250 `367414e3…` + DTB 98 028 `8bcbe47d…`), ramdisk 1 533 219 `240f247e…`, second `0xf00000`, name `gm1901-diag` | appended to kernel | `usbone-run-1` |
| A1 | `pmos/2026-11-20-diag/…-v2hdr.img` | 18 636 800 | `04a8d4206a04f1d7d910dd40a93f70923298e6061ced9d6f60a1260c5238ec11` | v2, os 0.0.0, kernel 16 998 250 (`Image.gz` `367414e3…`), ramdisk same, second 0, dtb `0x1f00000` | 98 028 B, **1 FDT**, `msm-id <339 0x20000>`, `board-id <0 0>`, `compatible` oneplus-first, **no `__symbols__`** | `usbone-run-2` |
| A2 | `pmos/2026-11-20-diag/…-v3hdr-osver.img` | 18 636 800 | `684ffdeb9d8e224228c712ff3771f2e84b3b696c50a3bfa82f07cab1115d18e1` | = A1 + `os_version 15.0.0 (2025-04)` (byte diff: 3 bytes) | same as A1 | `usbone-run-3` |
| A3 | `pmos/2026-11-20-diag/…-v4hdr-board8.img` | 18 636 800 | `226bcf11bf4ee3c9523f5ddd56103a8dc1e963a805835d482de61ae39c21ce29` | = A2 + root `qcom,board-id <8 0>` (byte diff: 1 byte) | 98 028 B, `9285aada…`, board-id `<8 0>` | `usbone-run-5` |
| A4 | `pmos/2026-11-20-diag/…-v5hdr-compat.img` | 18 636 800 | `c6095bd19643ad4b0ad938bdc3de66207b889afb35c82bd97cd159cf8265010b` | = A3 + root `compatible` reordered to `qcom,sm8150`-first (byte diff: 47 bytes) | 98 028 B, `9349e36e…`, `compatible` qcom-first | `usbone-run-6`, `usbone-run-7` |
| A5 | `pmos/2026-11-20-diag/…-v6hdr-stockdtb.img` | 28 676 096 | `556b3dd78e087eed0f5b20572c8b9b83ecbcde897e7008e8366cc94d59fec44b` | kernel/ramdisk/header fields **identical to A3/A4** | **stock** 10 134 168 B container `f3afd969…` (20 FDTs) | **no** |
| A6 | `pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-wifi.img` | 59 150 336 | `fdaa998e…` | v0 variant with Wi-Fi firmware, cmdline `diag.wifi=1` | appended | **no** |
| A7 | `pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-wifi-v2.img` | 59 162 624 | `ca6f37fd…` | v0 variant, 14 modules | appended | **no** |
| R0 | `lineageos/lineage-24.0-20261115/boot.img` | 100 663 296 | `4e4bfc6117cf3121e0d7b5cd15dfd43f4d286529df6687e573167fd9b2767cca` | v2, os 17.0.0 (2026-11), kernel 49 111 064 (raw arm64 `Image`, `ARMd` at 0x38), ramdisk 18 968 243 | 9 053 968 B (`1900289f…`), 20 FDTs | no |
| D0 | `device/2026-11-20-slot-b/dtbo_b.img` | 25 165 824 | `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75` | DT table 3 213 651 B, 10 overlay entries; entry 1 = dtsi 18857, pcb 12–55 (this unit) | overlay: 193 fragments, **237 label fixups**, 0 path targets | (flashed) |
| D1 | `device/2026-11-20-slot-b/dtbo_a.img` | 25 165 824 | `4e03b331fb34ce3d65cf63d976cc0f630eee8d2c97568cdc2288a696b6dd8d43` | payload identical to D0 (10-byte version marker differs) | same | (flashed) |

**Built after the review; current status per row:**

| ID | File | Size (B) | SHA-256 | Change vs C0 | State |
|---|---|---|---|---|---|
| A8 (Control A) | `pmos/2026-11-20-diag/control-a-diagtest.img` | 78 893 056 | `4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5` | stock `boot_b` repack, kernel/ramdisk/DTB container byte-identical, **cmdline + ` androidboot.diagtest=1`** (one 23-byte run at offset 329), no AVB footer | **booted once (authorized) — O1 OBSERVED**: `ro.boot.diagtest=1` on a fresh session (`btime` 17:54:16); see [phase2-control-a-result.md](phase2-control-a-result.md) |
| B (Variant B) | `pmos/2026-11-20-diag/variant-b-cpuq.img` | 78 893 056 | `4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34` | Control A + **exactly 1 byte** (FDT #4 `/__symbols__` `CPU0`→`CPUQ`, image offset 71 267 366); header `id` vendor value `d8beceae…` unchanged (not AOSP SHA-1; stock is also non-AOSP — [investigation](phase2-variant-b-id-investigation.md)); 12/12 builder + **23/23** verifier checks; overlay applies to A and fails `FDT_ERR_NOTFOUND` on B | **booted once (authorized) — B3 INCONCLUSIVE**: no Android from the supplied image in the observed session; later stock-Android session reached via the owner's manual shutdown + power-on (not an autonomous fallback); screen evidence does not identify the mechanism. Supporting at most, not proof. Result: [phase2-variant-b-result.md](phase2-variant-b-result.md) |

"Modified variable" chain, verified by byte diff (only the stated bytes change):
`A1 → A2` os_version (3 B) · `A2 → A3` board-id (1 B) · `A3 → A4` compatible order
(47 B) · `A4 → A5` DTB section (98 028 B single FDT → 10 134 168 B stock
container; kernel/ramdisk/header identical) · `C0 → C2` cmdline (+11 B) and
removal of the AVB footer.

The build commands for `A1…A5` were not archived (provenance gap); their contents
and deltas were re-derived offline today and are listed above.

## 3. Experiment matrix (hardware runs, chronological)

| row | run dir (evidence) | Time (+05) | Image | Exact fastboot result | USB / PnP / ADB observation | Screen observation | Kernel-execution evidence | Verdict |
|---|---|---|---|---|---|---|---|---|
| 1 | `usbone-run-1` | 16:02:31 | A0 v0 | `Sending 'boot.img' (18200 KB) OKAY [0.459s]` / `Booting OKAY [0.081s]` | `fastboot` + PnP `Android Bootloader Interface USB\VID_18D1&PID_D00D\37D5A1F7` continuously t+5…t+60 s; no ADB; no new USB device | **OBSERVED** owner photo `usbone-run-1/fail-fastboot-mode.png`: OnePlus **"Fastboot Mode"** screen | none | **FAILED** — ABL stayed in fastboot |
| 2 | `usbone-run-2` step 1 | 16:17:23 | C0 stock dump | `Sending 'boot.img' (98304 KB) OKAY [2.376s]` / `Booting OKAY [0.081s]` | fastboot absent at t+0/2/4/6/8 s; ADB present at t+10 s; Android normal | none | Android userspace returned; **attribution unverified** (C0 content == flashed slot b, so a fallback boot would look identical) | command usable; execution **UNVERIFIED** |
| 3 | `usbone-run-2` step 2 | 16:18:11 | A1 v2hdr | `Sending (18200 KB) OKAY [0.463s]` / `Booting OKAY [0.081s]` | fastboot + PnP bootloader interface continuously t+5…t+75 s; no ADB; no gadget | none | none | **FAILED** |
| 4 | `usbone-run-3` | 16:22:40 | A2 v3 | `Sending (18200 KB) OKAY [0.461s]` / `Booting OKAY [0.081s]` | fastboot + PnP t+5…t+100 s; no ADB; no gadget | none | none | **FAILED** |
| 5 | `usbone-run-4` | 16:27:46 | C2 discriminator | `Sending (77044 KB) OKAY [1.885s]` / `Booting OKAY [0.081s]` | t+5 s garbled serial `????????????`; t+10 s fastboot gone; t+20 s ADB `37d5a1f7 device` | none | Android userspace returned; **execution of the repacked image UNVERIFIED** | "AVB not enforced" claim **UNVERIFIED** |
| 6 | `usbone-run-5` | 16:31:04 | A3 v4 | `Sending (18200 KB) OKAY [0.466s]` / `Booting OKAY [0.081s]` | fastboot + PnP t+5…t+120 s; no ADB; no gadget | none | none | **FAILED** |
| 7 | `usbone-run-6` | 16:38:51 | A4 v5 | `Sending (18200 KB) OKAY [0.462s]` / `Booting OKAY [0.081s]` | fastboot + PnP t+5…t+65 s; garbled serial t+70 s; **USB gone from t+75 s to t+100 s**; no ADB, no gadget | none — the file filed as `usbone-run-6/screen-photo-resent.png` is **byte-identical** (`be38dacf…`) to the run-1 photo, mtime 16:08:51, i.e. it is not a run-6 photo | none | **INCONCLUSIVE → FAILED**; "ABL handoff achieved" **WITHDRAWN** |
| 8 | `usbone-run-7` | 16:44:38 | A4 v5 (repeat, same SHA-256) | `Sending (18200 KB) OKAY [0.501s]` / `Booting OKAY [0.080s]` | fastboot t+1…t+40 s; **gone at t+48 s**; no ADB, no gadget | none | none | **INCONCLUSIVE → FAILED**; repeat without new instrumentation |
| 9 | `usbone-run-8` | 16:48:40 | (C2 re-read only) | `Sending (77044 KB) … FAILED (Write to device failed in SendBuffer() (Too many links))` — image never downloaded | Android session present with `up=60.14` | none | none | **INVALID RUN** (no data) |
| 10 | `control-a-run` | 17:54:10 | A8 Control A | `Sending 'boot.img' (77044 KB) OKAY [1.863s]` / `Booting OKAY [0.081s]` — **single authorized issue**, exit 0 | anchor = `Booting OKAY` at **17:54:12.298**; garbled serial t+0.2 s; fastboot gone t+7.1 s; Android USB `22D9:2769` back at **t+16.8 s**; ADB online | no photo (agent has no camera control); observer emitted PHOTO_REQUIRED at t+0/5/15/30/60 | **OBSERVED**: fresh session `btime` 17:54:16 (+05), `ro.boot.diagtest=1`, `dtb_idx=4`, `dtbo_idx=1`, build/slot unchanged | **PASS — supplied-image cmdline execution observed; RAM boot control validated** |
| 11 | `variant-b-run` | 18:53:51 | B Variant B | `Sending 'boot.img' (77044 KB) OKAY [1.901s]` / `Booting OKAY [0.081s]` — **single authorized issue**, exit 0 | anchor 18:53:53.261; fastboot interface removed **t+31.5 s** and did not return; window end: no adb/fastboot; ~18:56:53 USB `22D9:2768` (est.); owner then **pressed Shutdown and powered on** | photos: Fastboot Mode with "… key to shutdown" upper-left; black screen with the **same** text (prompt in both; no distinct abort marker) | **no Android from the supplied image in the observed session**; later fresh session (`btime` 18:57:56) has `ro.boot.diagtest` empty but was reached via **manual recovery**, not an observed autonomous fallback | **B3 INCONCLUSIVE; manual recovery recorded separately; supporting at most, mechanism not identified** ([result](phase2-variant-b-result.md)) |

### Why the "diagtest" verification failed (explicit answer to Task 1)

`diagtest=1` **was not verified, and could not have been verified** by the method
used. Three independent reasons, all OBSERVED:

1. **The token was not visible to Android.** `C2`'s cmdline is
   `… androidboot.boot_devices=soc/1d84000.ufshc diagtest=1`. Android `init`
   imports only `androidboot.*` keys into `ro.boot.*`; a bare `diagtest=1` token
   has no property representation. `getprop diagtest` is therefore empty whether
   or not the image ran. (`androidboot.diagtest=1` would have worked.)
2. **`/proc/cmdline` is not readable by the shell user.** OBSERVED today:
   `cat /proc/cmdline` → `Permission denied` (SELinux, `shell` uid 2000);
   `adb root` was refused earlier in the project (rooted debugging off).
3. **It was checked on the wrong boot session.** The check at 16:48:40 ran on the
   Android session that started at **16:47:46** (after the v5 repeat), i.e. ~20 min
   after the discriminator session (16:27:46 → Android back 16:28:06) had ended.
   That session's cmdline could never contain the discriminator's token, and the
   accompanying `fastboot boot` in the same run failed at the USB transport layer.

`usbone-run-8/cmdline-discriminator.txt` therefore contains no information about
the discriminator test.

## 4. Device ground truth after the runs (OBSERVED, read-only)

| Item | Value |
|---|---|
| Current state | Android running; `adb devices` → `37d5a1f7 device`; no fastboot device; no restore needed |
| Build / slot | `6837089661` (LineageOS 22.2), slot `_b`; boot/dtbo untouched as far as recorded |
| Uptime / `btime` | booted **16:52:18**; uptime increasing normally during checks (443 → 483 s) |
| Boot reasons | `ro.boot.bootreason=bootloader`, `sys.boot.reason=bootloader` |
| Recent Android boots (`persist.sys.boot.reason.history`, epoch → +05) | `1795174458`=**16:34:18**, `1795175002`=**16:43:22**, `1795175266`=**16:47:46**, `1795175538`=**16:52:18** |
| Battery | 100 %, USB powered |
| `/proc/cmdline` | not readable by `shell` (`Permission denied`) |

The 16:43:22 and 16:47:46 boots are the recoveries after `usbone-run-6` and `usbone-run-7`. **No
recovery command was recorded for `usbone-run-6`, `usbone-run-7` or `usbone-run-8`**, and the mechanism is
unknown; the `bootreason=bootloader` value means only that the boot was
initiated from the bootloader environment, which is also what a
`fastboot reboot` produces — it cannot distinguish a fallback boot from an
executed fastboot image.

## 5. Evidence-integrity findings

These are defects in the experiment record, not accusations; they limit what can
be concluded and are binding on the next design.

1. **No independent screen evidence after `usbone-run-1`.** The only screen photograph in
   the whole evidence tree is `usbone-run-1/fail-fastboot-mode.png`
   (SHA-256 `be38dacf…`). The file `usbone-run-6/screen-photo-resent.png` is
   byte-identical to it (same SHA-256, mtime 16:08:51 — before `usbone-run-6` existed), so
   its screen state is **undocumented**. `usbone-run-2` (step 2), `-3`, `-4`,
   `-5`, `-6`, `-7` and `-8` have no screen evidence at all, although the image design provides a framebuffer console
   (`/chosen/stdout-path="display0"`, `simple-framebuffer`, `CONFIG_FRAMEBUFFER_CONSOLE=y`).
2. **Recovery actions unrecorded** for `usbone-run-6` through `usbone-run-8` (Android boots at 16:43:22,
   16:47:46, 16:52:18 with no transcript).
3. **Poll instrumentation changed between runs and was not archived.** The
   `pnp=[…]` field has three different formats (`usbone-run-1`, `usbone-run-2`/`-5`, `usbone-run-3`) and
   the polling scripts are not in the repository. `pnp=[]` therefore means "no
   match for that run's filter", **not** "no USB device of any kind".
4. **Partition digests were not re-read after the tests**, although
   `docs/phase2-diag-image.md` lists this as required Gate 2 evidence. "No
   writes occurred" rests on the command list (`reboot bootloader`,
   `fastboot boot`, `fastboot reboot`), not on post-test digests.
5. **Build commands for A1…A5 were not archived**; only hashes and journal text
   exist. The claimed single-variable deltas were re-derived and confirmed today.
6. **The discriminator lacked a usable channel.** See section 3.

## 6. What the evidence proves and does not prove

**Proven (OBSERVED):**

- The ABL accepts the download and answers `Booting OKAY` for every image tried,
  including unsigned mainline images. This reply carries no information about
  content acceptance.
- Under identical host conditions, stock-content images were followed by a
  running Android within ~10–20 s, while every mainline-content image left the
  device without any Android/gadget evidence for ≥75 s.
- The only screen evidence captured (`usbone-run-1`, v0) shows the **Fastboot Mode**
  screen.
- The device is now back on Android in slot `_b`, healthy, with no restore action
  outstanding.
- Offline (mechanism now stated precisely): base `/__symbols__` maps **1 626
  labels to node paths** (all 1 626 paths exist and their nodes carry phandles);
  DTBO entry 1 declares **237 labels / 714 fixup entries** of the libfdt form
  `"<path>:<property>:<offset>"`, all 714 of which are resolvable inside the
  overlay. The mainline DTB has **no `/__symbols__` node at all**, so **0 of the
  237 labels** can resolve and `overlay_fixup_phandles` must fail
  (`FDT_ERR_NOTFOUND`). Evidence: `overlay-compat.json`.
- **That `fastboot boot` executes a supplied image on this device** (`control-a-run`,
  OBSERVED): an unsigned repacked stock image booted Android, and its cmdline token
  appeared as `ro.boot.diagtest=1` on a session whose `btime` is 3.7 s after
  `Booting OKAY`.
- **That AVB is not enforced on the `fastboot boot` path** (same run: the image has
  no AVB footer and executed anyway) — the earlier discriminator could not prove
  this, Control A did.
- **That the RAM-boot path runs the ABL's normal device-tree step** (same run:
  `ro.boot.dtb_idx=4`, `ro.boot.dtbo_idx=1` for the supplied stock-DTB image).

**Not proven (UNVERIFIED / WITHDRAWN):**

- That any mainline kernel executed, even partially, in any run.
- That `compatible` string ordering is an ABL selection requirement (no
  mechanism, no replication, contradictory timings: 70 s vs 48 s).
- That "v5 passed ABL" / "ABL handoff achieved" / "the ABL gate is solved".

## 6a. Evidence weighting: how a Variant B failure must be classified

Variant B was **built, offline-verified (23/23) and then executed once**
(2026-11-20, authorized single attempt): `variant-b-cpuq.img`, SHA-256
`4aa91cd6…`, header `id` kept as the vendor value. Observed result:
**B3 — INCONCLUSIVE**: no Android from the supplied image in the observed
session; the "… key to shutdown" prompt appears in **both** photos, so the screen
evidence does not identify an ABL abort; the later stock-Android session was
reached via the owner's **manual shutdown + power-on**, not an observed autonomous
fallback. The classification rules are binding, and the
result is **supporting evidence, not proof**:

| Result | Classification | Why |
|---|---|---|
| Control A yields `ro.boot.diagtest=1` | **OBSERVED** execution of the supplied cmdline | only mechanism that can produce the property |
| Variant B fails to hand off, reproducibly, with the predicted screen/USB signature | **strong supporting evidence** for the DTBO-overlay gate | the overlay cannot resolve its label; matches upstream's erase requirement |
| Variant B fails, but for any other signature, or once only | **INCONCLUSIVE** | a single failure cannot separate overlay application from other bootloader rejections, device state, or timing |
| Variant B boots and the property appears | **refutes** the overlay gate for the RAM path | overlay failure was not fatal / not applied |

Variant B failure is **not** automatic proof of an exclusive root cause. A
failure is also consistent with (a) the ABL rejecting any modified DTB container
for its own reasons, (b) the modified `__symbols__` tripping a bootloader
sanity/integrity check unrelated to label resolution, (c) the observation state
(USB/timing) rather than the image, and (d) a different earlier rejection that
later images also hit. Conclusiveness needs Control A first, a reproducible
failure, and disappearance of the failure when the overlay is neutralised.

## 7. Raw evidence index

| Path | Content |
|---|---|
| `artifacts/pmos/2026-11-20-diag/usbone-run-1/` … `usbone-run-8/` | fastboot transcripts, polling logs, screen photo (`usbone-run-1`) |
| `docs/evidence/2026-11-20-phase2-forensics/images.json` | full header/section/AVB parse of all 11 boot images |
| `docs/evidence/2026-11-20-phase2-forensics/overlay-compat.json` | `__symbols__` paths, `__fixups__` labels/entries, resolution counts (stock vs mainline) |
| `docs/evidence/2026-11-20-phase2-forensics/dtbo.json` | all 10 DTBO entries, ids, fragments, fixups |
| `docs/evidence/2026-11-20-phase2-forensics/kernel-config.txt` | extracted embedded kernel config (252 775 B) |
| `docs/evidence/2026-11-20-phase2-control-a/` | Control A build + 24-check verification, Variant B offline validation, modified DTB container (validation only) |
| `docs/phase2-usbone-attempt1.md` | earlier narrative report (contains the withdrawn v5 section) |
