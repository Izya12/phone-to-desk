# Proposed fix — GM1901 WCN3990 Bluetooth (evidence-gated)

Prepared 2026-11-21. Companion: `bluetooth-timeout-root-cause.md`,
`instrumentation-plan.md`, `next-hardware-test.md`.

## Verdict: no patch is justified

**Updated 2026-11-21 12:42 after the instrumented run.** The run proved that the
host side is correct: both power pulses and the 5-byte `0xfc00` command were
shifted out of the GENI UART at the requested baud rates (0xC0 at 2400 baud,
0xFC and the command at 115200, with the expected line-rate durations),
`set_rate` returned 0 for both rates, and RTS followed the designed
flow-control sequence. The controller produced no response and no RX data.

Therefore:

- **The host-side code candidates (C2 flow-control sequencing, C3 GENI
  transmit/baud, C4 runtime-PM sequencing) are eliminated by measurement.**
  No kernel patch, no DT change and no pwrseq backport is justified.
- The failure is now localized to the **controller/module power-up path**
  (rails not actually delivered, pulse not decoded by the module, chip held in
  reset, or a missing always-on supply). None of those can be fixed by a
  software change on the host without new electrical evidence.
- The next step is owner-level hardware verification, not a v4/v5 image
  iteration. Under the anti-loop rule, no further Bluetooth bring-up should be
  run.

The candidates below are kept as a record of what was considered and why each
is now excluded; the "trigger evidence" column states what would have been
needed.

---

## C1 — controller power/pulse path (no code fix; DT/power investigation)

**Status: confirmed failure class.** The 2026-11-21 12:42 kprobe run proved the
host transmitted both pulses and the `0xfc00` command correctly (TX DMA
completions at line-rate durations, `set_rate` ret 0, RTS sequence correct) and
the controller never answered. The candidate work is hardware/DT, not a
Bluetooth driver patch, and it needs electrical evidence first:

1. Re-check the WCN3990 PMU start-up requirement against the 2026 series
   (`first VDD_IO, then the other rails`) **with measured rail timing**:
   timestamp the four `regulator_enable` calls and the pulse write. If the
   rails are enabled in the right order but with <1 ms spacing and the module
   needs more, add a delay — but only if measured, and as a **dt/board**
   question, not a core-driver patch.
2. Measure whether a rail is already on before the BT driver's bulk enable
   (e.g. enabled by the in-tree Wi-Fi/ath10k consumer or left on by the
   bootloader). If VDDXO/VDDRF/VDDCH0 are pre-enabled, VDD_IO is effectively
   last — a real violation of the documented order. The measurement is a
   kprobe on `regulator_enable` + regulator summary right after boot.
3. Only if (1)/(2) are clean: consider the module's 32.768 kHz sleep clock
   (not described anywhere on this board or on the validated hotdog/flame/vayu
   boards; treat as a last-resort hardware question, not a code change).

Regression risk: none for code; a DT timing change is low risk but needs its
own validation boot.

---

## C2 — host flow-control sequencing — **ELIMINATED by the 12:42 run** (TX completed; not CTS-gated)

**Trigger evidence**: trace shows a TX completion for both pulses, but for
`0xfc00` the bytes are programmed (`tx_prep`) and **never complete**
(`tx_done` absent), while `set_mctrl` shows RTS asserted and CTS (chip RTS)
deasserted; i.e. the host is gated by hardware flow control before the
controller has asserted CTS.

**Mechanism**: `qca_port_reopen()` ends with
`hci_uart_set_flow_control(hu, false)` (`hci_qca.c:1759`), which turns CRTSCTS
**on** (`hci_ldisc.c:319-323` → `serdev_device_set_flow_control(serdev, true)`)
*and* `ttyport_open()` already force-sets CRTSCTS on every open
(`serdev-ttyport.c:126`). The GENI driver then clears `UART_CTS_MASK`
(`qcom_geni_serial.c:1405-1408`), so the SE will not shift out the first
command until the controller asserts its RTS. If the controller is not yet
ready, every retry repeats the same deadlock.

**Smallest justified patch (sketch)**: do not re-enable host flow control
until the controller has answered the version request. Concretely, either

- (a) in `qca_port_reopen()`, keep the port open but leave flow control
  disabled, and call `hci_uart_set_flow_control(hu, false)` after
  `qca_read_soc_version()` succeeds; or
- (b) in `qca_read_soc_version()`, wrap the first `__hci_cmd_sync_ev()` with
  `hci_uart_set_flow_control(hu, true)` / `(hu, false)` — a 2-line change.

**Caveat**: this is *not* needed on the validated hotdog kernel (identical
code), so if it helps it means GM1901's controller takes longer to assert CTS
— which still points back to C1. Treat C2 as a **diagnostic fix**, not a root
cause. Risk: losing flow control during early firmware download could overflow
the controller; the patch must re-enable it immediately after the version read
and before the first firmware segment.

---

## C3 — GENI 7.0.0 transmit-path / baud programming — **ELIMINATED by the 12:42 run** (set_rate ret 0 for 2400/115200, correct pulse durations, every write TX-completed)

**Trigger evidence** (either of):
- `geni_serial_set_rate` returns an error for 2400 and/or 115200 (the
  `set_termios` caller swallows it, `qcom_geni_serial.c:1364-1366`); or
- the register dump shows `GENI_SER_M_CLK_CFG`/`SE_GENI_CLK_SEL` values that
  do not correspond to 2400/115200; or
- `tx_prep` never fires, or fires with `ret != 0`, for the pulses.

**Candidates inside this class** (apply only the one the evidence names):

1. Restore the v6.16 baud algorithm (`get_clk_div_rate()` /
   `find_clk_rate_in_tol()` with 2 %/5 % tolerance) and drop the
   `SE_GENI_CLK_SEL` write that v6.16 never did. This is a
   next-to-last-resort revert of a 7.0.0 GENI-serial rework; it affects every
   QUP UART, not only BT.
2. Make `set_termios()` propagate `set_rate()` failure instead of returning
   silently, so the next boot tells us the truth (`-EINVAL` from the divider
   check). This is instrumentation-grade and can precede any revert.

Regression risk: (1) medium (shared driver); (2) none (error propagation only,
no behaviour change on success).

---

## C4 — GENI runtime-PM sequencing across serdev close/open — **not implicated** (no runtime-PM anomaly in the trace; pulses and command transmitted after the reopen)

**Trigger evidence**: trace shows `pm_suspend`/`res_off` between the reopen and
the pulse writes, or TX programmed while `res_on` has not run; or repeated
close/open leaves the SE without re-initialisation (`port->setup` is cached,
`qcom_geni_serial.c:1239-1243`, and is never cleared in `shutdown` :1161).

**Sketch**: either force `port->setup = false` in
`qcom_geni_serial_shutdown()` so the next `startup` re-runs the SE
initialisation, or move `qca_regulator_init()`'s close/open to before the
first `hci_uart` open. Risk: medium (changes a hot path shared by other serdev
users; only one UART exists on this board, so blast radius is limited to us).

---

## Explicitly rejected "fixes"

| Proposal | Why rejected now |
| --- | --- |
| Re-add a `msleep(10)` after the power-off pulse | The delay is already present as `usleep_range(1000,10000)`, byte-identical to the validated v6.16 kernel; the 2019 patch is **not** missing. Making it deterministic is cheap but does not address a proven deficiency yet. |
| Backport the Jan-2026 WCN39xx pwrseq series | Provider half is already in the tree; consumer/DT half is not, and the legacy path already enables VDD_IO first. No demonstrated requirement by current evidence; large DT surface. |
| Add `clocks`/32.768 kHz property | No reference board (hotdog/flame/vayu/stock GM1901) describes it; the clock is assumed always-on. |
| Change rail voltages / add rails | Voltages and the four-rail set match the validated hotdog board and the in-tree references exactly. |
| `enable-gpios` / BT_EN reset sequence | This module has no BT_EN line (stock vendor node has none; WCN3990 path is pulse-based). |
| Enable BT via Android-style vendor `qcom,msm-geni-serial-hs` driver | Not mainline; no driver exists in this kernel. |
| Chase firmware (`crbtfw21.tlv`/`crnv21.bin`) | Firmware is requested only after the version read; the failure is upstream of it. |

---

## What a justified fix must look like

1. Based on the Tier-1 (or Tier-2) trace, name **one** mechanism from
   B/C/D/E/G.
2. Be the smallest change that alters that mechanism: a few lines in
   `hci_qca.c` for C2, a few lines in `qcom_geni_serial.c` for C3/C4, or a
   board/DT timing measurement for C1.
3. Keep the production UFS HS-G3 baseline intact: build a new appended-DTB-only
   or module-only image, never touch UFS, and always stage
   `/home/pmos/boot_a-rollback.img` (verified `f94d801f…`) before any write.
4. Have a falsifiable success criterion **before** the boot: e.g. "the kprobe
   trace shows `tx_done` for `0xfc00` at least once" or "`qca_read_soc_version`
   returns a valid WCN3990 product id / SOC version 0x40010200-class value".
5. Stop after one experiment if it fails; no vN+1 without new evidence.

