# Phase 2 — Control A result: **temporary-image cmdline execution OBSERVED**

Date: 2026-11-20. Board: OnePlus 7 GM1901 (`guacamoleb`), serial `37d5a1f7`.
Authorization: one temporary `fastboot boot` of
`artifacts/pmos/2026-11-20-diag/control-a-diagtest.img`
SHA-256 `4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5`, no
writes, no retries, no Variant B.

## 1. Verdict

**O1 — OBSERVED: the supplied image's kernel cmdline was executed and imported
by Android.** The decisive property `ro.boot.diagtest` reads **`1`** on an
Android session that did not exist before the boot command.

The RAM-boot control is therefore **validated**:

- the ABL executes an **unsigned, repacked** image supplied via `fastboot boot`
  end-to-end (kernel → Android userspace), and
- the image's **cmdline survives** into Android (token `androidboot.diagtest=1`
  became `ro.boot.diagtest=1`), and
- the ABL performed its **normal device-tree path** on that image
  (`ro.boot.dtb_idx=4`, `ro.boot.dtbo_idx=1`).

This closes two previously open questions: "does `fastboot boot` execute a
supplied image at all?" → **yes, OBSERVED**; "is AVB enforced for this path?" →
**no, OBSERVED** (an unsigned image executed).

## 2. Evidence chain (all OBSERVED)

| # | Evidence | Value |
|---|---|---|
| E1 | Image identity verified immediately before boot (launcher log) | size 78 893 056 B, sha256 `4b7c2b53…` MATCH |
| E2 | Device preflight (launcher log) | build `6837089661`, slot `_b`, `boot_completed=1`, `ro.boot.diagtest` empty, battery 100 %, USB powered |
| E3 | Fastboot preflight | `current-slot: b`, `battery-voltage: 4319` mV, `unlocked: yes`, `secure: yes` |
| E4 | Boot command (single issue) | `Sending 'boot.img' (77044 KB) OKAY [1.863s]` then `Booting OKAY [0.081s]`, exit 0 |
| E5 | **Timestamp anchor** | `Booting OKAY` read at **2026-11-20T17:54:12.298+05:00** (`boot-anchor.json`, source `fastboot_Booting_OKAY_line`) |
| E6 | Fastboot interface loss | `FASTBOOT_GONE t+7.1s`; PnP removed `USB\VID_18D1&PID_D00D\37D5A1F7` at `t+7.1s` |
| E7 | Android USB device reappears | `USB\VID_22D9&PID_2769\37D5A1F7` (`USBDevice\|GM1901`) added at **`t+16.8s`**; ADB online same tick |
| E8 | **Fresh session proof** | `btime 1795179256` = **2026-11-20 17:54:16 +05:00** (≈3.7 s after `Booting OKAY`); previous session's btime was 16:52:18 |
| E9 | **Decisive property** | `ro.boot.diagtest = 1` on the fresh session (`collect-android.ps1`, direct `getprop`) |
| E10 | Android state | `sys.boot_completed=1`, build `6837089661`, slot `_b`, `ro.boot.bootreason=bootloader` |
| E11 | ABL device-tree path | `ro.boot.dtb_idx=4`, `ro.boot.dtbo_idx=1`, `ro.boot.hardware=qcom`, `verifiedbootstate=orange` |
| E12 | Token provenance | the token exists **only** in Control A's cmdline (offset 329, 23 bytes); it is absent from the stock cmdline and was absent before the run |

Raw evidence: `artifacts/phase2/control-a-run/`
(`boot-anchor.json`, `boot-command.txt`, `timeline.txt`, `pnp-snapshots.txt`,
`summary.txt`, `android-after.txt`, `observer-console.txt`).

## 3. Counterfactual check (why E9 cannot be an artefact)

- `ro.boot.diagtest` did not exist before the run (checked in preflight and in
  the pre-boot observer sample).
- The name is unique to this experiment; no stock, vendor or ABL path sets it.
- The property lives on a session started **after** the boot command: `btime`
  17:54:16 vs `Booting OKAY` 17:54:12.298.
- Android `init` only imports kernel-cmdline `androidboot.*` keys; the only
  cmdline containing this key at that moment was the supplied image's.
- Therefore the supplied image ran, and its cmdline reached Android.

## 4. Timeline (anchored to the actual fastboot response)

| t | Event |
|---|---|
| −20.05 s | observer started (independent process; pre-anchor samples marked `pre+`) |
| −18.3 s | `USB\VID_18D1&PID_D00D` (ABL fastboot) appears |
| **t+0** | `Booting OKAY` — anchor written (17:54:12.298) |
| t+0.2 s | fastboot serial garbled (ABL handing over) |
| t+7.1 s | fastboot interface gone; ABL USB device removed |
| t+16.8 s | Android USB device `22D9:2769` appears; ADB online; no RNDIS gadget (Android, not the diag initramfs — expected) |
| t+16.8 … t+134 | Android stable; properties captured; `ro.boot.diagtest=1` |
| recovery | **none needed** — Android returned by itself |

Screen photos: **none captured by the agent** (no camera control in this
environment); the observer emitted `PHOTO_REQUIRED` prompts at t+0/5/15/30/60.
The decisive evidence (E8/E9) does not depend on the screen.

## 5. What this result does and does not establish

**Established (OBSERVED):**

- `fastboot boot` executes a supplied unsigned image on this ABL, and its cmdline
  is imported by Android.
- AVB does not block this path.
- The observation channel used for the next question works on this build.
- ABL processes the RAM image's stock DTB container and applies DTBO entry 1
  (`dtb_idx=4`, `dtbo_idx=1`) — i.e. the fastboot-boot path runs the same
  device-tree/overlay path as a flashed boot. (The image's DTB is stock, so this
  shows the path is *executed*, not that an incompatible DTB would survive.)

**Not established / unchanged:**

- Nothing about mainline kernels; no mainline image was involved.
- Variant B (overlay-label discriminator) was **not** built or booted.
- The DTBO-overlay root-cause hypothesis is **supported but not proven**; the
  remaining step still needs Variant B plus a write-dependent confirmation.
- No conclusion is drawn here about the earlier v5 observations.

## 6. Procedure integrity

- Commands issued during the successful run: `adb reboot bootloader`, four
  read-only `fastboot getvar`, exactly **one** `fastboot boot`. No `flash`,
  `erase`, `set_active`, `oem` or `vbmeta` command. No retry.
- A first launcher invocation at 17:52:23 aborted **before** any `fastboot boot`
  because of a PowerShell `ErrorActionPreference=Stop` bug on fastboot's stderr
  output (`current-slot: b`). No boot was issued, no anchor was written; Android
  was restored with `fastboot reboot` and the run was repeated once cleanly after
  the fix. That aborted evidence is preserved in
  `artifacts/phase2/control-a-run-prepfailure-175302/`.
- Post-test partition digests were **not** re-read (adbd root is not available);
  the no-write claim rests on the command list above and on `fastboot boot`
  semantics.
- Tool fix after the run: the observer now captures Android properties on
  **every** transition into the ADB `device` state (it previously captured only
  the first, which was the pre-boot session). The decisive capture in this run
  came from `collect-android.ps1` and a direct `getprop`, both on the fresh
  session.

## 7. Decision status

Per the authorization: **one boot only, no Variant B, no retries.** Control A
returned a positive, decisive result, so no further hardware experiment is
performed. Variant B stays offline-only until a separate explicit authorization.
The DTBO write decision (see [next decision](phase2-next-decision.md) §4) is
unchanged and remains future work.
