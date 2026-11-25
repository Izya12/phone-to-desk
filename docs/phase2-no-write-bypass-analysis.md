# Phase 2 — offline feasibility: can stock-DTBO interference be bypassed without writing partitions?

Date: 2026-11-20. **Offline analysis only.** No boot, no flash/erase, no slot change,
no DTBO modification, no new boot image was produced or attempted. This document
answers the decision question; it is not a test plan and authorizes nothing.

Evidence index: [overlay-compat analysis](evidence/2026-11-20-phase2-forensics/overlay-compat.json) ·
label intersection [`label-intersection.json`](evidence/2026-11-20-phase2-bypass/label-intersection.json) ·
fragment targets [`overlay-target-labels.json`](evidence/2026-11-20-phase2-bypass/overlay-target-labels.json) ·
image inventory `images.json` · [Variant B result](phase2-variant-b-result.md) ·
[next decision](phase2-next-decision.md).

## 1. Scope, method and limitations

Question: is there a way to boot mainline Linux on this GM1901 **without** writing
`boot`/`dtbo`/`vbmeta` or changing slots, given that the ABL applies the stock DTBO
overlay and that overlay cannot resolve against a mainline DTB?

Method: evidence review (phase-0/1/2 artifacts), offline FDT/DTBO analysis with
`tools/overlay_compat.py` / `tools/fdt_overlay_sim.py`, and label-level comparison
against upstream `sm8150.dtsi`. No device access.

Limitations, stated up front:
- The ABL is proprietary; its behaviour is inferred from five kinds of observation
  (stock boots, Control A, mainline attempts, Variant B, fastboot replies).
- Web search was unavailable during this analysis (API error) and the
  postmarketOS wiki redirected cross-origin (not followed), so upstream evidence
  here is limited to what the project had already recorded.
- There is no ABL log, no serial console, and only one inconclusive Variant B run.

## 2. What the ABL supports (arrangements supported by evidence)

| Arrangement | Evidence | Status |
|---|---|---|
| header v2 + **stock 20-FDT container** (`dtb_size` 10 134 168) | Control A booted Android; `dtb_idx=4`, `dtbo_idx=1` | **works** (overlay applies) |
| header v2 + **single mainline FDT** (98 028 B, with `qcom,board-id`/`qcom,msm-id` added by the port patch) | runs 3–8: `Sending … OKAY` / `Booting OKAY`, fastboot interface stays 40–120 s, no Android | **accepted by fastboot protocol, never reaches Android** |
| header **v0** + mainline kernel/ramdisk, no DTB section | run 1: `Sending (18200 KB) OKAY` / `Booting OKAY`, fastboot stayed | accepted; no Android; no evidence about the DTB/overlay path |
| header v1 | never attempted | unknown |
| header v3/v4 (`vendor_boot`) | no `vendor_boot` partition or boot v3+ evidence in the phase-0 inventory; ABL is from the Android-10-era vendor image | **not supported by evidence** |

Key structural facts:

- The ABL selects the base FDT by matching `qcom,board-id`/`qcom,msm-id`
  (stock container: 20 candidates, selected index 4). The mainline board DTB in
  this workspace **already carries those properties**, so a mainline-based FDT can
  be selected.
- The ABL applies DTBO entry 1 in the `fastboot boot` path: Control A's fresh
  Android session reported `ro.boot.dtbo_idx=1` and the same image's cmdline
  reached Android. The overlay's 237 labels all resolve against the stock base
  (1 626 `/__symbols__` entries) and **none** against the mainline base (0 entries),
  so with a mainline base the overlay application must fail at
  `overlay_fixup_phandles` (`FDT_ERR_NOTFOUND`).
- Consequently the only "overlay-free" arrangements are ones where the supplied
  base is **stock-compatible** (overlay applies) or where the supplied base
  **satisfies the overlay by construction** (synthetic symbols).

## 3. Can a RAM-only chain bypass or neutralize the overlay requirement?

- **Bypass:** no evidence of any ABL switch, cmdline token, fastboot command or
  image field that makes the ABL skip DTBO application. The overlay is applied
  before the kernel starts; the kernel cannot influence it. `fastboot oem`
  commands are undocumented on this unit and are not safe to probe.
- **Neutralize:** the only lever available from a RAM image is the **base FDT**
  itself. Two ways exist:
  1. ship a **stock-compatible base** (the stock 20-FDT container) so the stock
     overlay applies cleanly — but then the kernel receives the **downstream**
     device tree;
  2. ship a **mainline base augmented with synthetic `/__symbols__` + anchor
     nodes** so the overlay applies cleanly — the kernel then receives the
     mainline tree plus inert vendor subtrees.
- A third theoretical lever — a boot-image field that makes the ABL skip the
  overlay — is **not supported by any evidence** and would be guesswork.

## 4. Minimal compatible DTB/overlay strategy — quantitative feasibility

Offline numbers for the stock DTBO entry 1 (the one the ABL applies, `dtbo_idx=1`):

| Metric | Value |
|---|---|
| fixup labels required | **237** |
| fixup entries | 714 |
| labels used as fragment targets | 50 (132 fragments) |
| labels that exist in upstream `sm8150.dtsi` | **6** — `mdss_dsi0`, `mdss_dsi1`, `pcie0`, `sdhc_2`, `soc`, `tlmm` |
| labels with **no** upstream equivalent | **231** |

Implication: a "minimal compatible base" cannot be a plain mainline DTB. To make
the stock overlay apply, the base needs an `/__symbols__` node mapping **all 237**
labels to nodes **that exist and carry phandles**. 231 labels have no upstream
counterpart, so they must map to **synthetic anchor nodes** added to the mainline
tree.

Why that can be made mechanically safe: if *every* label (including the 6 upstream
matches) maps to a synthetic anchor, then all 132 fragments and all 714 phandle
patches land in anchor subtrees. The mainline nodes are not modified, and the
merged tree is "mainline tree + inert vendor subtrees + 237 anchors". The kernel
ignores nodes whose `compatible` it does not match, so the added content should be
inert.

Remaining unknowns/risks of this construction:

- it requires **building a new DTB** (add `__symbols__`, 237 nodes with phandles,
  keep `qcom,board-id`/`msm-id`); no `dtc` is available on this host and no such
  DTB exists yet;
- it presupposes the **unconfirmed** Variant B mechanism (ABL aborting *because*
  overlay application fails); if the ABL rejects modified DTB containers for some
  other reason, this construction fails for that reason instead;
- DTB size/structure beyond the tested single-FDT mainline case is unvalidated;
- even if it works, it is a new speculative construction — it would need its own
  authorization and a single, instrumented boot test.

The alternative "stock-DTB carrier" already exists as a built artifact:
`oneplus7-gm1901-test-ram-v6hdr-stockdtb.img` (28 676 096 B, mainline kernel +
stock 20-FDT container, DTB sha256 `f3afd969…`). Its overlay applies exactly like
Control A, but the mainline kernel would receive the **downstream** tree, which is
very unlikely to drive mainline display/USB. It is a kernel-vs-vendor-DTB test, not
an overlay bypass, and it has never been booted.

## 5. Do bootloader source, upstream port code or existing device ports provide a proven alternative?

- **Bootloader (ABL) source:** not available (Qualcomm proprietary). No public
  source for this device's ABL; its overlay-failure behaviour cannot be inspected.
- **Upstream port code:** the project already recorded the working kernel port —
  pmaports `linux-postmarketos-qcom-sm8150` 7.0.0-r3, source tag `v7.0.0-sm8150`
  (commit `8e126dbc…`), kernel fork `gitlab.postmarketos.org/soc/qualcomm-sm8150/linux`
  ([phase1-build.md](phase1-build.md)). The port's board DTB is the 98 028 B
  `sm8150-oneplus-guacamoleb.dtb` used in the failed runs; it carries
  `qcom,board-id`.
- **Existing ports' installation practice:** the project's phase-0/1 records
  capture the upstream-documented DTBO step for this board family (the overlay has
  to be neutralised — e.g. `fastboot erase dtbo`, or the stock DTBO replaced). No
  local record shows a **no-write** installation path that boots mainline Linux.
  New web verification was not possible this turn (search API unavailable; wiki
  redirect not followed), so this is an explicit evidence limit, not a negative
  proof.

Conclusion for item 4: **no proven no-write alternative is documented**; the
proven path in the project's own records is a DTBO-positive action (write/erase).

## 6. If no safe no-write path exists: prerequisites, risks and limits of a future DTBO modification

(For the record only; **not authorized and not recommended now**.)

Prerequisites: owner authorization naming the exact command/target/hash; owner
present; battery ≥ 95 % with stable direct USB; byte-exact restore images verified
on disk (`dtbo_b` `9ddc90cf…`); confirmed slot/partition naming (`has-slot:dtbo` is
not answered by this ABL); immediate pre-write digest re-verification; written
recovery plan; acceptance that Android on that slot is degraded until restore.

Risks: the write/erase itself can fail mid-transfer (Phase 2 already observed a
spontaneous `Too many links` USB failure during a plain `fastboot boot`); fastboot
entry may be unavailable afterwards; vbmeta/boot verification state interplay
(`vbmeta_b` carries a `dtbo` descriptor); restore success is only proven by Android
booting again; recovery is multi-step and **not guaranteed** (documented in
[phase2-control-a-runbook.md](phase2-control-a-runbook.md) §6 and
[phase2-next-decision.md](phase2-next-decision.md) §4).

## 7. Is partition modification genuinely necessary?

**For a reliable, upstream-aligned route: yes, on current evidence.** There is no
demonstrated no-write path; the two candidate constructions are speculative
(the stock-DTB carrier has an unlikely kernel side; the synthetic-symbol hybrid has
never been built or validated and rests on the unconfirmed abort mechanism).

**But "necessary" is not "authorized" or "next".** The safest next decision remains
offline work or no action: the DTBO write is a destructive, non-guaranteed step and
its expected benefit (one confirmation of the overlay hypothesis) does not justify
its risk on the current evidence base. If the owner ever wants a no-write test, the
**least-invasive** candidate is the synthetic-symbol hybrid built and validated
entirely offline first (simulation only, no boot), and only then — with a separate
explicit authorization — a single instrumented non-destructive boot.

## 8. Recommendation

1. **Do not modify partitions now.** No destructive procedure is authorized or
   recommended.
2. Treat the DTBO hypothesis as the leading explanation but **not confirmed**;
   Variant B stayed inconclusive after the evidence corrections.
3. If hardware work resumes, the order of safety is:
   (a) offline build + simulation of the synthetic-symbol hybrid DTB (no device);
   (b) one authorized, instrumented no-write boot of that hybrid;
   (c) only if that fails and the owner accepts the risk — the DTBO
   erase/flash route with its dedicated risk/rollback review.
4. No new speculative boot-image iteration loop: each step above needs its own
   authorization and its own falsifiable criterion.
