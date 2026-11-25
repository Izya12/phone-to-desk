# Gate 0 documentation corrections and reconciliation — 2026-11-23

Status: **documentation-only correction of the accepted Gate-0 evidence.** The
frozen artifacts were **not rebuilt, not modified and not re-qualified**; every
hash below was re-read from the existing files on 2026-11-23. No device operation
was performed for this document. Gate 0 remains **CLOSED — GO** for offline
artifacts; Gate 1 remains **NOT AUTHORIZED**.

Owner instruction implemented here: accept the Gate-0 report as strong offline
evidence, correct the known test-report discrepancies (B13/B14, RB-2, 91 vs 83
firmware entries), preserve all original logs and results, and do not touch the
validated production artifacts unless a real defect is found.

---

## 1. Frozen artifacts — re-verified unchanged (2026-11-23)

| Artifact | Size (B) | SHA-256 | Source of the value |
|---|---|---|---|
| `build/debian-rootfs/debian-root1.img` | 8 589 934 592 | `742e9adb8743c582399e9f03a08ab563c7c7e0c650e767a39971b7d6836bc560` | host `Get-FileHash`, 2026-11-23 (before and after a read-only mount audit) |
| `build/debian-rootfs/boot-debian-test.img` | 25 808 896 | `9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a` | host `Get-FileHash`, 2026-11-23 |
| `tools/debian-migration/storage/initramfs/init.debian` (frozen wrapper) | 28 857 | `9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe` | host `Get-FileHash`, 2026-11-23 |
| `build/debian-rootfs/rootfs.tar` | 597 729 280 | `6ba1fa757e1cac7a87b962273531171b17db482027beb903711f3c760f6941f0` | host `Get-FileHash`; byte-identical to `rootfs.tar.sha256` |

The independent validator report
[`FINAL-GATE0-REPORT.md`](../../artifacts/debian-migration/validation/FINAL-GATE0-REPORT.md)
is kept **unchanged** as evidence; this document is the correction addendum it
accepts under §5 of that report. The only authoritative Gate-0 hash set is the
table above (the earlier mid-build values `2f85a77b…` for the image and
`cde7da84…` for `rootfs.tar` in `SESSION_HANDOFF.md` §26 are superseded
intermediate builds and must not be cited).

---

## 2. The corrected CASE model (the basis of the B13/B14 fix)

The frozen wrapper (SHA-256 `9e946b2b…`) has exactly two failure domains. The
distinction is structural, not a matter of tuning:

### CASE A — failure **before** a successful `switch_root`

The initramfs is still PID 1 and the original `/init` is still present.

1. The wrapper reverses every mount/loop step in the mandatory reverse order
   (outer `mount --move` back first, then `/newroot` umount, inner loop detach,
   `/outer` umount, outer loop detach, API filesystems restored — plan §6.6).
2. It **verifies** each step against the actual `/proc/mounts` and `losetup -a`
   state and prints `rollback VERIFIED` only from that verified state.
3. Only then it `exec`s the byte-identical original `/init` (proven pmOS path).
4. If the rollback cannot be verified it **refuses** to hand over, prints the
   residual mounts/loop devices and yields a single diagnostic shell — it never
   loops and never panics.

### CASE B — **after** `switch_root` has succeeded (irreversible PID 1 handoff)

`go_switch_root()` ends with `exec "$SWITCH_ROOT" "$NEWROOT" /sbin/init`
(frozen wrapper line 672). That `exec` **replaces the wrapper process**: the
initramfs is discarded, `/init.debian` no longer exists, and there is **no
automatic rollback and no automatic `/init` fallback of any kind**.

* A failing `switch_root` and a dead/hanging Debian PID 1 are indistinguishable
  from the wrapper's point of view: the wrapper is already gone.
* `panic=30` is on the candidate cmdline, so a **PID-1 death** reboots after
  30 s into the unchanged slot-A boot image (M2 → pmOS).
* For non-panic hangs (systemd stuck, storage stall, dead display) the recovery
  is **external and procedural**, not automatic:
  1. force power-off / power-cycle the device;
  2. plain reboot — ABL boots the unchanged `boot_a` (M2, verified hash below);
  3. optional: `fastboot boot build/m2-dp2p/boot-m2-dp2p.img` (temporary RAM
     boot, writes no partition) and reach the device over Wi-Fi SSH
     (`10.187.1.109`) or USB gadget SSH (`172.16.42.1`);
  4. nothing on the device needs to be restored — the Debian boot image is only
     ever used via `fastboot boot` and is never flashed.
* **Slot B is never a recovery target** (AGENTS.md; `docs/slot-b-preservation.md`).

This is the same model already documented in
`docs/debian-migration/rootfs-storage-plan.md` §8 and proven by the final
runtime matrix; only the two matrix row **descriptions** were wrong.

---

## 3. B13 — corrected description and evidence

**What the old matrix said (wrong, superseded):** "`switch_root` fails
(injected) → injection hit; rollback VERIFIED (outer moved back); `/init`
executed."

**Corrected description (implemented CASE B):** B13 injects a `switch_root`
failure **after** the outer move and after the wrapper's `exec` contract is in
force. Because `go_switch_root()` uses `exec`, the wrapper process is replaced;
the injected failure therefore ends PID 1 **without rollback, without an
`/init` hand-over and without a FATAL log line**. The case passes only when
that exact boundary is observed (the log stops at the injected failure).

**Evidence (all preserved, unmodified):**

* `artifacts/debian-migration/storage/wsl-evidence/lab13.log` — LAB-13, the
  final Gate-0 matrix equivalent of B13: all 11 preconditions OK, then
  `switch_root /newroot /sbin/init` followed by
  `INJECTED-SWITCH_ROOT-FAILURE: /newroot /sbin/init` and **nothing else**
  (no rollback, no `/init`).
* `artifacts/debian-migration/storage/harness-final3.log` — the historical
  (pre-host-safety) harness. Its B13 assertions
  `rollback verified after moving the outer mount back` and
  `original /init reached` are recorded **FAIL** because the old assertion
  expected behaviour that cannot exist. That FAIL is a **test-specification
  defect, not a wrapper defect**; the log is kept byte-for-byte.
* `artifacts/debian-migration/storage/harness-logs/b13.log` — raw historical
  log, kept.

---

## 4. B14 — corrected description and evidence

**What the old matrix said (wrong, superseded):** "fallback target
non-executable → exactly one attempt; `FATAL: cannot execute the original
/init`; no loop."

**Corrected description (implemented CASE B/userland reality):** with a
non-executable fallback target, the wrapper makes **exactly one** hand-over
attempt and never retries. The shell then exits at the failed `exec`
(`/init: Permission denied`) **before** the wrapper's
`FATAL: cannot execute the original /init` line can be logged, so that line is
unreachable in this environment. The observable safety contract is: no `/init`
executed, exactly one attempt, no retry loop, no residual mounts/loops. This is
recorded as **REVIEW**, not PASS.

**Evidence (preserved, unmodified):**

* `artifacts/debian-migration/storage/wsl-evidence/lab14.log` — LAB-14, the
  final Gate-0 matrix equivalent: `rollback VERIFIED`, hand-over attempt, then
  `/init.debian: exec: line 391: /init: Permission denied`; no loop.
* `artifacts/debian-migration/storage/harness-final3.log` — historical B14
  assertions `FATAL logged` and `exactly one rollback attempt` are recorded
  **FAIL**; same test-specification explanation as B13, log preserved.
* `artifacts/debian-migration/storage/harness-logs/b14.log` — raw historical
  log, kept.

Both former B13/B14 rows are now **cross-referenced to LAB-13/LAB-14** in
`docs/debian-migration/rootfs-storage-plan.md` §11, which is the actual final
runtime evidence set.

---

## 5. RB-2 — **DESIGN-UNREACHABLE**, not PASS

RB-2 ("reverse `mount --move` fails → residual, no `/init`") is **not a passed
test and must never be counted as one.** It is **design-unreachable** in the
frozen wrapper:

* `go_switch_root()` ends with `exec "$SWITCH_ROOT" "$NEWROOT" /sbin/init`
  (line 672), and the reverse-move code is only reachable when
  `switch_root` **returns** — which the `exec` contract makes impossible.
* After a successful outer move the only next step is that `exec`; a failing
  switch_root replaces PID 1 and a failed `exec` terminates the shell. LAB-13
  and LAB-14 prove exactly these two outcomes.
* Therefore the post-move reverse-move branch is **defensive dead code**.
  **Correction (2026-11-23, PID 1 recovery):** the earlier claim that the
  `init=/init` kernel token restarts the pmOS init after PID 1 exits is
  **withdrawn**. The kernel runs `rdinit=/init.debian` for the initramfs; if
  PID 1 exits after the `exec` (e.g. a failing switch_root) the kernel panics,
  and the candidate cmdline carries **`panic=30`** (verified 2026-11-23:
  `artifacts/debian-migration/gate1-preflight-20261123/bootimg-cmdline-audit-20261123.txt`,
  SHA-256 `9062023e…` unchanged), so the device reboots 30 s later into the
  unchanged `boot_a` (M2 → normal pmOS startup). The frozen header cmdline does
  not even contain an `init=` token.
* Final matrix recording: `artifacts/debian-migration/storage/wsl-evidence/matrix-table.txt`
  → RB-2 = `NOT RUN (see notes)` / `DESIGN-UNREACHABLE`; never PASS.
* Historical harness `RB-2` rows are kept as-is in `harness-final3.log`; they
  are not Gate-0 closure evidence.

---

## 6. Firmware inventory reconciliation — 91 "entries" vs 83 regular files

The two numbers measure **different things** and are both correct. Verified on
2026-11-23 by read-only inspection on the device and by a read-only mount of the
frozen image; both trees are identical.

| Quantity | Device (`/lib/firmware`, read-only SSH) | Frozen image (`/lib/firmware`, ro mount) |
|---|---|---|
| total filesystem nodes | **119** | **119** |
| regular files | **83** | **83** |
| symlinks | **8** | **8** |
| directories | **28** | **28** |
| bytes in regular files | **91 273 817** | **91 273 817** |
| lines in `SHA256SUMS` (file-like paths) | 91 | 91 |

Reconciliation:

* **91** = the number of **file-like objects** covered by the manifest
  (`83 regular files + 8 symlinks = 91`). Every one of the 91 lines in
  `artifacts/debian-migration/firmware/SHA256SUMS` resolves to content and
  verifies: `sha256sum -c` in the image `/lib/firmware` → **91 OK, rc=0**;
  the same content is present on the device (83 regular files + 8 symlinks,
  same names, same byte total).
* **83** = the number of **regular files** (the final inventory wording in the
  validator report §3), with total payload **91 273 817 B = 87.05 MiB** (the
  "87.05 MB" figure was this byte total, not a different file count).
* **119** = all nodes including the 28 directories (the earlier phrase
  "91 entries" never included directories).
* The 8 symlinks are the `notice_ath10k_firmware-*.txt.zst` cross-references and
  the `qrb4210 → qcm2290` firmware aliases; they are intentional and are not
  duplicated payload.
* The image intentionally ships **no `SHA256SUMS` file** inside `/lib/firmware`;
  verification is done against the independent host manifest and the device
  capture instead (documentation mismatch, not a defect).
* The image's `/lib/firmware` was mounted **read-only** for this audit and the
  image SHA-256 was unchanged afterwards
  (`742e9adb…`, re-read from the host both before and after).

Evidence: `artifacts/debian-migration/gate1-preflight-20261123/device-firmware-inventory.txt`
and `…/image-firmware-inventory.txt` (produced 2026-11-23; raw, unmodified).

---

## 7. What is preserved and what was changed

**Preserved byte-for-byte (no edits):**

* `artifacts/debian-migration/storage/harness-final3.log`, `.err`,
  `harness-logs/` (all B/RB/H logs) — historical harness results, including the
  B13/B14/RB-2 rows that this document explains.
* `artifacts/debian-migration/storage/wsl-evidence/` — final Gate-0 matrix
  (per-case logs, snapshots, injection markers, artifact hashes).
* `artifacts/debian-migration/validation/` — validator outputs including
  `FINAL-GATE0-REPORT.md` and `wsl-final-evidence/`.
* All frozen artifacts in §1 (only read, hashed, mounted read-only).

**Changed (documentation only):**

* `docs/debian-migration/rootfs-storage-plan.md` §11 — B13/B14 rows corrected,
  RB-2 marked DESIGN-UNREACHABLE, and a dated correction note added before the
  matrix. No other content removed.
* `docs/SESSION_HANDOFF.md` — new entry recording this correction and the
  Gate-1 read-only preflight.
* This document (new).

**Verdict unchanged: GATE 0 = CLOSED / GO (offline artifacts).** The only
non-PASS items remain RB-2 (design-unreachable) and LAB-12/LAB-14-style
userland-wording REVIEWs; there are 0 FAIL and 0 INFRA-BLOCKED rows on the
frozen artifacts. **Gate 1 (device write) is still not authorized.**
