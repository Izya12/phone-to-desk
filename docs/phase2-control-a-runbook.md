# Phase 2 — Control A runbook (executed once; result O1 OBSERVED)

Status: **EXECUTED ONCE on 2026-11-20 under explicit owner authorization; result
O1 OBSERVED** (`ro.boot.diagtest=1` on a fresh session). This is kept as the
procedure that was followed, not as an invitation for further Control A runs. No
partition was written: the only device commands were `adb reboot bootloader`,
read-only `fastboot getvar`, one `fastboot boot <image>` and (from the aborted
first launcher attempt) one `fastboot reboot`. Result:
[phase2-control-a-result.md](phase2-control-a-result.md).

Companions: [next decision](phase2-next-decision.md) ·
[experiment matrix](phase2-experiment-matrix.md) ·
[root-cause analysis](phase2-root-cause-analysis.md).

## 1. Image identity (verified, reproducible)

| Item | Value |
|---|---|
| File | `artifacts/pmos/2026-11-20-diag/control-a-diagtest.img` |
| Size | 78 893 056 B (= stock AVB `original_image_size`; fits the 100 663 296 B `boot` partition and the 805 306 368 B fastboot limit) |
| **SHA-256** | **`4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5`** |
| Header | v2, page 4096, header size 1660, `os_version 15.0.0 (2025-04)` |
| Load addresses | kernel `0x8000`, ramdisk `0x1000000`, second `0x0`, tags `0x100`, dtb `0x1f00000` — identical to stock |
| Kernel | 50 057 924 B, `5df9970d345e25dcae5941a277b92aae57e74d74567dbff01b416f4eddc4cb15` (byte-identical to stock) |
| Ramdisk | 18 688 215 B, `e84e9c95fd10cad8e5d51da9fee32e980863425055c6c1f249250fb304c95dcb` (byte-identical to stock) |
| DTB container | 10 134 168 B, `f3afd969891fa461afe3bf61711863e6be3ba462d47e93794af1455b03253572` (byte-identical to stock, 20 FDTs) |
| Cmdline | stock + one token: `… androidboot.boot_devices=soc/1d84000.ufshc androidboot.diagtest=1` (288 B, limit 511) |
| Exact change vs stock | **one run: offset 329, 23 bytes** `" androidboot.diagtest=1"`; everything else byte-identical |
| AVB footer | absent (cannot be signed; unavoidable and documented) |

Verification evidence:
[`docs/evidence/2026-11-20-phase2-control-a/verify-control-a.json`](evidence/2026-11-20-phase2-control-a/verify-control-a.json)
— 24/24 checks pass; the packer reproduces the stock image byte-for-byte
(`packer-self-test.json`, 0 diff runs).

Build/verify commands (host only, no device):

```powershell
python tools/mk_android_bootimg_v2.py --self-test
python tools/mk_android_bootimg_v2.py --source artifacts/device/2026-11-20-slot-b/boot_b.img `
  --append-cmdline "androidboot.diagtest=1" --out artifacts/pmos/2026-11-20-diag/control-a-diagtest.img `
  --json docs/evidence/2026-11-20-phase2-control-a/build-control-a.json
python tools/verify_control_a.py --image artifacts/pmos/2026-11-20-diag/control-a-diagtest.img `
  --stock artifacts/device/2026-11-20-slot-b/boot_b.img `
  --json docs/evidence/2026-11-20-phase2-control-a/verify-control-a.json
```

## 2. Why `ro.boot.diagtest` is a valid, decisive criterion on this build

1. **Source (Android 15, the generation of build `6837089661`).**
   AOSP `system/core/init/property_service.cpp`, `android15-release`:
   - `constexpr auto ANDROIDBOOT_PREFIX = "androidboot."sv;`
   - `ProcessKernelCmdline()` calls `android::fs_mgr::ImportKernelCmdline(...)` and for
     every key starting with `androidboot.` executes
     `InitPropertySet("ro.boot." + key.substr(prefix.size()), value)` — no allow-list,
     no filtering of unknown names;
   - `PropertyInit()` order is `ProcessKernelDt(); ProcessKernelCmdline();
     ProcessBootconfig();` — so a bare cmdline token becomes a `ro.boot.*` property.
   - Property name `ro.boot.diagtest` = 17 chars (< `PROP_NAME_MAX` 32); value `1`
     (< `PROP_VALUE_MAX` 92); `ro.boot.*` properties are set by init itself.
2. **Local proof that the mechanism already works on this exact build.** Three
   tokens that are present in the *stock boot image cmdline* are already visible
   as properties today (OBSERVED read-only):
   `androidboot.hardware=qcom → ro.boot.hardware=qcom`,
   `androidboot.memcg=1 → ro.boot.memcg=1`,
   `androidboot.vbmeta.avb_version=1.0 → ro.boot.vbmeta.avb_version=1.0`.
   `ro.boot.dtb_idx=4` / `ro.boot.dtbo_idx=1` are also present (ABL-appended).
   In addition, many **vendor-specific** `androidboot.*` keys are imported
   unfiltered on this build — `ro.boot.prjname`, `ro.boot.hw_version`,
   `ro.boot.oplus.brand`, `ro.boot.power_cut_test`, `ro.boot.startupmode`,
   `ro.boot.opcarrier`, `ro.boot.cust`, `ro.boot.recoveryreason` — which is
   exactly the class `androidboot.diagtest` belongs to. The device-tree path
   (`ProcessKernelDt()`) can only produce `ro.boot.<filename>` for regular files
   inside `/proc/device-tree/firmware/android` (Android firmware metadata), so it
   cannot produce those vendor keys.
3. **No bootconfig override path.** The device kernel is `4.14.356` and
   `/proc/bootconfig` does not exist, so `ProcessBootconfig()` contributes nothing
   and the cmdline is the only source for these properties.
4. **The property is absent before the run** (`getprop ro.boot.diagtest` → empty),
   so an observed value `1` can only come from the supplied image's cmdline.
   (Status: Control A was executed on 2026-11-20 and returned `1` — see
   [phase2-control-a-result.md](phase2-control-a-result.md).)

Therefore: **Android running with `ro.boot.diagtest=1` after Control A is a valid
OBSERVATION that the temporary image's cmdline was executed.** Android running
without it is *not* evidence about RAM-boot support in general (see §5).

## 3. Preflight

```powershell
powershell -File tools/phase2/preflight.ps1
```

It verifies: image size + SHA-256, ADB authorized for `37d5a1f7`, build
`6837089661`, slot `_b`, Android 15, `sys.boot_completed=1`, battery ≥ 95 % with
USB power, `ro.boot.diagtest` absent, fastboot present, no device in fastboot
mode. It prints the plan and **does not touch the device**. All checks must PASS.

Human prerequisites: owner present; direct USB cable (the one used in Phase 0);
battery ≥ 95 %; a camera/second phone for screen photos; the recovery text below
understood; fastboot driver installed (`Android Bootloader Interface`, WinUSB).

## 4. Operator sequence (single boot, no writes)

Every script and command snippet below **explicitly initialises `$adb` and `$fb`
itself**; nothing is inherited from a previous shell.

```powershell
# tool paths - ALWAYS initialise explicitly before using $adb / $fb
$pt  = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools"
$adb = Join-Path $pt "adb.exe"
$fb  = Join-Path $pt "fastboot.exe"

# t-1  read-only preflight (hash, identity, battery, recovery prerequisites)
powershell -File tools/phase2/preflight.ps1

# t-0a DRY RUN of the launcher: performs every precheck, then exits without
#      rebooting or booting (proves the guard rails before the real attempt)
powershell -File tools/phase2/run-control-a-boot.ps1 -PreflightOnly

# t0   start the observation loop as an INDEPENDENT process, BEFORE the boot.
#      It polls <OutDir>\boot-anchor.json, which the launcher writes at the exact
#      moment it reads the fastboot "Booting OKAY" line, so every t+X is relative
#      to the actual fastboot response (same host clock, ms resolution).
$runDir = "artifacts/phase2/control-a-run"
Start-Process powershell -ArgumentList @(
    "-NoProfile", "-ExecutionPolicy", "Bypass",
    "-File", "tools/phase2/observe.ps1",
    "-OutDir", $runDir,
    "-DurationSec", "150",
    "-IntervalSec", "1"
)

# t1   the single hardware command of this experiment, executed once by the
#      launcher (immediate prechecks + one-shot anchor guard + no retry)
powershell -File tools/phase2/run-control-a-boot.ps1
```

- `fastboot boot` sends the image to RAM; it does not write a partition.
- The launcher refuses to run twice (the anchor file is the one-shot guard) and
  aborts before booting if any preflight check fails.
- The observer is independent: its own process, its own tool paths, its own
  timeline; it anchors on the fastboot response, not on the operator's timing.
- Photograph the phone screen at **t+0, +5, +15, +30, +60, +120 s** (the observer
  prints `PHOTO_REQUIRED` prompts). Save as
  `artifacts/phase2/control-a-run/photos/t+NN.jpg`.
- After Android is back: `powershell -File tools/phase2/collect-android.ps1`.
- If Android does not come back: `powershell -File tools/phase2/recover-android.ps1`
  (recovery only; no writes).
- Record the battery voltage before and after.

## 5. Outcomes and how they are interpreted (binding)

| # | Observed | Classification | Meaning and next action |
|---|---|---|---|
| O1 | Android runs, `ro.boot.diagtest` = `1`, `sys.boot_completed=1`, and the session is **fresh** (`btime` later than the boot command) | **OBSERVED: temporary-image cmdline execution** | Decisive. The fresh-`btime` check is required, because a property captured on a pre-existing Android session would be stale. Screen photos corroborate but are not required. It does **not** say anything about mainline kernels; it validates the channel for every later experiment. |
| O2 | Android runs normally but `ro.boot.diagtest` is empty/absent | **INCONCLUSIVE** | Explicitly **not** "all RAM boot methods are unsupported" and not "ABL ignores cmdline". Possible causes: ABL rewrote/provided its own cmdline; the boot came from the flashed slot rather than the supplied image; property import blocked for an unexpected reason. A follow-up needs *new* instrumentation (e.g. a second independent `androidboot.*` token and a checksum-carrying token), which is a new owner decision. |
| O3 | No Android; fastboot interface persists (device still answers `fastboot devices`) | **INCONCLUSIVE (image not executed / ABL rejected)** | The run gives no cmdline evidence. It is a negative data point about this image's acceptance, not about mainline feasibility. Recovery per §6, then offline review. |
| O4 | Device disappears from USB and nothing reappears | **INCONCLUSIVE** | Only screen photos can distinguish "kernel ran" from "ABL reset". Recovery per §6. |
| O5 | `fastboot boot` fails or does not print `Booting OKAY` (e.g. USB transport error) | **INVALID RUN — no data** | Do not retry without an owner decision and a documented change of the physical/host factor (cable, port, host controller). |
| O6 | Property appears with an unexpected value (e.g. `0`, wrong string) | **INCONCLUSIVE + STOP** | Stop hardware work; investigate offline (token parsing, ABL cmdline handling, property type). |

**Do not** treat `Booting OKAY`, USB disappearance, or Android returning as
execution evidence. Only O1 counts, and only via the property.

## 6. Recovery procedure (multi-step; success is not guaranteed)

No partition is written by the experiment, so recovery is a state/boot-path
recovery, not a restore. Proceed step by step and record what was needed:

1. **If `fastboot devices` lists the phone** (normal rejection path): run
   `fastboot -s 37d5a1f7 reboot`. Wait up to 90 s for Android/ADB.
2. **If the phone is not on USB at all and ADB is absent**: wait 120 s (a reset
   may be in progress). If still nothing: force power off (hold Power ~10–15 s),
   wait 5 s, power on. Wait up to 120 s.
3. **If Android still does not start**: enter the bootloader manually
   (Vol Up + Vol Down + Power ≈ 10 s), confirm `fastboot devices`, then
   `fastboot -s 37d5a1f7 getvar current-slot` (expect `b`) and
   `fastboot -s 37d5a1f7 reboot`.
4. **If the bootloader itself is not reachable** after two attempts: stop;
   the next actions are owner-authorized only (they involve writing the
   LineageOS 24 replacement kit: `boot.img`/`dtbo.img`/`vbmeta.img`, or EDL/QDL
   servicing, which is not guaranteed to be available). Do not improvise writes.
5. After Android is back, verify: build `6837089661`, slot `_b`,
   `sys.boot_completed=1`, battery level, `ro.boot.bootreason`. If adbd root is
   available, re-read `boot_b`/`dtbo_b` digests and compare with
   `09f1d4fe…`/`9ddc90cf…`; otherwise record explicitly that the no-write claim
   rests on the command list.

Recovery is **not** guaranteed to be one command and may require several
attempts. A failed `fastboot boot` can leave the phone in a state where only a
physical action brings it back (observed in Phase 2 run 7).

## 7. Hard stop conditions

- No boot without a separate explicit owner authorization for hash
  `4b7c2b53…`.
- Stop immediately if any preflight check fails (identity, hash, battery,
  recovery path).
- Stop on O5, O6, or any observation outside O1–O4; do not retry.
- Never issue `flash`, `erase`, `set_active`, `oem` or `vbmeta` commands in this
  experiment. DTBO stays intact.
- Do not repeat the run to "confirm" O2/O3/O4 without new instrumentation and a
  new decision.
- Two consecutive failed recovery attempts end the session; stop and report.

## 8. Variant B (built and offline-verified; boot authorized separately)

Variant B = Control A plus one same-length label rename (`CPU0` → `CPUQ`) inside
`__symbols__` of base FDT #4. It is **built** (`variant-b-cpuq.img`, 78 893 056 B,
SHA-256 `4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34`) and
offline-verified with 23/23 checks (see
[phase2-variant-b-runbook.md](phase2-variant-b-runbook.md)); its one authorized
boot is a separate procedure, not part of this Control A record. Offline validation
([`validate-variant-b.json`](evidence/2026-11-20-phase2-control-a/validate-variant-b.json)):

- the modified DTB container is structurally valid (20 FDTs, totalsizes and
  offsets unchanged, `__symbols__` still 1 626 entries), and the **only byte
  change is 1 byte** (the last character of the label string);
- the renamed string is referenced by exactly **one** property (`/__symbols__`)
  and by **no** inline node name, so nothing unrelated is affected;
- the stock overlay applies cleanly to the original FDT #4: **237/237 labels,
  714/714 fixup entries, 132/132 fragments**, tree 3 420 → 4 218 nodes;
- against the modified FDT #4 the same overlay fails at
  `fixup_phandles` with `FDT_ERR_NOTFOUND`: `label 'CPU0': base /__symbols__ has
  no such symbol` (236/237 labels resolvable; all 10 DTBO entries reference the
  label).

**Interpretation rule (do not overstate).** If Variant B fails to hand off on
hardware, that is **strong supporting evidence** for the DTBO-gating mechanism,
not automatic proof that it is the *only* cause. A failure is also consistent
with: the ABL rejecting any modified DTB container for its own reasons; the
modified `__symbols__` tripping a bootloader sanity check independent of overlay
application; the device/observation state (USB, timing) rather than the image.
Only a combination of (a) Control A proving execution, (b) B failing
reproducibly, and (c) B's failure disappearing when the overlay is neutralised
would make the mechanism conclusive.
