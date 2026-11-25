# Phase 2 — root-cause analysis: why no mainline image reached the kernel

Date: 2026-11-20. Board: OnePlus 7 **GM1901** (`guacamoleb`), serial `37d5a1f7`.
Status: hardware iteration **stopped**; this is the evidence review required by
the project's anti-loop policy (2 failed experiments → evidence-based review; 8
attempts were made in total).

Companion documents:
[experiment matrix](phase2-experiment-matrix.md) ·
[next decision](phase2-next-decision.md).

## 0. Bottom line

**Leading diagnosis (INFERRED, high confidence).** The gate is the **intact stock
DTBO**. The ABL applies the stock overlay entry 1 to the device tree of whatever
boot image it boots; the mainline device tree cannot accept that overlay at all
(it has no `__symbols__` node), so the boot is aborted **before** the kernel is
handed off. The upstream port for the same board family states the same
requirement explicitly: the stock ABL boots its mainline image *"only after
`dtbo` is erased"* (UPSTREAM).

**What is missing to close the case.** There is still no direct, on-device proof
that the `fastboot boot` (RAM) path applies the DTBO overlay — only that the
normal flash-boot path does (`androidboot.dtbo_idx=1`). One no-write experiment
can close that gap (see [next decision](phase2-next-decision.md)).

**What must not be claimed.** No mainline kernel is proven to have executed in
any of the eight attempts. `Booting OKAY`, USB disappearance and Android coming
back are not execution evidence.

## 1. Method and evidence base

Facts were re-derived offline from the captured artifacts, not taken from earlier
narrative text:

| Source | What it gives |
|---|---|
| `tools/phase2_forensics.py` | boot header fields, section hashes, cmdline, AVB footer, embedded kernel config, byte-level deltas |
| `tools/overlay_compat.py` | `__symbols__` / `__fixups__` resolution of the selected DTBO entry against the stock and mainline device trees |
| `artifacts/device/2026-11-20-slot-b/` | byte-exact dumps of `boot_a/b`, `dtbo_a/b`, `vbmeta_a/b` (Phase 0) |
| `artifacts/pmos/2026-11-20-diag/` | every Phase 2 candidate image and the discriminator |
| `usbone-run-1 … usbone-run-8/` | fastboot transcripts, polling logs, the one screen photo |
| live device (read-only) | boot history, uptime, boot reason, `/proc/cmdline` permission |

Output: [`docs/evidence/2026-11-20-phase2-forensics/`](evidence/2026-11-20-phase2-forensics/).

Evidence labels: **OBSERVED** (this unit, timestamped), **UPSTREAM** (port
author, same board family), **INFERRED** (basis stated), **UNVERIFIED**,
**WITHDRAWN**.

## 2. Facts about the boot chain (all OBSERVED or UPSTREAM)

F1. **The stock boot image is header v2 with a 10 134 168-byte DTB container of
20 FDT variants.** Every variant declares `qcom,msm-id <339 0x20000>` or
`<361 0x20000>` for SM8150/SM8150P v1/v2, `qcom,board-id <8 0>`, plus the
OnePlus keys `oplus,dtsi_no` (18821/18857/18865/19801/19863) and
`oplus,pcb_range <0 55>`.

F2. **The DTB container is a symbol-carrying tree.** Base FDT #4 (the one this
unit uses, `androidboot.dtb_idx=4`) contains a `__symbols__` node with
**1 626 labels** and 3 420 nodes.

F3. **The stock overlay is label-based.** `dtbo_b.img` holds 10 overlays; entry 1
(`oplus,dtsi_no 18857`, `oplus,pcb_range 12–55`) matches this unit and is the one
the ABL reports as applied (`androidboot.dtbo_idx=1`). Entry 1 contains **132
top-level `fragment@N` nodes** (the other 61 nodes named `fragment@N` live under
`/__local_fixups__` and mirror the tree), **237 `__fixups__` labels** and **714
fixup entries** of the libfdt form `"<path>:<property>:<offset>"`; there are **0**
`target-path` fragments. It can therefore only be merged by resolving each label
through the base tree's `/__symbols__` node.

F4. **All 237 overlay labels resolve against the stock base; none resolve
against the mainline tree.** Base FDT #4's `/__symbols__` maps **1 626 labels to
node paths**; all 1 626 paths exist and every target node carries a phandle, so
all 237 labels resolve and all 714 fixup entries can be patched. The mainline
`sm8150-oneplus-guacamoleb.dtb` (98 028 B, 856 nodes) has **no `/__symbols__`
node at all** (0 labels), and its node layout differs completely
(`/soc@0/usb@a6f8800/…` vs the vendor `/soc/ssusb@a600000/…`). Label-based overlay
application onto it must fail deterministically
(`overlay_fixup_phandles` → `FDT_ERR_NOTFOUND`); a path-based merge has no
targets either.

F5. **The mainline DTB carries the keys the port documents as sufficient**:
`qcom,msm-id <339 0x20000>`, `qcom,board-id <0 0>`, `compatible
oneplus,guacamoleb / oneplus,oneplus7 / qcom,sm8150`. It does **not** carry the
OnePlus keys from F1 (`oplus,dtsi_no`, `oplus,pcb_range`, `qcom,msm-name`).

F6. **UPSTREAM: the same board family boots mainline Linux only after the DTBO
is erased.** The port README states the stock ABL boots its DTB only with
`qcom,msm-id <339 0x20000>` and `qcom,board-id <0 0>` **and only after `dtbo` is
erased**; its install outline is `fastboot erase dtbo_a`, then flash rootfs to
`userdata` and the boot image to `boot_a`.

F7. **The upstream-correct packaging is the v0 + appended-DTB layout**, which is
exactly candidate A0 (`oneplus7-gm1901-test-ram.img`) and the Phase 1 pmOS
`boot.img` (`148b90de…`, kernel `Image.gz` 16 998 250 B + appended DTB). The
kernel package is the same `linux-postmarketos-qcom-sm8150` 7.0.0-r3 the author
uses.

F8. **The observation channels exist in the image, and were never used.**
`CONFIG_USB_DWC3=y`, `CONFIG_USB_GADGET=y`, `CONFIG_USB_CONFIGFS=y`,
`CONFIG_USB_CONFIGFS_RNDIS=y`; the mainline DTB has `/soc@0/usb@a6f8800`
`status = "okay"` with its HS and USB3-DP PHYs enabled; and it declares
`/chosen/stdout-path = "display0"` → `simple-framebuffer@9c000000` (1080×2340)
with `CONFIG_FRAMEBUFFER_CONSOLE=y`. A kernel that reached driver init would
have produced a USB gadget **and** console text on the phone screen.

F9. **The device is healthy and on Android.** Current session booted 16:52:18,
slot `_b`, build `6837089661`, battery 100 %, ADB working, `bootreason=bootloader`.

## 3. Competing hypotheses

### H1 — ABL rejects the mainline DTB or its selection metadata

- **Claim:** the ABL cannot select/validate the mainline DTB because the
  selection keys are wrong (board-id, OEM project keys, container shape).
- **Supporting:** every mainline attempt failed; the mainline DTB lacks the
  OnePlus keys present in all 20 stock variants (F1, F5); the ABL demonstrably
  uses `oplus,dtsi_no`/`oplus,pcb_range` to pick overlay entry 1 (F3).
- **Contradicting:** UPSTREAM (F6) — the ABL accepts *this same DTB*, with
  `board-id <0 0>` and no OEM keys, when the DTBO is erased. If the OEM keys were
  required, upstream could not boot at all. Also, v0 (A0) has **no DTB section for
  the ABL to select at all** and still failed, which a selection-metadata
  explanation cannot cover. The earlier board-id patch (`<0 0>` → `<8 0>`) was
  in fact *away* from the upstream-documented value and changed nothing.
- **Assessment:** **weak as a primary cause; contradicted by upstream.** It may
  still be a secondary constraint for selection *of the mainline DTB*, but it
  cannot explain why v0 failed.
- **Minimum decisive experiment:** none worth a separate boot; it is subsumed by
  H2 — if the DTBO is neutralised and a mainline image still fails, H1 becomes
  the leading candidate again.

### H2 — the intact stock DTBO is incompatible with the mainline DTB

- **Claim:** the ABL applies the dtbo partition's overlay to the boot image's
  device tree before hand-off; with the stock overlay that application fails on
  the mainline tree, so the boot never reaches the kernel.
- **Supporting:** (a) UPSTREAM states the erase requirement explicitly (F6);
  (b) F3+F4: the overlay is purely label-based and the mainline tree has zero of
  the 237 required labels — the overlay cannot be applied, not even partially;
  (c) the ABL applies overlay entry 1 in its normal boot path (F3, `dtbo_idx=1`);
  (d) the *upstream-correct* packaging (F7, v0) also fails here, so packaging is
  not what distinguishes success from failure; in every failing image the common
  factor is a mainline device tree the stock overlay cannot be applied to (and,
  for v0, no ABL-visible base tree at all), while both booting images carry the
  stock symbol-carrying tree; (e) stock-content images (C0, C2) reached Android
  while every mainline image did not; (f) **Control A (OBSERVED 2026-11-20)**
  shows the RAM-boot path reports `ro.boot.dtb_idx=4` and `ro.boot.dtbo_idx=1`
  for the supplied stock-DTB image, i.e. the ABL runs the same device-tree and
  overlay step as for a flashed boot. It does not yet show what happens when that
  overlay cannot be applied.
- **Contradicting:** (a) it was **not proven** that the `fastboot boot` RAM path
  applies the DTBO overlay — the `dtbo_idx` evidence came from a normal
  flash-boot. Control A has since shown that the RAM path *does* run the ABL's
  device-tree step (`dtb_idx=4`, `dtbo_idx=1` for the supplied stock-DTB image),
  but not what happens when that overlay cannot apply; (b) H2 predicts identical
  behaviour for A3 (v4) and A4 (v5), which differ only in 47 bytes of `compatible`
  ordering — yet v4 kept fastboot alive for 120 s while v5 lost USB at 48–70 s;
  H2 does not explain that difference (see H5: it is more likely an observation
  artefact than image-caused); (c) if overlay application aborts the boot cleanly,
  the ABL should return to fastboot — which is what run-1, run-2 (step 2), run-3
  and run-5 show, but not run-6.
- **Assessment:** **leading hypothesis, high confidence**, with one unproven link
  (that an *inapplicable* overlay is what aborts the RAM boot).
- **Remaining decisive experiment:** Variant B — the **no-write** discriminator
  that repacks the stock `boot_b` byte-for-byte and renames exactly one
  same-length label in the `__symbols__` node that DTBO entry 1 requires. The
  control half is **done**: Control A proved that a supplied image executes and
  that its cmdline is imported (`ro.boot.diagtest=1`, OBSERVED). What remains is
  the variant half, which is offline-validated but **not authorized for boot**.
  Full design: [next decision](phase2-next-decision.md).
- **Evidentiary weight of that test:** a variant failure would be **strong
  supporting evidence**, not proof of an exclusive root cause. It is also
  consistent with the ABL rejecting any modified DTB container, with a
  bootloader integrity check unrelated to label resolution, with the observation
  state (USB/timing), or with a different earlier rejection. Conclusiveness needs
  (a) the control proving execution, (b) a reproducible failure signature, and
  (c) the failure disappearing when the overlay is neutralised (a write-dependent
  step). Offline validation of the variant's structural integrity and of its
  specific expected failure:
  [`validate-variant-b.json`](evidence/2026-11-20-phase2-control-a/validate-variant-b.json).

### H3 — the kernel starts but crashes before USB initialisation

- **Claim:** the ABL hands off, the mainline kernel dies early (clocks, SMMU,
  remoteproc, early iommu/display), so no USB and no logs appear.
- **Supporting:** USB absence is consistent with an early crash; a 7.0.0 mainline
  kernel on sm8150 has many early dependencies; v5's delayed USB loss could be
  read as crash-then-reset.
- **Contradicting:** (a) the design provides a framebuffer console (F8) — an
  early kernel would paint text on the screen, and **no screen observation
  exists** after run-1 (the `usbone-run-6` "photo" is a byte-identical copy of the run-1
  photo); (b) the stock control produced the hand-off signature (fastboot gone)
  within ≤10 s, while mainline runs kept a live fastboot interface for 75–120 s
  — the hand-off never happened; (c) `panic=10` plus a hand-off would normally
  produce a reboot loop or a fast return to Android, which was not observed
  within the polling windows (Android returned 2–3 min later only via
  unrecorded recovery); (d) the hypothesis is **untestable without hand-off**:
  it presupposes what the evidence does not show.
- **Assessment:** **UNTESTED, not supported.** It cannot be ranked above H2
  because the precondition (hand-off) is unverified.
- **Minimum decisive experiment:** first prove hand-off; then photograph the
  screen during the attempt. Do not spend a boot on H3 before H2 is resolved.

### H4 — boot-image packaging or load addresses are incompatible

- **Claim:** header version, section layout, addresses, AVB/original-size or the
  compressed kernel are wrong for this ABL.
- **Supporting:** A0 is header v0 with `second_addr 0xf00000` (unlike stock v2);
  every mainline image is unsigned (no AVB footer); all mainline kernels are
  gzip `Image.gz`, whereas the two on-device booting images use a OnePlus
  `UNCOMPRESSED_IMG` wrapper (22.2) or a raw arm64 `Image` (LineageOS 24).
- **Contradicting:** (a) A1–A4 match stock **exactly** on header version 2,
  header size 1660, page 4096, kernel `0x8000`, ramdisk `0x1000000`, tags `0x100`,
  second `0x0`, dtb `0x1f00000`, `os_version 15.0.0 (2025-04)` — and still failed;
  (b) the `os_version`/rollback variable was isolated in A2 and changed nothing;
  (c) **UPSTREAM (F6/F7): the port boots the same gzip-Kernel + v0 + append-DTB
  packaging on the same ABL family** once the DTBO is erased — so neither v0 nor
  gzip is inherently rejected. This is the strongest available counter-evidence.
- **Assessment:** **largely excluded as the primary cause.** Retained only as a
  fallback if a DTBO-neutralised image still fails.
- **Minimum decisive experiment:** after H2 is neutralised (erase or overlay
  bypass), boot A0 again; it is the upstream-proven packaging.

### H5 — USB enumeration failure creates misleading observations

- **Claim:** the host-side USB record, not the phone's boot state, produced the
  confusing results; the failing images may have progressed further than the
  logs suggest, or vice versa.
- **Supporting:** (a) the polling scripts were ad-hoc, changed format between
  runs, and are not archived — `pnp=[]` means "no match for that run's filter",
  not "no USB device at all"; (b) the run-6 screen file is a duplicate, so the
  screen state of every run after run-1 is unknown; (c) a host can keep showing
  an enumerated USB device after the device stops servicing it, so "fastboot
  still listed" is not by itself proof that the ABL is still in fastboot mode;
  (d) v5's USB loss is not reproducible in timing (run-6 at ~70 s, run-7 at ~48 s)
  and has no mechanism from its only changed variable.
- **Contradicting:** (a) run-1 has a genuine photo showing the **Fastboot Mode**
  screen chosen with a live fastboot interface — the ABL really was still in
  fastboot there; (b) the kernel and DTS are configured for both USB gadget and
  framebuffer console (F8), so a booting kernel would very likely have produced
  *some* new observable; (c) in run-2 (step 2), run-3 and run-5 the fastboot interface remained for
  75–120 s — exactly what a rejected image looks like, not what a hand-off looks
  like.
- **Assessment:** **partly true as a measurement-validity problem** (it invalidates
  the v5 "hand-off" reading and mandates better instrumentation), **but it
  does not rescue progress**: it offers no positive evidence of execution.
- **Minimum decisive experiment:** the same no-write discriminator, run with
  all USB-bus devices on the host (no VID filter), a screen photo series, and a
  property-visible instrumentation token.

## 4. Cross-cutting analysis: why the earlier conclusions were invalid

### 4.1 `Booting OKAY` / USB loss / Android return ≠ execution

- `Booting OKAY` is the fastboot protocol's acknowledgement of the downloaded
  image; it is answered **before** any content interpretation can be observed. It
  was identical for stock, discriminator and every failing mainline image.
- The fastboot USB interface is an **ABL-side** endpoint. Its disappearance means
  the ABL stopped servicing it (hand-off, reset, or a USB fault) — three very
  different causes, all host-side indistinguishable.
- "Android came back" is compatible with **three** mechanisms: the supplied image
  executed (stock/discriminator), the ABL reset and booted the flashed slot, or a
  human restored the phone. Nothing in the record distinguishes them.

Therefore the only acceptable success criterion for Phase 2 is **kernel-side or
screen-side**, e.g. an RNDIS/USB gadget descriptor, a console frame on the
display, or a property imported from the *supplied* image's cmdline.

### 4.2 The v5 claim (WITHDRAWN)

Earlier text claimed *"ABL HANDOFF ACHIEVED — for the first time our image passed
the ABL (the `qcom,sm8150`-first `compatible` ordering was the discriminating
change)"* and *"the ABL gate is solved"*. This is withdrawn because:

1. **No execution evidence:** no gadget, no ADB, no screen observation, no logs.
2. **The only changed variable has no mechanism:** A4 (v5) differs from A3 (v4)
   by 47 bytes — only the *order* of the root `compatible` strings. ABL device
   tree selection uses `qcom,msm-id`, `qcom,board-id` and the OnePlus project
   keys; no ABL code path is known to consume `compatible` ordering. Saying it is
   "the discriminating change" is an assertion without a mechanism.
3. **UPSTREAM counter-evidence:** the port's DTB has the *same*
   oneplus-first `compatible` order and boots (with the DTBO erased). The order is
   not an ABL requirement.
4. **Not reproducible in a meaningful way:** the repeat (run-7) lost USB at ~48 s
   while the first v5 attempt (run-6) lost it at ~70 s. A deterministic code-path change does not produce
   that; a USB/human/environmental event does.
5. **The filed screen photo is not evidence:** `usbone-run-6/screen-photo-resent.png`
   is byte-identical (`be38dacf…`) to the run-1 `fail-fastboot-mode.png`, with a
   mtime of 16:08:51 — earlier than the run itself. It documents the run-1
   Fastboot Mode screen, not the v5 attempt.
6. **Recovery was unrecorded:** Android's boot history shows sessions starting at
   16:43:22 and 16:47:46, but no recovery command was logged for either run. The
   doc's own narrative says the owner was asked to check the screen and reboot —
   a physical intervention on the phone, which is itself a plausible cause of the
   USB disappearance.

Verdict: **v5 (run-6) = INCONCLUSIVE / FAILED; its repeat (run-7) = INCONCLUSIVE / FAILED (repeat
without new instrumentation, contrary to policy).**

### 4.3 The AVB claim (UNVERIFIED)

The discriminator (C2) was designed to prove that AVB is not enforced for
`fastboot boot`. Its result was reported as proof. It is not:

- the verification token was the **bare** `diagtest=1`, which Android never
  exposes as a property (`androidboot.diagtest=1` would have);
- `/proc/cmdline` is unreadable by `shell`;
- the check was executed on a **different Android session** (booted 16:47:46)
  than the discriminator session (16:27:46);
- the accompanying `fastboot boot` **never downloaded the image** (USB transport
  error `Too many links`), so that run produced no boot data at all;
- the observed outcome (fastboot gone at t+10 s, Android at t+20 s) is equally
  consistent with a reset/fallback boot of the flashed slot b.

Verdict (as of the original review): AVB enforcement on the `fastboot boot` path
was **UNKNOWN**; `secure: yes` with `verifiedbootstate=orange` says nothing about
what ABL does with a RAM-booted unsigned image.

**Resolved later the same day (OBSERVED, Control A):** the RAM path does **not**
enforce AVB — an unsigned repacked image (no AVB footer) executed, and its cmdline
appeared as `ro.boot.diagtest=1` on a fresh session. The discriminator failure
above remains a record of an invalid experiment, but the substantive question is
now answered positively. See [phase2-control-a-result.md](phase2-control-a-result.md).

### 4.4 The "single-variable discipline" was not actually maintained

Individually, A1→A4 are clean single-variable images (3 B, 1 B, 47 B deltas,
verified today). But each experiment **also** carried the inherited unknowns
(AVB signature absent, DTBO intact, DTB lacking `__symbols__`), so a negative
result could not be attributed to the variable under test. This is why eight
attempts produced no convergence: the design varied low-level DTB metadata while
the dominant factor (stock DTBO) was held constant and never tested.

## 5. Diagnosis

**D1 (INFERRED, high confidence).** With the stock DTBO intact, this ABL does not
hand off a mainline device tree; the boot aborts before the kernel. The overlay
is label-based (237 fixups) and the mainline tree provides none of the required
labels, so application cannot succeed; upstream documents that the same board
family boots mainline Linux only after erasing the DTBO; and the image whose
packaging the upstream port uses successfully (v0 + `Image.gz` + appended DTB)
also failed here with the DTBO intact.

**D2 (OBSERVED, certainty).** No mainline kernel execution has been demonstrated
on this unit. There is no kernel-side, screen-side or USB-gadget evidence in any
of the eight attempts; the single screen photo in evidence documents an ABL
"Fastboot Mode" screen from attempt 1 only.

**D3 (partly resolved, OBSERVED 2026-11-20).** Control A proved that this ABL
executes a supplied image and imports its cmdline (`ro.boot.diagtest=1` on a
fresh session), and that it runs its device-tree step on that image
(`ro.boot.dtb_idx=4`, `ro.boot.dtbo_idx=1`). Still unproven: whether an
**incompatible** DTB makes the overlay application fatal in the RAM path. That is
Variant B.

**D4 (INFERRED).** The earlier "progress" narrative (v5 passed ABL, compatible
ordering is the gate, AVB not enforced) is unsupported and has been withdrawn;
no further variant of the same kind should be produced.

## 6. Consequences for the plan

1. **No-write `fastboot boot` of a mainline image is, with high probability,
   blocked by the stock DTBO on this unit.** The plan's Phase 2 assumption
   ("temporary boot with the intact overlay remains UNTESTED") is now tested and
   negative.
2. The upstream procedure's `fastboot erase dtbo` is not a convenience — it is
   the documented ABL requirement, and our offline analysis explains why.
3. Therefore the project reaches a **decision point that requires owner
   authorization** before any further hardware boot attempt: either authorise a
   narrow DTBO write (with the documented restoration path), or authorise only
   no-write work (the overlay-application discriminator and/or an
   overlay-compatible DTB feasibility study).
4. The measurement system must be fixed before any more boots: property-visible
   instrumentation, full USB enumeration, and a screen photo series are
   preconditions, and the run must record its own recovery.
