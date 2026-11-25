# Phase 2 — critical audit of the November 21 kprobe conclusions

Prepared 2026-11-21. Offline analysis only: no phone commands, no flash, no reboot,
no new Bluetooth attempt. Companion documents:
`phase2-power-analysis.md`, `phase2-rx-path-analysis.md`,
`phase2-android-comparison.md`, `phase2-shared-wireless-dependencies.md`,
`phase2-root-cause-ranking.md`, `phase2-next-experiment.md`.
Detailed source dossiers: `_analysis/phase2/rx-path-dossier.md`,
`_analysis/phase2/power-clocks-dossier.md`,
`_analysis/phase2/android-baseline-dossier.md`,
`_analysis/phase2/upstream-history-dossier.md`.

Labels: **OBSERVED** (raw evidence or source read in this unit/workspace),
**UPSTREAM** (source + board/link), **INFERRED** (basis stated), **UNVERIFIED**,
**FAILED** (actual attempt).

> **POST-EXPERIMENT RESOLUTION (2026-11-21, later the same day).** The
> measurement session `BT-P2-1` was executed with owner authorization. It
> found that the UART RX pad (GPIO46) was muxed to the **GPIO** function, not
> `qup13`, because the DT wake IRQ on that pin is requested by
> `dev_pm_set_dedicated_wake_irq()` and the node has no `sleep` pinctrl state —
> so the stolen pin is never restored. The host RX path was therefore
> electrically disconnected, and this document's "controller is silent / RX
> path uncertain" split is **superseded**. The one-variable fix (remove the
> wake interrupt) was then flashed and **Bluetooth works**: firmware loads,
> `QCA setup on UART is completed`, `hciconfig` UP RUNNING, LE scan finds
> devices — root cause CONFIRMED by repair. See
> [`phase2-padrx-results.md`](phase2-padrx-results.md) for the evidence chain
> (OBSERVED registers: GPIO43/44/45 CFG=0x4, GPIO46 CFG=0x0; RX armed,
> `LEN_IN=0`, no ISR for 2.03 s), corrections C12–C16, and
> [`phase2-fix1-results.md`](phase2-fix1-results.md) for the fix test. The
> analysis below is kept as the pre-experiment record.

---

## 0. What the previous run actually recorded

Source of every number below: `artifacts/bt-investigation/2026-11-21-kprobe/`
(`bt-trace-full.txt` = 300 events, `run3-output.txt`,
`run3-remote-files.txt`, `run-kprobe3.sh`). The run was runtime-only and the
device was left clean (journal 2026-11-21 12:45 entry; README of the run dir).

Probes armed (19): `qca_send_power_pulse` entry/ret, `serdev_device_write_buf`
entry/ret, `qca_enqueue`, `qca_read_soc_version` entry/ret, `geni_serial_set_rate`
entry/ret, `qcom_geni_serial_set_mctrl`, `geni_se_tx_dma_prep` entry/ret,
`geni_se_tx_dma_unprep` ("tx_done"), **`geni_se_rx_dma_unprep` ("rx_done")**,
`qcom_geni_serial_tx_empty`, runtime resume/suspend, `geni_se_resources_on/off`.

Aggregates (OBSERVED, counted from the trace):

| Event | Count | Meaning |
| --- | --- | --- |
| `serdev_device_write_buf` accepted | 16 / 16 | 12 pulse bytes + 4 HCI commands |
| `geni_se_tx_dma_prep` ret=0 | 16 / 16 | every write got a DMA mapping |
| `geni_se_tx_dma_unprep` ("tx_done") | 16 / 16 | every write completed |
| `qca_send_power_pulse` | 12 (6×OFF 0xC0, 6×ON 0xFC) | 4 attempts + 2 shutdown pulses |
| `geni_se_rx_dma_unprep` ("rx_done") | 12 | all at serdev close/teardown |
| `qca_read_soc_version` ret=-110 | 4 / 4 | four 2 s command-response timeouts |

Attempt timing (OBSERVED, monotonic trace clock):

| Attempt | init OFF byte sent | init OFF TX done | ON byte sent | ON TX done | gap initOFF-txdone→ON-write | command TX done | timeout |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 4225.007714 | 4225.012623 | 4225.022075 | 4225.022206 | **9.45 ms** | 4225.131839 | 4227.169183 |
| 2 | 4227.188? | 4227.198121 | 4227.209122 | 4227.209280 | **11.00 ms** | 4227.313781 | 4229.344762 |
| 3 | 4229.366225 | 4229.371712 | 4229.382738 | 4229.383122 | **11.03 ms** | 4229.488172 | 4231.520607 |
| 4 | 4231.5428? | 4231.548164 | 4231.559189 | 4231.559745 | **11.03 ms** | 4231.664467 | 4233.696646 |

(The table is the corrected reading of the trace; the earlier reports quoted only
"9.4 ms" and "0.13 ms" for attempt 1. The `?` marks are the `serdev_wr` entry
lines that this trace excerpt did not include; the TX-done column is exact.) TX-completion durations after submission:
0xC0 @2400 baud 4.91–5.92 ms (nominal 10 bits = 4.17 ms); 0xFC @115200
0.13–0.56 ms (nominal 86.8 µs); 5-byte HCI command 0.66 ms (nominal 434 µs).
The excess over nominal is the SE/IRQ delivery latency and varies per attempt.

---

## 1. Verdict on the earlier "controller is silent" conclusion

The earlier report's final statement was:

> "The host transmitted everything correctly, WCN3990 remained silent, and the
> remaining fault must be hardware-side."

**Verdict: partially correct, but stronger than the evidence supports.**

- The *host-side* half is well supported: submission, DMA preparation, DMA
  completion and line-rate serialization are all observed for every write, and
  the I/O pinmux is `qup13` (live `pinctrl-pins` dump, `bt-pinmux-check.txt`).
- The *controller-silent* half rests on one probe, `geni_se_rx_dma_unprep`,
  which is a `dma_unmap_single()` helper, not a completion counter
  (`drivers/soc/qcom/qcom-geni-se.c:891-898`). It is called from the completion
  handler `qcom_geni_serial_handle_rx_dma()` **and** from teardown
  `qcom_geni_serial_stop_rx_dma()`. Two silent early returns in the completion
  handler (`!qcom_geni_serial_secondary_active()` at `qcom_geni_serial.c:897`
  and `!port->rx_dma_addr` at `:900`) can swallow a real completion without
  reaching the unprep call. Therefore *absence of unprep is not proof of
  absence of an HCI response*; it is proof only that the driver's completion
  path did not reach the unmap call.
- A second, independent problem: the run never proved that RX DMA was armed
  *at the moment of the 0xfc00 wait*. The 12 unprep events at serdev closes do
  prove that `start_rx_dma()` had succeeded earlier (the unprep at `:866`
  only runs when `port->rx_dma_addr != 0`), and `startup()` re-arms RX on every
  balanced close/open, so arming *should* have happened. But that is inference,
  not measurement: no probe existed on `qcom_geni_serial_start_rx_dma`,
  `geni_se_rx_dma_prep` or the ISR, and no register was read.

**Boundary reached by the old evidence:** the host's GENI transmit *serializer*
and the driver's TX bookkeeping. Everything at or beyond the pad and everything
on the receive side is unobserved.

---

## 2. What TX-DMA completion proves and does not prove

Evidence chain measured: `serdev_device_write_buf` → `geni_se_tx_dma_prep`
(ret=0) → `geni_se_tx_dma_unprep` (called from `handle_tx_dma()` on the
`TX_DMA_DONE` interrupt, `qcom_geni_serial.c:1029-1044,1094-1098`) →
`qcom_geni_serial_tx_empty()` = 1 → `serdev_device_wait_until_sent()` returns.

- **PROVEN:** the TTY/serdev write was accepted; a DMA mapping existed; the SE
  raised the TX-DMA-done event; the driver completed the xmit buffer; the SE's
  TX FIFO was empty.
- **STRONGLY SUPPORTED:** the SE serialized the bytes at the programmed line
  rate. The measured completion delay tracks the nominal byte time
  (1 byte @2400 ≈ 4.2 ms; 1 byte @115200 ≈ 87 µs; 5 bytes @115200 ≈ 434 µs)
  plus variable IRQ latency. This is not FIFO-admission timing (which would be
  microseconds and baud-independent).
- **NOT PROVEN:** that the pad actually produced electrically valid UART
  levels. No scope/pad measurement exists. The supporting facts are indirect:
  the live pinmux shows all four UART pins owned by `c8c000.serial` with
  function `qup13`, the SE drives TX from its own shift engine, and the pad
  configuration is the same as on sibling boards.
- **NOT PROVEN:** that `set_rate()` returning 0 produced an exact baud rate.
  It proves the divider/source selection was programmed. The 7.0 GENI driver
  rewrote this path (`geni_se_clk_freq_match()` + `SE_GENI_CLK_SEL`,
  `qcom_geni_serial.c:1260-1320`) relative to the 6.17 reference; the
  timing evidence bounds the baud only loosely (±several %). An exact clock
  rate was never captured.
- **NOT PROVEN:** that the WCN3990 transistor-level decoder accepted the pulse,
  or that the chip left power-off. No chip-side evidence exists.

The 2019 upstream rationale is explicit that the pulse is decoded by an
external circuit at the WCN3990 TX pin and that the module is only enabled by
the ON pulse (`hci_qca.c:1405-1413`). Nothing in the trace observes that
circuit.

---

## 3. What "no RX-DMA completion" proves and does not prove

RX path on this kernel (source, full dossier in
`_analysis/phase2/rx-path-dossier.md`):

- RX is **always** SE-DMA (`mode = GENI_SE_DMA`); FIFO mode is only the
  console/poll path. `qcom_geni_serial_startup()` calls `start_rx` on every
  balanced open (`:1234-1250`), and close calls `stop_rx` (`:1161-1176`).
- A short response is expected to complete: the DMA buffer is 2048 B and the
  SE's UART RX-stale counter (`SE_UART_RX_STALE_CNT = 160` bit periods,
  ≈1.39 ms @115200) generates `RX_EOT`, which the ISR maps to
  `handle_rx_dma()` (`isr:1112-1113`). So "no unprep" is not explained by "the
  response was shorter than the DMA buffer".
- Silent-loss paths that do **not** log and do **not** call unprep:
  - `RX_RESET_DONE` in the ISR `goto out_unlock` before testing
    `RX_DMA_DONE|RX_EOT` (`:1101-1102`); every status word was already cleared
    at `:1072-1075`;
  - `!secondary_active` / `!rx_dma_addr` early returns (`:897,:900`);
  - a 0-byte completion prints `"serial engine reports 0 RX bytes in!"` and
    returns without re-arming (`:907-910`) — this warning is **absent** from
    the captured dmesg, which weakens (but does not eliminate) that path;
  - above the UART: `ttyport_receive_buf` drops when `SERPORT_ACTIVE` is clear;
    `qca_recv` returns `-EUNATCH` if the protocol is not registered and the
    caller ignores it; `hci_recv_frame` drops when HCI is neither up nor
    initializing.
- The ISR is the only place that can see an RX event, and the run contained
  **no ISR probe at all**. GENI IRQ 127 moved +32/+40 over the cycles
  (≈8–10 interrupts per attempt), but this cannot be decomposed: each attempt
  has 3–4 TX-DMA completions, M_CMD-done events, and S-side cancel/done
  events. An interrupt count is not a byte count and not a per-source count.
- IRQ 128 (`msmgpio 46`, the TLMM host-wake line = UART RX pad) increased by
  exactly 1 per unbind/bind. The trace shows that edge at `4234.223926`,
  i.e. **after** the last attempt, immediately after `geni_se_resources_off`
  and the rail-off, during runtime suspend. It is a pad/power-transition
  artifact (or a wake-domain event), not an HCI byte. During the 2 s waits the
  dedicated wake IRQ is disabled by design (`IRQF_NO_AUTOEN`, armed only for
  system suspend, `drivers/base/power/wakeirq.c`), so its count carries no
  information about the wait window at all.

**Proven:** no RX-DMA completion reached `geni_se_rx_dma_unprep`; RX arming is
known to work at open/close time; no 0-byte warning was logged.
**Not proven:** "the controller sent nothing", "the RX pad saw nothing", or
"GENI RX was armed during the exact 2 s window". All three are still open and
are the target of the next experiment.

---

## 4. Corrections to the earlier narrative

| # | Earlier statement | Status | Correction |
| --- | --- | --- | --- |
| C1 | "The controller is silent; D is the confirmed failure class." | **overstated** | Host TX is proven; controller silence is a *leading hypothesis*, not a measured fact. RX completion was inferred through an invalid proxy and RX arming was not measured in-window. |
| C2 | "TX DMA completion means the pulses/command left the UART correctly." | **imprecise** | It proves SE serialization at the programmed rate; pad-level electrical delivery is INFERRED, not observed. |
| C3 | "`usleep_range(1000,10000)` is only 1–10 ms, too short after the OFF pulse." | **direction correct, magnitude now measured** | OBSERVED inter-pulse gaps (end of OFF byte → start of ON byte): **9.45, 11.00, 11.03, 11.03 ms** (sleep + `set_rate`/termios work). All four attempts fail identically. The Android vendor HAL uses **50–100 ms** here and additionally a ~20 ms settle before the OFF pulse (see `phase2-android-comparison.md`), i.e. mainline's gap is 5–10× shorter. Candidate mechanism — but note the 6.17 community reference works with the same short mainline delay, so timing alone does not distinguish our unit; UNVERIFIED. |
| C4 | "Hypothesis B (wrong rail order) is rejected." | **wrong** | `regulator_bulk_enable()` in this kernel schedules one async worker per supply and waits for all (`drivers/regulator/core.c:5371-5403`); **array order is not honoured**, so VDD_IO-first is not guaranteed by the legacy path. Caveat: the same async implementation exists in v6.14–v6.17 (verified in the repo tags), so it does not distinguish our failing unit from the working reference. B is UNVERIFIED, not rejected. |
| C5 | "`set_rate` returned 0, so the baud rate is correct on the wire." | **imprecise** | Return 0 proves programming, not accuracy; the 7.0 clock-selection code differs from 6.17. Timing is consistent with the requested rates but was never measured exactly. |
| C6 | "The hotdog 6.16 configuration is validated working." | **not verifiable here** | The cited evidence lives in another project's repo, not in this workspace. The verifiable sibling reference now available is the OnePlus 7 Pro port (`TheDankMan94/oneplus7pro-postmarketos`, BT verified 2026-10-12), whose shipped kernel package declares **6.17.0**, not 7.0.0. "Same driver works elsewhere" is therefore a 6.x statement. |
| C7 | "The wakeup IRQ count is essentially no evidence; no RX edge occurred." | **correct but incomplete** | It is no evidence *during* the wait (IRQ disabled), and the single +1 occurs after rail-off. Correct conclusion, better basis now documented. |
| C8 | "No byte was received." | **unproven** | Should read: "no RX-DMA completion and no zero-byte warning were recorded". Bytes sitting in the SE RX DMA buffer are not excluded without reading `SE_DMA_RX_LEN_IN`. |
| C9 | "The /vendor/bt_wcn3990 DT proves Android needs only 3 rails and no clock/GPIO." | **correct and confirmed** | Vendor kernel `bluetooth-power.c` (LineageOS pin `9f007fac…`) enables 3 rails with `set_voltage`+`set_load`; no clock, reset or enable GPIO exists for GM1901. |
| C10 | "Host flow-control sequencing eliminated (TX not CTS-gated)." | **supported** | The 5-byte command completed at line-rate with `CRTSCTS` on, which is inconsistent with a stopped transmitter; the pulses were sent with flow control disabled as designed. |
| C11 | "The BT firmware gap is irrelevant because the failure is earlier." | **true for the failure, incomplete for the port** | Our `firmware-oneplus-guacamoleb` APKBUILD installs **no** `crnv21.bin`/`crbtfw21.tlv`. This cannot cause the 0xfc00 timeout (version read precedes firmware), but any later-stage test will fail without them. |

---

## 5. Evidence matrix (task §4 layers)

| # | Layer | Classification | Basis |
| --- | --- | --- | --- |
| 1 | BT stack submits `0xfc00` | **CONFIRMED** | `qca_enqueue`/`qca_read_soc_version` probes, 5-byte write, HCI core timeout log |
| 2 | Serdev accepts the write | **CONFIRMED** | `serdev_device_write_buf` ret=5/1 |
| 3 | GENI prepares DMA | **CONFIRMED** | `geni_se_tx_dma_prep` ret=0 (16/16) |
| 4 | GENI reports TX completion | **CONFIRMED** | `geni_se_tx_dma_unprep` 16/16, `tx_empty`=1 |
| 5 | UART shift register completes | **STRONGLY SUPPORTED** | completion is line-rate-gated, not FIFO-gated (durations above) |
| 6 | Valid waveform at host TX pad | **INFERRED** | pinmux `qup13` verified live; no electrical measurement |
| 7 | WCN3990 receives valid bits | **NOT VERIFIED** | no pad/scope data |
| 8 | WCN3990 decodes the ON pulse | **NOT VERIFIED** | no chip-side observability |
| 9 | Controller clocks/logic init | **NOT VERIFIED** | — |
| 10 | Controller transmits a response | **NOT VERIFIED** | no RX-DMA completion, but proxy limited (§3) |
| 11 | Electrical activity at host RX pad | **NOT VERIFIED** | pad not sampled; IRQ128 useless in-window |
| 12 | GENI RX engine detects data | **NOT VERIFIED** | RX armed by inference; no ISR/register data |
| 13 | RX DMA/FIFO processing completes | **INFERRED-NEGATIVE** | no unprep in-window; 12 unpreps prove arming works |
| 14 | HCI parses the response | **NOT VERIFIED** | never reached |

Software observability ends at the SE DMA-status/FIFO boundary and the pad
mux. The boundary between layer 5 and 6, and everything from 7 to 13 with the
exception of the driver's counters, is outside software.

---

## 6. What the old run *did* establish (keep these)

1. Failure is deterministic and reproducible on demand (4/4 timeouts within
   2.16–2.18 s each, every unbind/bind cycle, across boots).
2. The host TX path executes all 16 writes to DMA completion; there is no
   silent TX submission failure and no flow-control stall for the command.
3. Host flow-control state machine runs the designed sequence (RTS deasserted
   for pulses, asserted before the command).
4. `set_rate` for 2400 and 115200 succeeds and the completion timing is
   consistent with the requested rates (not a 10× baud error).
5. The SE13 I/O pins are correctly muxed to `qup13` during and after
   operation (live pinctrl dump).
6. The driver's shutdown path runs to completion: rails off, port suspended,
   `hci0` present, kprobes/tracefs cleaned.
7. The residual unknown is *not* command submission; it is downstream of the
   GENI serializer, on the module side and/or the receive side.

---

## 7. Summary for the next step

The earlier experiment converted a 14-layer problem into a 2-class problem but
claimed to have solved it. Current state, honestly stated:

- Class **S (stop at the module):** the chip never leaves power-off / never
  accepts the pulse / never answers. Evidence: everything up to layer 5 works;
  no RX completion. Missing: pad-level evidence and the chip's rail state.
- Class **R (receive-side loss):** the chip answers but the response never
  reaches HCI. Evidence: RX-completion proxy has known silent-loss paths and
  the exact in-window arming was not measured; post-7.0 upstream fixed a real
  GENI RX stall class (see `phase2-rx-path-analysis.md`). Missing: ISR,
  `SE_DMA_RX_LEN_IN`, pad evidence.

The next experiment must separate S from R and, if S, tell whether the module's
I/O is even powered (pad levels). It is specified in
`phase2-next-experiment.md`. No conclusion in this document justifies a kernel
patch, a DT change or a boot-image build yet.

---

## 8. Coverage map (required investigations A–F, hypotheses A–K)

| Required investigation | Where |
| --- | --- |
| A. Power / regulators | `phase2-power-analysis.md` §1–3, §7 |
| B. Clocks / reset | `phase2-power-analysis.md` §4; audit §2 (baud-accuracy caveat) |
| C. GENI RX path | `phase2-rx-path-analysis.md` (whole document) |
| D. Pinctrl / electrical configuration | audit §4, §6; `phase2-android-comparison.md` §5–6; live `bt-pinmux-check.txt` |
| E. Android baseline | `phase2-android-comparison.md` §1–3 |
| F. Shared Wi-Fi/BT dependencies | `phase2-shared-wireless-dependencies.md` |
| Hypotheses A–K, ranked with confidence | `phase2-root-cause-ranking.md` |
| The single next experiment | `phase2-next-experiment.md` |
| Short Russian report | `phase2-summary-ru.md` |

