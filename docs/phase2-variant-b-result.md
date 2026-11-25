# Phase 2 — Variant B result (corrected): B3 inconclusive, manual recovery, no autonomous fallback

Date: 2026-11-20. Board: OnePlus 7 GM1901 (`guacamoleb`), serial `37d5a1f7`.
Authorization: exactly **one** temporary `fastboot boot` of
`artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img`, SHA-256
`4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34`.
No flash, erase, slot change, DTBO modification, new variant or retry.

**Corrections applied after owner review (2026-11-20).** Two statements in the
first version of this document are withdrawn:

1. "The device recovered by itself / autonomous ABL fallback" — **withdrawn**.
   The owner **pressed Shutdown** after the phone became unavailable over USB and
   then **powered it on**; the later stock-Android boot is a **manual-recovery
   observation**, not evidence of an autonomous fallback.
2. "Photo 2 proves a distinct ABL abort and that the kernel never executed" —
   **withdrawn**. The small "… key to shutdown" text appears in the upper-left
   corner of **both** photos (including the Fastboot Mode photo), so it is a
   prompt present in both states, not a distinct abort marker.

## 1. Verdict

**Variant B did not reach Android in the observed session.** That is the one
image-execution fact of the run. Everything else about the device's transition is
**not established** by this evidence.

Runbook classification: **B3 — INCONCLUSIVE** (the silent interval was not
resolved by the available screen evidence). Manual recovery is recorded separately
as an OWNER-REPORTED event.

Per the binding rules: the run is **supporting evidence at most, not proof**, and
the mechanism (DTBO overlay application vs another ABL check) is **not identified**.

## 2. Evidence chain (corrected, with evidence classes)

| # | Time (+05) | Observation | Class |
|---|---|---|---|
| E1 | 18:53:31–18:53:32 | preflight PASS: image hash `4aa91cd6…` MATCH, stored `id` checked, build `6837089661`, slot `_b`, `ro.boot.diagtest=1`, btime 1795179256 (17:54:16), battery 100 % | OBSERVED (host) |
| E2 | 18:53:44 | pre-boot session captured; `adb reboot bootloader` | OBSERVED (host) |
| E3 | 18:53:51.2 | fastboot ready; `getvar`: slot `b`, battery 4332 mV, unlocked `yes`, secure `yes` | OBSERVED (host) |
| E4 | 18:53:51.23 → 18:53:53.26 | **one** `fastboot boot`: `Sending 'boot.img' (77044 KB) OKAY [1.901s]`, `Booting OKAY [0.081s]`, exit 0 | OBSERVED (host) |
| E5 | **18:53:53.261** | observation anchor (`Booting OKAY`) | OBSERVED (host) |
| E6 | 18:53:53.161 → 18:54:25.729 | ABL fastboot interface `18D1:D00D` enumerated; **removed at t+31.5 s** | OBSERVED (host, exact) |
| E7 | 18:54:26.761 | `FASTBOOT_GONE t+33.5 s`; no fastboot interface returned within the window | OBSERVED (host, exact) |
| E8 | 18:56:09.075 | observation window ends: no ADB, no fastboot, no phone USB device | OBSERVED (host, exact) |
| E9 | ~18:56:53 | phone re-enumerates as `USB\VID_22D9&PID_2768` ("Запоминающее устройство для USB") | OBSERVED (host, **estimated time**; poll start not logged) |
| E10 | — | **owner pressed Shutdown** (phone unavailable over USB), then **powered it on** | **OWNER-REPORTED**, timestamps not recorded |
| E11 | ~18:58:06 | ADB online (new session) | derived from device `uptime`/`btime` |
| E12 | 18:58:56 | fresh session: `sys.boot_completed=1`, build `6837089661`, slot `_b`, **`ro.boot.diagtest` empty**, `btime` 1795183076 = **18:57:56**, `bootreason=bootloader`, `verifiedbootstate=orange`, `dtb_idx=4`, `dtbo_idx=1`, battery 100 %; no fastboot | OBSERVED (host, exact at read) |
| E13 | — | photos: (1) OnePlus Fastboot Mode screen with "… key to shutdown" upper-left; (2) black screen with **the same** text upper-left | OWNER-REPORTED |

Raw evidence: `artifacts/phase2/variant-b-run/` — `boot-anchor.json`,
`boot-command.txt`, `timeline.txt`, `pnp-snapshots.txt`, `summary.txt`,
`session-identity.json`, `session-pre.txt`, `observer-console.txt`,
`android-after-recovery.txt`, `post-recovery-verification.txt`,
`recovery-watch.txt`, `recovery.txt`, `owner-intervention.txt`,
`photos/PHOTO-MANIFEST.md`, `result.json`.

## 3. Screen evidence: observable content vs interpretation (corrected)

**Observable only:** during the attempt the device displayed the **Fastboot Mode
UI**; later it displayed a **black screen**; the small "… key to shutdown" text is
present in the upper-left corner of **both** photos.

**Interpretation (limited):** the photos show that the device was in the bootloader
UI during the attempt and later had a screen state with the same prompt. They do
**not** distinguish an ABL abort from a display-off state, a firmware prompt, or a
kernel state without a framebuffer console. They carry no timestamps.

**Withdrawn:** "photo 2 is a distinct abort state" and "the Linux kernel never
executed". Neither is supported by the evidence.

## 4. Timeline consistency analysis (requested)

Facts:

- Last pre-shutdown host-visible USB device: `22D9:2768` at **~18:56:53** (estimate).
- Final kernel session `btime` = **18:57:56**; ADB online ≈ **18:58:06**.
  Derivation: at the ADB-online read `/proc/uptime` = 11.33 s; a later read at host
  epoch 1795183136 (= 18:58:56) showed uptime 59.42 s — both give a consistent
  kernel start of **18:57:56.58**. Device clock skew at read time was 0 s.
- So the `22D9:2768` enumeration at ~18:56:53 precedes the final kernel's `btime`
  by **≈63 s**.

Assessment:

- **A single continuous boot cannot explain the ordering**: USB enumeration
  normally follows kernel start, not precedes it by a minute.
- The sequence **is consistent** with a transient pre-shutdown state around
  ≈18:56:53 followed by the owner's manual shutdown + power-on, which produced the
  new kernel session at 18:57:56 that ADB observed.
- **But it is not proven.** The ≈18:56:53 timestamp is an estimate (poll start not
  logged, model/tool latency between polls unknown), the device mode behind
  `22D9:2768` is unidentified, the owner's action times were not recorded, and a
  host-log estimate error cannot be fully excluded.

**Preserved uncertainty:** whether any stock-Android boot occurred before the
owner's shutdown, and what `22D9:2768` was. An autonomous ABL fallback is
**neither established nor excluded** — it is simply not evidence we have.

## 5. Classification against the predefined B1–B6 criteria

| Criterion | Met? | Basis |
|---|---|---|
| **B1** no Android, fastboot persists ≥60 s | **no** | interface dropped at t+31.5 s |
| **B2** fastboot disappears, then a fastboot interface returns | **no** | no fastboot interface returned within the window |
| **B3** fastboot gone, no Android and no fastboot ≥120 s (silent interval; photo required) | **yes — INCONCLUSIVE** | window: fastboot gone 18:54:26, no Android/no fastboot through 18:56:09 and no fastboot later; photos do **not** resolve the state (same prompt in both) |
| **B4** Android returns in a fresh session with the token (refutes the gate) | **no** | token empty on the observed session |
| **B5** Android returns in a fresh session without the token — *as an ABL fallback* | **not claimed** | the observed stock-Android session was reached via the owner's **manual shutdown + power-on**, so B5's "ABL fell back" semantics are not demonstrated |
| **B6** no `Booting OKAY` (invalid run) | **no** | `Booting OKAY` printed; run valid |

## 6. What this run does and does not support

**Observed / supported:**

- The supplied Variant B image was accepted by the fastboot protocol and the ABL
  kept its fastboot interface for 33.5 s (Control A: 7.1 s) before the interface
  disappeared; no Android session from the supplied image was observed within the
  window; the later session — reached manually — was a fresh boot **without** the
  token, so the supplied image did not reach Android.
- Because Variant B differs from the **booted** Control A by exactly one DTB label
  byte, the observed difference in boot behaviour is attributable to that change
  with high likelihood on this single observation.

**Not supported:**

- That the ABL aborted during DTBO overlay application (the screen evidence does
  not show it).
- That the kernel never executed.
- That the ABL fell back autonomously to the flashed slot.
- Any specific mechanism: an ABL integrity check over the DTB container remains an
  alternative (the header `id` is vendor/stale and cannot be recomputed — see
  [phase2-variant-b-id-investigation.md](phase2-variant-b-id-investigation.md)).

**Confidence in the DTBO hypothesis:** unchanged from "leading hypothesis"
(offline evidence + Control A), with **weak additional support** from this run:
the single label byte visibly mattered, but the mechanism remains unidentified and
the run is inconclusive by the predefined criteria. No upgrade to "confirmed" is
justified.

## 7. Recovery (corrected)

Recovery was **manual and owner-performed**: the owner pressed **Shutdown** after
the phone became unavailable over USB, then **powered it on**. The host issued no
recovery command (`recover-android.ps1` → `already_recovered` after the fact).
Verification afterwards: build `6837089661`, slot `_b`, `sys.boot_completed=1`,
fresh `btime` 18:57:56, `ro.boot.diagtest` empty, `verifiedbootstate=orange`,
battery 100 %, no fastboot device. No partition was written.

## 8. Integrity

- One boot attempt only; no retry; no flash/erase/set_active/oem/vbmeta; DTBO
  untouched; no partition writes.
- The image hash and stored `id` were verified immediately before boot.
- No claim of kernel execution or cmdline execution is made for Variant B.
- Hardware experimentation is **stopped**; no destructive operation is authorized.

## 9. Next step

Offline feasibility assessment only (no hardware): can the stock-DTBO interference
be bypassed without writing partitions? See
[phase2-no-write-bypass-analysis.md](phase2-no-write-bypass-analysis.md).
