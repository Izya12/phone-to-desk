# Phase 2 — next decision (updated after Control A result and Variant B preparation)

Date: 2026-11-20. Updated after Control A was **executed once (O1 OBSERVED)**,
Variant B was **built and verified offline** and the header-`id` question was
investigated. **No partition has been written. One Variant B boot is authorized
(2026-11-20, single attempt).**

Runbook: [phase2-control-a-runbook.md](phase2-control-a-runbook.md) ·
Evidence: [phase2-experiment-matrix.md](phase2-experiment-matrix.md) ·
Diagnosis: [phase2-root-cause-analysis.md](phase2-root-cause-analysis.md).

## 1. State of the proposed experiment

| Item | Status |
|---|---|
| Control A (stock repack + `androidboot.diagtest=1`) | **built, verified and booted exactly once** (owner-authorized): 78 893 056 B, SHA-256 `4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5`; 24/24 offline checks; **O1 OBSERVED** — `ro.boot.diagtest=1` on a fresh session (`btime` 3.7 s after `Booting OKAY`), build/slot unchanged. Result: [phase2-control-a-result.md](phase2-control-a-result.md) |
| `ro.boot.diagtest` observability | **verified and exercised**: Android 15 init maps every `androidboot.*` cmdline key to `ro.boot.*`; the stock cmdline's own tokens are visible as `ro.boot.hardware/memcg/vbmeta.avb_version`; no `/proc/bootconfig` on kernel 4.14 |
| Variant B | **executed once (2026-11-20, authorized single attempt): result B3 INCONCLUSIVE** — no Android from the supplied image in the observed session; the later stock-Android session was reached by the owner's manual shutdown + power-on (not an autonomous fallback); screen evidence does not identify the mechanism. 78 893 056 B, SHA-256 `4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34`, exactly 1 byte different from Control A; header `id` vendor value kept ([investigation](phase2-variant-b-id-investigation.md)). Supporting evidence, not proof. Result: [phase2-variant-b-result.md](phase2-variant-b-result.md) |
| Hardware action | **Control A: executed once (O1).** Variant B: **one boot authorized**; no flash/erase/slot change |
| Observation scripts | used: `tools/phase2/preflight.ps1`, `run-control-a-boot.ps1`, `observe.ps1`, `collect-android.ps1`; anchor `boot-anchor.json` at `Booting OKAY` |
| Recovery procedure | not needed for the authorized run (Android returned by itself) |

## 2. Control A outcome and the decision that follows

**Result: O1 — OBSERVED.** The ABL executed the supplied unsigned image, its
cmdline reached Android (`ro.boot.diagtest=1`), and the ABL ran its normal
device-tree step on it (`dtb_idx=4`, `dtbo_idx=1`). Two previously open questions
are now closed: `fastboot boot` executes supplied images on this device, and AVB
is not enforced on that path.

Consequently the **no-write RAM-boot control is validated** and no further
Control A run is needed. The remaining question for the DTBO hypothesis is the
Variant B variant, which was subsequently **built and verified offline** and for
which **one boot was explicitly authorized by the owner (2026-11-20, single
attempt)** — outside the Control A authorization.

Variant B is (image `4aa91cd6…`, exactly one byte different from Control A, DTBO
application revalidated; runbook:
[phase2-variant-b-runbook.md](phase2-variant-b-runbook.md)).
Because its cmdline is identical to Control A's, the observation scripts require
a **new session boot time** before any token can be attributed to the new image;
the decision table is self-tested offline (7/7).

The header v2 `id` field was investigated as a possible confound: the stock image
does **not** follow the AOSP SHA-1 algorithm (stored `d8beceae…` vs computed
`a658d0aa…`; the AOSP formula was validated on a LineageOS-built control image,
which matches exactly), and no probed vendor construction reproduces it. The field
is therefore vendor/stale; the stock image boots with it anyway, so the AOSP digest
is not enforced. Recomputation was **not** applied (it would be a blind change with
no evidence and would differ from the value the ABL already accepted for Control
A). Variant B keeps the identical `id`; details:
[phase2-variant-b-id-investigation.md](phase2-variant-b-id-investigation.md). One
consequence is now explicit in the classification: a Variant B failure does not
exclude an ABL integrity check of unknown/vendor semantics.

## 3. Variant B: offline validation result and its evidentiary weight

Offline validation report:
[`docs/evidence/2026-11-20-phase2-control-a/validate-variant-b.json`](evidence/2026-11-20-phase2-control-a/validate-variant-b.json).

What was proven offline (deterministic, reproducible):

1. The stock DTB container and FDT #4 are structurally sound; after the proposed
   rename the container is **still structurally sound** (20 FDTs, all totalsizes
   and offsets unchanged, `__symbols__` still 1 626 entries), and the **only byte
   difference in the whole container is 1 byte** (the last character of the
   `CPU0` label string).
2. The renamed string is referenced by **exactly one** property
   (`/__symbols__/CPU0`) and by **no** inline node name — no unrelated FDT
   property depends on it.
3. The stock DTBO entry 1 applies **successfully** to the original FDT #4 under
   the libfdt algorithm: 237/237 labels resolved, 714/714 fixup entries patched,
   132/132 fragments applied, merged tree 3 420 → 4 218 nodes.
4. Against the modified FDT #4 the same overlay fails at the
   `overlay_fixup_phandles` stage with `FDT_ERR_NOTFOUND`:
   `label 'CPU0': base /__symbols__ has no such symbol` (236/237 labels still
   resolve; all 10 DTBO entries reference the label).

**How a future hardware failure of Variant B must be read (binding).**

A Variant B failure on hardware is **strong supporting evidence** for the
overlay-gating mechanism. It is **not** automatic proof of an exclusive root
cause, because a failure is also consistent with:

- the ABL rejecting any modified DTB container for its own reasons (integrity or
  signature check independent of overlay application);
- the modified `__symbols__` tripping a bootloader sanity check that has nothing
  to do with label resolution;
- the observation state (USB/timing/device) rather than the image;
- the overlay being applied **after** a different, earlier rejection that our
  previous images also hit.

Confidence in the mechanism requires the combination of:
(a) Control A proving cmdline execution (i.e. the channel works and images are
executed); (b) Variant B failing reproducibly with the expected signature; and
(c) that failure disappearing when the overlay is neutralised (or when the label
is restored) — the last step is a write-dependent experiment and needs its own
authorization.

## 4. Anticipated future decision: DTBO write (NOT requested now)

If Control A proves execution and Variant B fails as predicted, the no-write RAM
path is effectively blocked by the stock DTBO and the next step would require an
owner decision. It is documented here in advance, with a corrected risk analysis:
**recovery is not guaranteed and is not a single command.**

**Status: that precondition is now met (2026-11-20).** Control A proved execution
(O1); Variant B did not reach Android in the observed session (B3 — INCONCLUSIVE;
manual recovery by the owner, not an autonomous fallback; screen evidence does not
identify the mechanism). The DTBO write decision is therefore *on the table*, but
it is **not requested, not recommended yet, and not authorized**: the evidence for
the overlay gate is weak-to-supporting only (single inconclusive run, other ABL
checks not excluded), and an offline no-write feasibility assessment is the
requested next step —
see [phase2-variant-b-result.md](phase2-variant-b-result.md) §6 and
[phase2-no-write-bypass-analysis.md](phase2-no-write-bypass-analysis.md).

### What the write would be

The upstream-documented action for this board family is `fastboot erase dtbo`
(their slot `a`; this unit is on slot `b`, so the analogous target must be
confirmed on the day). Alternatives (flash a minimal/empty DT table instead of
erasing) are also writes and carry the same class of risk.

### What it would affect

- `dtbo` is **not** user data; `userdata` and personal files are untouched.
- The stock overlay is what gives Android its board-specific device tree on the
  current slot. With it erased, **normal Android boot on that slot is expected to
  fail or degrade** until the overlay is restored.
- Phase 0 captured the byte-exact partition images, so the intended restore
  source exists: `dtbo_b` `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75`
  (`artifacts/device/2026-11-20-slot-b/dtbo_b.img`), with the LineageOS 24 kit
  `dtbo.img` `22d4c42a08cb56c5a48bece8548f7654636d71a485111dd0d64e00e809c1ada9`
  as a spare (identical overlay payload).

### Why recovery is not guaranteed and not one command

1. **The write itself can fail.** Phase 2 already observed a spontaneous USB
   transport failure during a plain `fastboot boot` transfer
   (`Too many links`), so a `fastboot flash` can also fail mid-transfer; a partial
   `dtbo` write is itself a state that must be re-flashed successfully.
2. **The phone must still be able to enter fastboot mode** after the change. If
   the ABL refuses to boot with an erased DTBO in a way that also blocks fastboot
   entry, only physical/EDL servicing remains, which is not guaranteed to be
   available.
3. **The target partition naming must be confirmed on the day.** This ABL does
   not answer `has-slot:dtbo`, so the exact `fastboot flash dtbo …` target and
   slot association have to be re-checked before writing.
4. **A successful restore is only proven by Android booting again.** The
   byte-exact dump is the planned recovery source, but if the first re-flash
   fails or the image is rejected, the fallback is the multi-step LineageOS 24
   kit route (`boot.img` + `dtbo.img` + `vbmeta.img`, then recovery/sideload),
   and only after that EDL/QDL servicing as a last resort — itself not
   guaranteed.
5. **Verification state must be re-checked.** `vbmeta_b` carries an AVB hash
   descriptor for `dtbo` (Phase 0). Restoring the byte-exact image restores that
   input, but before and after the write the boot state
   (`verifiedbootstate`, `secure`, `unlocked`) must be recorded, and the
   `dtbo`/`vbmeta` digests re-read where possible.

### What an authorization would have to be

A separate, explicit owner authorization for **one named command with its exact
target and hashes**, plus: owner present, battery ≥ 95 %, stable direct USB,
digests re-verified immediately before the write, slot confirmed, recovery
commands written down, and the acceptance that Android may be unbootable until
the restore succeeds.

### The no-write alternative (unchanged)

An overlay-compatible mainline DTB (synthetic `__symbols__` mapping the 237
required labels to mainline phandles) is the only remaining no-write route. Its
feasibility is unknown and probably poor: even if `fdt_overlay_apply` succeeds,
the merged vendor nodes land in a mainline tree with different structure. This is
offline research, not a test image, and is only worth starting if the write route
is declined.

## 5. What will not be done

- No boot of any image without separate explicit owner authorization for that
  exact hash (Control A and Variant B were each authorized individually).
- No new image variants: Variant B is built and offline-verified (23/23); no
  Variant C, no corrected image.
- No `erase`, `flash`, `set_active`, `oem` or `vbmeta` command without a separate
  authorization naming the exact command, target and hash.
- No repeated run without new independent instrumentation and a new decision.
- No claim of kernel execution or cmdline execution without the property / screen
  evidence defined above.

## 6. Status

Phone on Android, slot `_b`, build `6837089661`, battery 100 %, ADB reachable,
no fastboot device, `sys.boot_completed=1`, fresh session `btime` 18:57:56 with
`ro.boot.diagtest` **empty** (the flashed slot booted after Variant B aborted).
Nothing outstanding to restore; no partition write was issued at any point.
Control A: complete and positive (O1 OBSERVED). Variant B: executed once —
**B3 INCONCLUSIVE**; manual recovery by the owner; supporting at most, mechanism
not identified. Hardware experimentation is **stopped**; the requested next step is
**offline no-write feasibility assessment** only, and any hardware step needs a new
explicit owner decision.
