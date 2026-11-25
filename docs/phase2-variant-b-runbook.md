# Phase 2 — Variant B runbook (executed once; result **B3 + B5**)

Status: **EXECUTED ONCE on 2026-11-20 under explicit owner authorization; result
B3 + B5** (ABL aborted into a bootloader shutdown screen; Android returned on the
flashed slot without the token). Result document:
[phase2-variant-b-result.md](phase2-variant-b-result.md). This runbook is kept as
the procedure that was followed; no further run is authorized. Nothing touched a
partition: the only device commands were `adb reboot bootloader`, read-only
`fastboot getvar`, one `fastboot boot` — no recovery command was needed.

Result document: [phase2-control-a-result.md](phase2-control-a-result.md) ·
Decision context: [phase2-next-decision.md](phase2-next-decision.md) ·
Diagnosis: [phase2-root-cause-analysis.md](phase2-root-cause-analysis.md).

## 1. Image identity (built offline from Control A)

| Item | Value |
|---|---|
| File | `artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img` |
| Size | **78 893 056 B** (in the 100 663 296 B `boot` partition and the 805 306 368 B fastboot limit) |
| **SHA-256** | **`4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34`** |
| Base | Control A `4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5` |
| Change | **exactly one byte**: FDT #4 `/__symbols__` label `CPU0` → `CPUQ` (last character), image offset **71 267 366**, `0x30` → `0x51` |
| Diff vs Control A | **1 run, 1 byte** (verified) |
| Diff vs stock pre-AVB | 2 runs: cmdline `" androidboot.diagtest=1"` (offset 329, 23 B) and this 1 DTB byte |
| Kernel / ramdisk / boot header / cmdline / addresses | **byte-identical to Control A** (kernel `5df9970d…`, ramdisk `e84e9c95…`, `os_version 15.0.0/2025-04`, kernel `0x8000`, ramdisk `0x1000000`, second `0x0`, tags `0x100`, dtb `0x1f00000`) |
| AVB footer | absent (cannot be signed; unavoidable) |
| Header v2 `id` field | **unchanged vendor value** `d8beceae87bfb28d4a1b704937740ffb41403c65` (same as stock and Control A). It is **not** the AOSP SHA-1 of the sections: stock itself is not (`d8beceae…` stored vs `a658d0aa…` computed), and no probed construction reproduces it. Investigation and decision: [phase2-variant-b-id-investigation.md](phase2-variant-b-id-investigation.md). Recomputation was deliberately **not** applied (instruction: document, do not blindly modify). The `id` is a constant, not an experimental variable. |

### 1a. Why `id` was not "corrected"

- The AOSP v2 formula (verified from `mkbootimg.py`) was validated against a
  LineageOS image built with AOSP `mkbootimg`: stored id matches computed id
  exactly (`0868fe23…`), so the implementation is right.
- The stock OnePlus image does **not** follow it: stored `d8beceae…` vs computed
  `a658d0aa…`. A ~100-construction probe (padded payloads, LE/BE sizes, all
  section permutations, per-section digests, whole-image and header variants,
  inner `UNCOMPRESSED_IMG` kernel, other partitions) reproduces **none** of the
  vendor ids. The field is vendor/stale relative to the stored bytes.
- Because stock itself boots with a non-AOSP `id`, the ABL demonstrably does not
  enforce the AOSP digest; and because the vendor digest cannot be computed, no
  "more correct" value exists to write. Variant B therefore keeps the exact value
  that the successfully-booted Control A used — the audited image hash
  `4aa91cd6…` stands.
- Residual caveat (stated, not hidden): a vendor-specific self-consistency check of
  unknown semantics covering the DTB cannot be ruled out offline. If one existed,
  any DTB modification would fail it regardless of the `id` value. That is one of
  the explicit alternatives in the failure classification (§5).

Build: `python tools/build_variant_b.py` (12/12 checks; refuses to write unless the
only difference from Control A is that one byte).
Verification: `python tools/verify_variant_b_image.py` (**23/23 checks PASS**),
evidence [`verify-variant-b.json`](evidence/2026-11-20-phase2-variant-b/verify-variant-b.json),
[`build-variant-b.json`](evidence/2026-11-20-phase2-variant-b/build-variant-b.json).

## 2. Offline DTBO revalidation (requirement 5)

Re-run against the **built images**, not the earlier validation artifact:

- Stock DTBO entry 1 applied to **Control A's** FDT #4 under the libfdt algorithm:
  **success**, 237/237 labels, 714/714 fixup entries, 132/132 fragments,
  tree 3 420 → 4 218 nodes.
- Same overlay applied to **Variant B's** FDT #4: **failure** at
  `overlay_fixup_phandles`, `FDT_ERR_NOTFOUND` (code 1):
  `label 'CPU0': base /__symbols__ has no such symbol` (236/237 labels resolvable).

This is the exact, deterministic difference the hardware test is meant to expose:
everything else in the image is identical.

## 3. Session discrimination — the property alone is NOT enough

The current Android session **is the Control A session**: `ro.boot.diagtest=1`,
`btime = 2026-11-20T17:54:16+05:00`. Variant B intentionally keeps Control A's
cmdline (requirement 2), so its token is the **same** `androidboot.diagtest=1`.

Therefore a `ro.boot.diagtest=1` reading can no longer, by itself, be attributed
to the new image. The scripts now enforce this:

- `run-variant-b-boot.ps1` records the **pre-boot session** (build, slot,
  `ro.boot.diagtest`, `btime`) in the anchor JSON and its log.
- `observe.ps1` captures the **pre-anchor** session into `session-pre.txt` and any
  **post-anchor** session into `session-post.txt`, writes
  `session-identity.json`, and applies one decision table:

| Pre-boot session | Post-boot session | Verdict | Meaning |
|---|---|---|---|
| token 1, btime T | **btime T (unchanged)** | `NO_NEW_SESSION_CONTROL_A_STILL_RUNNING` | the token is the stale Control A one — **not evidence about Variant B** |
| btime T | **btime > boot command**, token 1 | `SUPPLIED_IMAGE_EXECUTED` | a new session whose cmdline carried the token ⇒ Variant B reached Android |
| btime T | **btime > boot command**, token absent | `FRESH_SESSION_WITHOUT_TOKEN` | Variant B did **not** reach Android; the ABL fell back to the flashed slot |
| btime T | btime predates the boot command | `NEW_SESSION_BUT_BTIME_PREDATES_BOOT` | inconsistent clocks — treat as inconclusive |
| btime T | no ADB session | `NO_ANDROID_SESSION_AFTER_BOOT` | no Android returned |
| — | — | `INCONCLUSIVE_UNANCHORED` | fastboot never printed `Booting OKAY` |

The decision table is covered by an offline self-test:
`powershell -File tools/phase2/observe.ps1 -SelfTest` → **PASS 7/7**.
The "existing Control A session must not be mistaken for a Variant B result" case
was also exercised live (simulated mid-run anchor): verdict
`NO_NEW_SESSION_CONTROL_A_STILL_RUNNING` with `session_changed=False`.

## 4. Proposed hardware test (one boot, no writes)

```powershell
# tool paths (every snippet initialises them explicitly)
$pt  = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools"
$adb = Join-Path $pt "adb.exe"
$fb  = Join-Path $pt "fastboot.exe"

# 1) read-only preflight; records the pre-boot session (btime + token)
powershell -File tools/phase2/run-variant-b-boot.ps1 -PreflightOnly

# 2) independent observer, started BEFORE the boot
$runDir = "artifacts/phase2/variant-b-run"
Start-Process powershell -ArgumentList @(
    "-NoProfile", "-ExecutionPolicy", "Bypass",
    "-File", "tools/phase2/observe.ps1",
    "-OutDir", $runDir, "-DurationSec", "150", "-IntervalSec", "1")

# 3) the single hardware command (launcher performs immediate checks + anchor)
powershell -File tools/phase2/run-variant-b-boot.ps1

# 4) after Android or recovery:
powershell -File tools/phase2/collect-android.ps1
```

- The launcher verifies the image hash/size, device identity, battery, slot,
  unlocked state and fastboot availability **immediately before** booting, and
  refuses to run twice (anchor guard).
- Screen photos at t+0/5/15/30/60/120 are requested by the observer; they are
  required only for the "no Android, no fastboot" branch (B3).
- Battery ≥ 95 %, owner present, direct cable, recovery text understood.

## 5. Expected outcomes and classification (fixed before the run)

**Observed on 2026-11-20: B3 (primary) + B5 (aftermath).** `Booting OKAY` was
printed; the fastboot interface dropped at **t+31.5 s** and never returned; the
device was absent from USB for ≈2.5 min; the owner's photo shows a black
**"… key to shutdown"** bootloader abort screen; Android then returned in a
**fresh session without the token** (`btime` 18:57:56, `ro.boot.diagtest` empty),
i.e. on the flashed slot. Full evidence:
[phase2-variant-b-result.md](phase2-variant-b-result.md).

The rules below were fixed before the run and are retained for the record.

The only variable is whether the ABL can apply the stock overlay to Variant B's
DTB. B differs from the *successful* Control A by exactly the one label byte.

| # | Observation | Classification | Interpretation |
|---|---|---|---|
| **B1** | No Android; fastboot interface **persists** ≥60 s (device still answers `fastboot devices`) | **strong supporting evidence** for the overlay gate | ABL could not complete the DTBO merge and returned to fastboot |
| **B2** | `Booting OKAY`, fastboot disappears, then a **fastboot interface returns** (device reset to bootloader), no Android | **strong supporting evidence** | overlay application aborted the boot; ABL reset |
| **B3** | `Booting OKAY`, fastboot gone, **no Android and no fastboot** for ≥120 s | **INCONCLUSIVE** | H2 and H3 (kernel crash) both predict silence; screen photo is required |
| **B4** | **Android returns in a fresh session with `ro.boot.diagtest=1`** (new `btime`) | **refutes** the RAM-path overlay gate | the missing symbol was tolerated / overlay not applied in this path |
| **B5** | Android returns in a fresh session **without** the token | **INCONCLUSIVE / supporting** | B did not reach Android; the ABL fell back to the flashed slot. USB timeline distinguishes a reset (B2-like) from a silent fallback |
| **B6** | No `Booting OKAY` (transport error) | **INVALID RUN — no data** | one attempt consumed; no retry |

**Do not overstate a failure.** Per [phase2-experiment-matrix.md](phase2-experiment-matrix.md)
§6a, a B failure is strong supporting evidence, not proof of an exclusive root
cause. Explicitly, a failure does **not** exclude:
(a) the ABL rejecting a modified DTB container for its own integrity reasons —
including a **vendor-specific digest check of unknown semantics** (the header
`id` is vendor/stale and cannot be recomputed; see §1a);
(b) a bootloader sanity check unrelated to label resolution;
(c) a device/USB state artefact;
(d) a different earlier rejection shared by earlier images.
Confidence requires a reproducible failure signature plus the disappearance of
the failure when the overlay is neutralised (a write-dependent step, separately
authorized).

## 6. Recovery procedure (multi-step; success not guaranteed)

Identical to the Control A procedure and documented in
[phase2-control-a-runbook.md](phase2-control-a-runbook.md) §6. Summary:

1. If `fastboot devices` lists the phone → `fastboot -s 37d5a1f7 reboot`, wait 90 s.
2. If nothing on USB → wait 120 s → force power off (Power 10–15 s) → power on.
3. If still no Android → bootloader (Vol Up + Vol Down + Power) → `getvar current-slot` → `reboot`.
4. If the bootloader is unreachable after two attempts → stop; only owner-authorized
   actions follow (no writes were made by the experiment).
5. Verify recovery: build `6837089661`, slot `_b`, `sys.boot_completed=1`, battery.

Recovery is not guaranteed to be one command and may take several attempts. A
failed `fastboot boot` can leave the phone where only a physical action brings it
back (observed in Phase 2 run 7).

## 7. Strict stop conditions

- **No boot without a separate explicit authorization naming hash `4aa91cd6…`.**
- One Variant B boot only. No retry after an invalid run (B6) or any unexpected
  observation; no "one more try".
- No `flash`, `erase`, `set_active`, `oem` or `vbmeta` command. DTBO untouched.
- Stop if the preflight fails (hash, identity, battery, slot, unlocked, fastboot).
- Stop if the pre-boot session cannot be read (`btime`/token) — the discrimination
  would be impossible.
- Stop after the first classified outcome B1–B5 and report; do not run Variant C
  or a second B image.
- Two failed recovery attempts end the session.
- Screen photos: if B3 occurs and no photo exists, the result stays INCONCLUSIVE
  and hardware work stops.

## 8. Status after the run

- Variant B was **executed once (2026-11-20)**: result **B3 + B5**, classified as
  supporting evidence for the DTBO hypothesis, not proof.
- The phone recovered by itself on the flashed slot: build `6837089661`, slot `_b`,
  `sys.boot_completed=1`, fresh `btime` 18:57:56, `ro.boot.diagtest` empty,
  battery 100 %, no fastboot device.
- No partition write, no flash/erase/slot change, no DTBO modification, no retry,
  no further boot. Hardware experimentation is **stopped**.
- Image/evidence status: `variant-b-cpuq.img` unchanged (`4aa91cd6…`, 23/23 offline
  checks); raw run evidence in `artifacts/phase2/variant-b-run/`.
- Offline artifacts that remain valid: builder 12/12, verifier 23/23, DTBO
  application revalidation (Control A success, Variant B `FDT_ERR_NOTFOUND`),
  observer self-test 7/7, dry-run validation record
  [`dryrun-validation.txt`](evidence/2026-11-20-phase2-variant-b/dryrun-validation.txt).
