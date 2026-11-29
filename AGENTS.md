# GM1901 project rules

Read [the installation plan](ONEPLUS7-LINUX-PLAN.md) and its current phase before acting. Target standalone native Linux on OnePlus 7 GM1901, guacamoleb. The b suffix distinguishes this board from the 7 Pro. GM1903 results are upstream evidence.

## Device access

Default to bounded read-only queries directed to the verified serial. For unattended builds, disconnect USB and disable device/network passthrough to the build VM. For hardware sessions the owner controls the USB connection and runs each disruptive command in a separate interactive terminal after seeing its arguments, effect, slot, image hash, fresh battery reading and recovery path. This includes reboot, temporary boot, slot changes, unlock/relock, erase, format and flash. Approval covers the specified operation only. Stop on failed identity, hash, recovery or power checks. Apply these limits equally to shell, ADB, SSH, MCP and pmbootstrap flasher. An unrestricted host shell has no technical read-only guarantee.

Use GitHub source and issue reads only. If provisioning a GitHub MCP instance, limit it to read-only repos/issues. Keep credentials, raw personal logs and recovery backups private. Inspect third-party skills as reference material and apply these device limits to their examples.

## A/B slots — Android slot B is protected (owner decision, 2026-11-21)

Slot B is the original Android recovery/boot environment and must never be used
for Linux development.

* Linux lives on **slot A only**. Never flash, erase, format, repurpose or
  overwrite any slot-B partition (`boot_b`, `dtbo_b`, `vbmeta_b`, `system_b`,
  `vendor_b`, `modem_b`, `dsp_b`, `bluetooth_b`, any other `_b` partition).
* Never switch slots (`fastboot set_active b`, `fastboot --set-active=b`,
  `bootctl set-active-boot-slot 1`, equivalents) or modify A/B slot metadata,
  bootloader retry counters, Android AVB metadata or partition layouts without a
  separate explicit owner request.
* Slot B is never a test target, rollback target or staging area.
* Preserve shared firmware/calibration/NV partitions: `persist`, `fsg`,
  `modemst1`, `modemst2` and friends.
* `userdata` already holds the pmOS GPT image, so Android slot-B bootability is
  **unverified**. Never claim Android is operational and never let Android boot
  against shared `/data`.
* Every new slot-A image needs explicit owner authorization before flashing;
  the validated slot-A baseline (UFS HS-G3, Bluetooth GPIO46, Wi-Fi) is the
  rollback reference. Rollback means re-flashing an authorized `boot_a` image,
  never a slot switch.
* Verified slot-B hashes, backup paths and the full policy:
  `docs/slot-b-preservation.md`.

## Evidence and reporting

Label findings OBSERVED (this unit), UPSTREAM (source and board), INFERRED (basis), UNTESTED or FAILED (actual attempt). Change one experimental variable per iteration. Keep raw evidence separately and link it from the journal with versions, digests, command, output, outcome and next step. Hardware gates require physical results. Use English for analysis and documentation. Send short Russian reports with links.

## Anti-loop and hardware experiment policy

- Maximum 2 failed hardware experiments per
  unresolved root-cause investigation.
- After 2 failures, stop hardware execution
  and perform an evidence-based review.
- Never treat disappearance from USB as proof
  of kernel boot.
- Every experiment must have a unique
  hypothesis and a falsifiable success criterion.
- A repeated experiment requires new
  instrumentation or evidence.
- Do not automatically generate vN+1 after
  a failed vN.
- Every boot attempt requires separate owner
  authorization.
- Never mark a phase complete without
  observable hardware evidence.
- If the next step requires partition writes,
  stop and present a risk/rollback decision.

<!-- gitnexus:start -->
# GitNexus — Code Intelligence

This project is indexed by GitNexus as **phone-to-desk** (4248 symbols, 6496 relationships, 162 execution flows).

> Index stale? Run `node .gitnexus/run.cjs analyze --index-only` from the project root — it auto-selects an available runner. No `.gitnexus/run.cjs` yet? Bootstrap with `npx`, `bunx`, or `pnpm dlx` — e.g. `bunx gitnexus@latest analyze` (npm 11 npx crash; #1939).

## Always Do

- **MUST run impact before editing.** Use `impact({target: "symbolName", direction: "upstream"})` or `node .gitnexus/run.cjs impact "symbolName" --direction upstream --repo .`; report callers, processes, and risk. Never substitute grep for graph analysis.
- **MUST analyze graph changes before committing.** Use `detect_changes({scope: "all"})` (MCP) or `node .gitnexus/run.cjs detect-changes --scope all --repo .` (CLI fallback). `partial: true` or `truncated: true` is not a clean check — a zero means unseen, not unaffected; re-run it. For regression review: `detect_changes({scope: "compare", base_ref: "main"})` or `node .gitnexus/run.cjs detect-changes --scope compare --base-ref "main" --repo .`.
- MUST warn on HIGH/CRITICAL `risk` pre-edit; never use `riskSharedAxes` to waive a HIGH/CRITICAL `risk` warning. Compare File/symbol: MCP File omits axes; Graph-RAG expands File.
- **MUST treat `risk: UNKNOWN` as unresolved, not as low.** An empty caller set is not evidence the symbol is unused — it can also mean the callers are not resolvable by the index (plain-object property access, dynamic dispatch, cross-language calls). `impact` pairs `UNKNOWN` with a `riskNote` saying so. Confirm with a text search before treating the symbol as safe to change or delete; do not proceed on the strength of a zero.
- **MUST use `query({search_query: "concept"})` for concepts/flows, `context({name: "symbolName"})` for a named symbol, or `impact` for blast radius, on read-only callers, dependencies, imports, or execution flow.** Graph first; text search only for empty/`UNKNOWN`/literals.
- For security review, `explain({target: "fileOrSymbol"})` lists taint findings (source→sink flows; needs `analyze --pdg`).

## Never Do

- NEVER edit a function, class, or method before MCP/CLI impact analysis.
- NEVER ignore HIGH or CRITICAL risk warnings from impact analysis, and never read `UNKNOWN` as an all-clear — it means the walk could not answer, which is the one verdict that requires confirming by other means.
- NEVER rename symbols with find-and-replace — use `rename` which understands the call graph.
- NEVER commit before MCP/CLI graph change analysis.

## Resources

| Resource | Use for |
| --- | --- |
| `gitnexus://repo/phone-to-desk/context` | Codebase overview, check index freshness |
| `gitnexus://repo/phone-to-desk/clusters` | All functional areas |
| `gitnexus://repo/phone-to-desk/processes` | All execution flows |
| `gitnexus://repo/phone-to-desk/process/{name}` | Step-by-step execution trace |

## CLI

| Task | Read this skill file |
| --- | --- |
| Understand architecture / "How does X work?" | `.claude/skills/gitnexus-exploring/SKILL.md` |
| Blast radius / "What breaks if I change X?" | `.claude/skills/gitnexus-impact-analysis/SKILL.md` |
| Trace bugs / "Why is X failing?" | `.claude/skills/gitnexus-debugging/SKILL.md` |
| Rename / extract / split / refactor | `.claude/skills/gitnexus-refactoring/SKILL.md` |
| Tools, resources, schema reference | `.claude/skills/gitnexus-guide/SKILL.md` |
| Index, status, clean, wiki CLI commands | `.claude/skills/gitnexus-cli/SKILL.md` |

<!-- gitnexus:end -->
