# Next hardware test — ONE instrumented Bluetooth bring-up attempt

> **STATUS: EXECUTED 2026-11-21 12:42 (owner-approved, runtime-only). Outcome:
> the host side is exonerated — both power pulses and the 5-byte `0xfc00`
> command were transmitted at the correct baud rates (TX DMA completions at
> line-rate durations), `set_rate` returned 0 for 2400 and 115200, RTS followed
> the designed sequence, and the controller produced no response and no RX
> data. B/C/G/H(TX) are rejected; the controller-side power/boot class (D) is
> confirmed. Evidence: `artifacts/bt-investigation/2026-11-21-kprobe/`
> (`bt-trace-full.txt`, `run3-output.txt`); analysis:
> `bluetooth-timeout-root-cause.md` §9. The device was left clean (kprobes
> removed, tracefs cleared, `hci0` present, no reboot, no flash).
>
> **No further Bluetooth bring-up should be run under the anti-loop rule.** The
> residual question is electrical (are the four rails actually delivered to
> the module; does the pulse decoder start the chip; is a 32.768 kHz or reset
> line missing), which requires owner-level hardware access. The procedure
> below is kept as the record of the executed experiment.

Prepared 2026-11-21. This was the single experiment recommended by the evidence
review. It is an instrumentation run, not a fix and not another blind v4/v5
image iteration. It writes nothing persistent, flashes nothing, and touches
only runtime tracefs/sysfs on the currently running bt3 image.

---

## 1. Why this experiment and only this one

- The investigation proved every software stage up to the first HCI command
  and every DT property, but it could not observe whether the two WCN3990 power
  pulses and the first HCI command ever left the GENI UART, nor whether the
  controller was alive.
- The kernel cannot answer this with existing logs (`DYNAMIC_DEBUG` not
  compiled, no BT debugfs, no function tracer) but **kprobes are available**
  (verified: `kprobe_events` exists; all required symbols are in
  `/proc/kallsyms`).
- Under the project anti-loop policy (2 failed hardware experiments per
  unresolved root cause), this is the evidence-based review's one new
  execution, and it must be **instrumented** (the repeated-experiment rule is
  satisfied: new observability).
- A different image, a firmware change, or a DT change would not answer the
  question and would burn another boot image slot of trust.

## 2. Hypothesis under test (single, falsifiable)

> The WCN3990 never answers because its first HCI command is not clocked out of
> the GENI UART (mechanism B/C/G), or — if it is clocked out — because the
> controller is not powered/awake (mechanism D). These are separable by
> observing GENI TX-DMA completions for the 0xC0/0xFC pulses and for the
> `0xfc00` command, and RX-DMA completions for a response.

Falsification: if the trace shows `geni_se_tx_dma_unprep` (TX completion) for
both pulses **and** for `0xfc00`, and an `rx_done`, then IT IS NOT B/C/G and the
remaining question is why the received bytes do not satisfy the HCI layer
(mechanism E/F). If TX completions are missing, the host TX path is the fault.

## 3. Prerequisites (all must hold before starting)

| # | Check | Pass criterion |
| --- | --- | --- |
| P1 | Owner has read `docs/bluetooth/proposed-fix.md` and approved this exact experiment in writing/chat | explicit approval message |
| P2 | Device is on the current known boot: `boot_a` = bt3 image `cd8e37cd…`, production image `f94d801f…` available and hashed on the host | `Get-FileHash` matches; `sha256sum` on device of the appended DTB matches `392226ba…` (or just confirm uptime/boot state) |
| P3 | USB SSH works and is the only recovery channel | `plink` identity query returns `gm1901` / `OnePlus 7` / kernel `7.0.0-sm8150` |
| P4 | Battery ≥ 50 % / on charger | `/sys/class/power_supply/*/capacity` read-only |
| P5 | tracefs mounted, `kprobe_events` present | `ls /sys/kernel/tracing/kprobe_events` |
| P6 | Symbols resolvable | `grep -c 'qca_send_power_pulse' /proc/kallsyms` > 0 and the same for `geni_se_tx_dma_unprep`, `geni_se_rx_dma_unprep`, `geni_serial_set_rate`, `qcom_geni_serial_set_mctrl` |
| P7 | Rollback staged on device | `/home/pmos/boot_a-rollback.img` exists; it is a **96 MiB raw boot_a partition image** (100,663,296 B, SHA-256 `470b330172236b3dcf872886cbc3d9139e91609fead706990bb8b585152a3e1d`) and its first 27,566,080 bytes are the protected production boot image (`f94d801f…`, verified 2026-11-21). Re-verify with `head -c 27566080 … \| sha256sum`. |
| P8 | No pending owner action on the phone | device idle, no other session/experiment running |

If any of P2/P3/P5/P6/P7 fail: **stop, do not proceed.**

## 4. Procedure (exact, bounded)

All commands are runtime-only. Keep one SSH session; do not reboot.

1. **Arm** (from `docs/bluetooth/instrumentation-plan.md` §2.2): always-off
   trace, 1024 KiB buffer, add the 16 kprobe/kretprobe events, verify them with
   `cat kprobe_events`, then `tracing_on`.
2. **Baseline reads**: `dmesg` tail, `/proc/interrupts` (save), regulator
   summary, `c8c000.serial/power/runtime_status`.
3. **Trigger exactly one bring-up attempt**: unbind then bind `serial0-0`
   on `/sys/bus/serial/drivers/hci_uart_qca/` (the same non-persistent trigger
   used before). This causes at most 3 setup retries (≈ 9 s).
4. `sleep 12`, `tracing_on=0`.
5. **Capture**: filtered trace → `/tmp/bt-trace.txt` (expect 50–300 lines);
   `dmesg` delta; `/proc/interrupts` delta; regulator summary;
   `runtime_status`; `wc -l` of the trace.
6. **Disarm**: remove all kprobes (`echo > /sys/kernel/tracing/kprobe_events`),
   clear the trace buffer. No module unload/load, no rebind again.
7. **Copy** the evidence to the host:
   `artifacts/bt-investigation/2026-11-21-kprobe/` with `README.md` listing
   commands, timestamps, hashes.

Total interaction: one SSH session, no reboot, no writes to the device
filesystem (tracefs/sysfs only), no Bluetooth configuration change.

## 5. Success criteria

**Round succeeds** if the trace + captures answer at least one of:

- S1: TX DMA completion is present/absent for the two pulses and for `0xfc00`
  (definitive B/C/G vs D split), **and**
- S2: RX DMA completion with byte count is present/absent, **and**
- S3: the `set_rate` calls for 2400 and 115200 are confirmed (baud/retval), and
- S4: RTS/`mctrl` transitions are visible, and
- S5: GENI runtime PM on/off ordering during setup is visible.

**Round fails (inconclusive)** if the trace is empty/overflowed, a required
kprobe cannot be registered, or the events do not fire (means the probe site
was inlined/wrong) — then stop and move to Tier 2 (offline diagnostic patch)
only with a new approval; **do not retry the same kprobe run**.

## 6. Required logs (archive these exact files)

| File | Command |
| --- | --- |
| `bt-trace.txt` | filtered `/sys/kernel/tracing/trace` |
| `dmesg-delta.txt` | `dmesg` after minus before |
| `interrupts-before.txt`, `interrupts-after.txt` | `/proc/interrupts` |
| `regulator-summary.txt` | `/sys/kernel/debug/regulator/regulator_summary` |
| `pm-state.txt` | `runtime_status` of `c8c000.serial` (+ `usage_count`) |
| `kprobes-armed.txt` | `cat /sys/kernel/tracing/kprobe_events` |
| `commands.txt` | verbatim commands + start/end wall clock + uptime |

## 7. Interpretation (pre-registered)

Read against the matrix in `docs/bluetooth/instrumentation-plan.md` §2.4. The
pre-registered outcomes are:

- **T-A**: pulses + `0xfc00` all show TX completion, no RX → controller never
  answered → mechanism D becomes primary; next work is rail/pulse-decode
  evidence (Tier 2 register dump + rail timing), not a Bluetooth driver patch.
- **T-B**: pulses complete, `0xfc00` TX programmed but not completed, CTS
  deasserted → mechanism C primary → the flow-control-sequencing candidate
  (`proposed-fix.md` C2) becomes justified for a **separate** build/test.
- **T-C**: no TX completion for anything → mechanism B/G primary → GENI
  transmit-path candidate (`proposed-fix.md` C3) with a register dump next.
- **T-D**: RX completion with bytes but HCI timeout → mechanism E/F → next is a
  byte-level RX capture (Tier 2), not a power or baud change.

Any other pattern: record and stop; do not improvise a new experiment in the
same session.

## 8. Abort conditions

Stop immediately, leave the device alone, and report if:

- SSH dies or the device disappears from USB (do not retry-loop);
- any kernel warning/BUG/oops appears in dmesg;
- trace buffer reports dropped events (`X events dropped`) beyond a handful;
- the trigger causes a reboot or the device stops answering within 30 s;
- the unbind/bind does not complete (echo returns error).

Recovery if the device becomes unresponsive: it is running the bt3 **boot**
image only; the production image `f94d801f…` and the staged rollback are
unchanged on disk. Recovery = power-cycle/reboot by the owner (no flash is
needed unless the owner chooses to restore the production image), then verify
USB SSH identity before anything else.

## 9. Rollback image and baseline

- Protected baseline: `ufs-production-g3.img`,
  SHA-256 `f94d801f8e17f26ff062041ab4ce4246fdb2c600e5ed5f09db18ef64ae324442`
  (`artifacts/pmos/2026-11-21-production/ufs-production-g3.img`).
- Currently installed: `ufs-production-bt3.img`,
  SHA-256 `cd8e37cd…2046ccb` (`artifacts/pmos/2026-11-21-bt/`).
- Staged on device: `/home/pmos/boot_a-rollback.img` (first 27,566,080 bytes =
  production image hash above).
- **This experiment does not require any flash or rollback**; rollback is
  listed because every hardware gate requires a named recovery path.

## 10. Owner approval gate (required, explicit)

> Approve exactly this: one runtime-only, instrumented Bluetooth bring-up
> attempt on the running GM1901 (`boot_a` = bt3 image `cd8e37cd…`) via kprobe
> events on the GENI UART and hci_qca, one unbind/bind of the serdev
> `serial0-0`, no reboot, no flash, no persistent change, evidence copied to
> `artifacts/bt-investigation/2026-11-21-kprobe/`. Stop after this single
> attempt; no retry without a new decision.

Approval must be given by the owner in-session for this specific experiment
(the approval policy currently set to "never ask" does **not** substitute for
the project's hardware-authorization rule). Until then, nothing in this
document is executed.
