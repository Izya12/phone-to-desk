# Bluetooth timeout root-cause assessment — GM1901 / WCN3990 / kernel 7.0.0-sm8150

> **CORRECTION 2026-11-21 (later the same day).** The BT-P2-1 measurement
> session found the actual cause: the UART **RX pad (GPIO46) is muxed to the
> GPIO function**, not `qup13`, because our DTB requests the pin as a wake IRQ
> while providing only a `default` pinctrl state; the pinctrl core then treats
> every `geni_se_resources_on()` re-apply as a no-op, so the pad is never
> restored. Hardware registers: GPIO43/44/45 CFG=0x4 (`qup13`), GPIO46 CFG=0x0
> (GPIO). Therefore the statement below that "the failure is not at the host
> RX path" is superseded — host RX was never connected. Evidence and the
> prepared one-variable fix: [`phase2-padrx-results.md`](phase2-padrx-results.md).
> This document is kept unchanged as the pre-experiment record.

Prepared 2026-11-21. Companion documents:
`wcn3990-initialization-analysis.md` (state machine),
`gm1901-dt-comparison.md` (device tree),
`instrumentation-plan.md` (decisive measurement),
`proposed-fix.md`, `next-hardware-test.md`.

Labels: **OBSERVED**, **UPSTREAM**, **INFERRED**, **UNVERIFIED**, **FAILED**.

Executive conclusion (short): the failure is **not** at the "command
submission" layer and **not** in the Bluetooth/QCA driver logic. The host
accepted and timed out HCI `0xfc00` (2 s command-response timer, `-110` =
`-ETIMEDOUT`). Everything before the first HCI transaction is software-success
but **hardware-unverified**, and the kernel contains several silent failure
points. On the present evidence the leading root-cause class is *the controller
was not powered/awake (power-on pulse not effective) and host TX was then gated
by CTS*, with a secondary class of *7.0.0 GENI-UART TX-path regression*. The
evidence is **not sufficient** to name one mechanism, so no fix is proposed as
justified; the single next step is the instrumented experiment in
`instrumentation-plan.md`. Details and the elimination work follow.

> **UPDATED 2026-11-21 12:42 — the instrumented kprobe run was executed and is
> decisive. The host TX path is exonerated: both power pulses and the 5-byte
> `0xfc00` command were actually shifted out at the correct baud rates
> (measured: 0xC0 at 2400 baud ≈4.9 ms, 0xFC at 115200 ≈0.13 ms, command
> ≈0.66 ms), `set_rate` returned 0 for 2400 and 115200, and RTS toggled exactly
> as designed. No RX DMA completion occurred before any of the four 2 s
> timeouts and no byte was received. **The controller is silent: hypotheses
> B/C/G/H(TX) are REJECTED; D (controller not powered/awake or not booting) is
> the confirmed failure class.** See §9 for the trace. Consequently no kernel
> or DT patch is justified; the remaining verification is electrical
> (rail/pad measurement on the module), outside autonomous scope.**

---

## 1. The exact `0xfc00` path (source-verified)

| Question | Answer | Source |
| --- | --- | --- |
| Which caller? | `qca_setup()` → `qca_read_soc_version()`; called once before any firmware work, on every retry | `hci_qca.c:1986`, `btqca.c:16` |
| Is it the Qualcomm version read? | Yes. Opcode `EDL_PATCH_CMD_OPCODE = 0xFC00`, one parameter byte `EDL_PATCH_VER_REQ_CMD = 0x19` → wire bytes `01 00 fc 01 19` | `btqca.c:39-41`, `btqca.h:8,12` |
| Transport format | H4: `01` = HCI_COMMAND_PKT, then LE opcode, then plen, then params | `hci_h4.c`, `qca_enqueue` `hci_qca.c:894` |
| Expected response | vendor event `HCI_EV_VENDOR` (0xff) carrying `struct edl_event_hdr` (`cresp=0`, `rtype=EDL_APP_VER_RES_EVT`) followed by 16-byte `struct qca_btsoc_version`; total skb len 20. (WCN3991+ would use Command Complete instead; WCN3990 uses VSE.) | `btqca.c:23-68`, `btqca.h:103-114` |
| Timeout that fires | HCI **command-response** timer: `hci_cmd_work` arms `hdev->cmd_timer` with `HCI_CMD_TIMEOUT = 2 s`; `hci_cmd_timeout` prints `command 0x%4.4x tx timeout` and cancels the sync with `ETIMEDOUT` | `hci_core.c:4138-4163`, `:1462-1482`; `hci.h:486` |
| Meaning of `-110` | `-ETIMEDOUT` from `hci_cmd_sync_cancel_sync()` — **not** a UART/transport timeout, **not** `-ETIMEDOUT` from the GENI driver | `hci_core.c:1472`, `btqca.c:42-47` |
| Is it a TX-completion or a response timeout? | Response timeout. The transport path returned success; no HCI event of any kind arrived within 2 s | OBSERVED dmesg |
| Would a wrong/malformed response look like this? | No for the common cases: a VSE with wrong header/length would print `QCA Version size mismatch` or `QCA Wrong packet received` (`btqca.c:49-63`); neither appears. An unrelated event type would leave the sync waiting → same timeout as no response | `btqca.c:49-63` |
| Firmware involved? | No. `firmware-name` strings are read from DT at probe but `request_firmware()` is only called from `qca_uart_setup()` (`btqca.c:766`, requests at :582/:590), which runs **after** the version read (`hci_qca.c:2024`). The failure is upstream of firmware stage S17 | source-verified |

Timing (OBSERVED, `dmesg-full.txt`):
`6.023345 setting up wcn399x` → `8.166869 command 0xfc00 tx timeout`
= 2.143524 s, of which 2.000 s is the HCI command timer, leaving
**143.5 ms** for the entire power-on sequence and command submission.
`Retry BT power ON:0` follows at 8.184518 (17.6 ms later).

---

## 2. What is proven about the host side

1. **DT → serdev → GENI → hci0 works** (OBSERVED): `ttyHS0` at 0xc8c000,
   irq 127, serdev `serial0-0`, `hci0` registered, driver reaches
   `setting up wcn399x`.
2. **Pins are correctly muxed** (OBSERVED): GPIO43–46 owned by
   `c8c000.serial`, function `qup13`, after the failed attempt.
3. **All four WCN3990 rails are acquired and switched during setup**
   (OBSERVED via regulator summary + rebind trace): vddio = PM8150 L1
   (752 mV), vddxo = L7 (1.8 V), vddrf = PM8150L L2 (1.304 V), vddch0 = L11
   (3.0–3.312 V). They are enabled by the driver (they are off now, after the
   driver's shutdown) and shared with the in-tree Wi-Fi node.
4. **Enable order is VDD_IO first** (UPSTREAM): `regulator_bulk_enable()` walks
   the array in order and the WCN3990 array is
   `{vddio, vddxo, vddrf, vddch0}` (`hci_qca.c:2121-2130`). The 2026 pwrseq
   series' requirement "VDD_IO first, then the others" is therefore already
   respected, although without an explicit inter-rail delay.
5. **The pulse code and the historical delay fix are present** (UPSTREAM):
   see §5.
6. **The GENI SE produced interrupts** (OBSERVED): IRQ 127 count 74 since boot
   across the boot-time and the 81 s manual attempt; IRQ 128 (TLMM 46 wake)
   count 2. This proves SE interrupt activity, not which source.
7. **The UART is runtime-PM managed and currently suspended** (OBSERVED):
   `c8c000.serial/power/runtime_status = suspended`.

Not proven: whether the pulse bytes left the pad, whether CTS was asserted
when `0xfc00` was queued, whether the controller was powered, whether it
answered.

---

## 3. Competing hypotheses (the A–H set from the brief)

| ID | Hypothesis | Verdict | Basis |
| --- | --- | --- | --- |
| A | HCI command never submitted | **REJECTED** | `qca_enqueue`/`hci_uart_write_work` path has no error; HCI core armed the 2 s timer (which only happens after `send()` returned success) |
| B | Queued but never transmitted | **OPEN (leading class)** | `serdev_device_write_buf` returns bytes buffered, not sent; TX completion is never verified; `wait_until_sent` result discarded; GENI ISR ignores TX AHB errors |
| C | Transmission blocked by CTS | **OPEN (leading class)** | `qca_port_reopen`/`ttyport_open` turn CRTSCTS **on**; GENI clears `UART_CTS_MASK` when CRTSCTS (`qcom_geni_serial.c:1405-1408`) so TX waits for CTS; no log, no UART-level timeout |
| D | Transmitted but controller not powered/awake | **OPEN (leading class)** | pulse delivery unverified; no chip-side evidence; CTS gating makes D and C observationally identical |
| E | Controller answered, host did not receive | **OPEN (secondary)** | RX path uses SE DMA; a lost/never-completed RX DMA is silent (`handle_rx_dma:891` logs only a 0-byte warning); no evidence for or against |
| F | Response malformed/discarded | **UNLIKELY** | would produce `QCA Wrong packet received` / size mismatch, absent; any event of another type would still be a different code path, not a plain timeout |
| G | Host/controller used incompatible UART speeds | **OPEN (secondary)** | 7.0.0 moved baud programming into `geni_serial_set_rate()` and added a `SE_GENI_CLK_SEL` write; a wrong 2400-baud pulse is silent. No `set_rate` error appears in dmesg, so the loud failure branch did not fire |
| H | Response lost by IRQ/DMA/flow-control handling | **OPEN (secondary)** | same silent-failure surface as B/C/E |

Note on E/F: `qca_read_soc_version()` for WCN3990 waits for **vendor event
0xff**. A controller that answered with Command Complete (0x0e) instead would
not satisfy the wait and would still time out — but the same chip revision 21
on hotdog answers with VSE under the identical driver, so this is not treated
as a live hypothesis.

---

## 4. Ranked assessment

| # | Mechanism | Evidence for | Evidence against | Confidence | Decisive measurement |
| --- | --- | --- | --- | --- | --- |
| 1 | **Controller did not boot from the power pulses (D), with CTS-gated TX (C) as the immediate blocker for `0xfc00`** | identical pulse/driver code as hotdog; hotdog needs bootloader-applied DTBO; GM1901 boots dtbo-erased; no chip response at any stage; CRTSCTS on before first command | DT and rail mapping match hotdog; rails measured enabled; GENI activity exists | INFERRED, medium-low | kprobe TX-done + CTS/RTS state; loopback test; power-rail current not available |
| 2 | **7.0.0 GENI UART TX path regression (B/G/H)** — host never actually shifts bytes (runtime-PM resource sequencing, baud/`SE_GENI_CLK_SEL` rewrite, DMA completion handling) | driver was rewritten vs the validated v6.16 baseline (30 hunks; runtime PM, `geni_serial_set_rate`, `SE_GENI_CLK_SEL`); the UART has never been exercised on this board/kernel; failures are silent by design | no error line at all; v6.16 uses the same SE-DMA model; other upstream boards use the same 7.0.0 code | INFERRED, medium-low | kprobe `geni_se_tx_dma_prep` + `qcom_geni_serial_handle_tx_dma`; TX FIFO/status dump |
| 3 | **Wrong pulse baud (G)** — 2400 programmed incorrectly by the new `set_rate`/clock-selector code, so the OFF pulse is not decoded | 7.0.0-only `SE_GENI_CLK_SEL` write and different divider algorithm; pulse decode is baud-sensitive by design | `geni_se_clk_freq_match` divider math is accurate for 2400; no `dev_err`; same path also sets 115200 (if broken there, both pulses die, still consistent) | INFERRED, low-medium | kprobe `geni_serial_set_rate` args/ret + register dump of `GENI_SER_M_CLK_CFG` |
| 4 | **Host RX failure (E)** — controller responds but GENI RX DMA/IRQ broken | RX is also SE-DMA and also silent | no RX-DMA "0 bytes" warnings; TX-side failures already explain the observation | UNVERIFIED, low | kprobe `qcom_geni_serial_handle_rx_dma`/`handle_rx_uart` |
| 5 | **Rail sequencing/timing (5)** — VDD_IO-first satisfied in array order but with no delay, or a rail was pre-enabled by another consumer so VDDIO effectively came last | 2026 series explicitly documents a required WCN399x power-up order | array order is correct; single-bulk-enable is the long-standing upstream mechanism for this exact chip; hotdog works identically | UNVERIFIED, low | regulator enable timestamps (kprobe `regulator_enable`) vs pulse time |
| 6 | **Missing 32.768 kHz clock / extra rail** | the pwrseq model has a clock unit; `susclk` is NULL here | hotdog/flame/vayu also omit clocks; stock DT omits them too; module clock assumed always-on | UNVERIFIED, very low | DT/power measurement (out of scope autonomously) |
| 7 | **Missing firmware / NVM** | none | not reached; names only requested after version read; revision-21 files exist in the stock partition and hotdog uses the same | **RULED OUT** | – |
| 8 | **DT wrong** | none | property matrix matches validated hotdog node; mux verified live | **RULED OUT as leading cause** | – |

Root-cause statement (honest form): *The controller never produced a response
to its first HCI transaction. The failure lies between "pulse byte handed to
the GENI UART" and "bytes on the TX pad / controller booted", and the kernel's
current logging cannot distinguish these. The most probable causes are (1) the
power-on pulse sequence not bringing the controller up on this boot
configuration, and (2) a 7.0.0 GENI UART transmit-path defect that silently
prevents the bytes from leaving, with CTS gating turning either into a hard
timeout. The single most valuable next measurement is whether GENI TX DMA
completions occur for the two pulse bytes and for `0xfc00`.*

---

## 5. Historical regression check — the 2019 power-off delay patch

Patch: “Bluetooth: hci_qca: Add delay after power-off pulse”, Matthias
Kaehlcke, 2019-02-25,
<https://lists.openwall.net/linux-kernel/2019/02/25/1183>. It documents exactly
our symptom signature (`setting up wcn3990` → `command 0xfc00 tx timeout` →
`Reading QCA version information failed (-110)`) and adds `msleep(10)` after
the power-off pulse so the controller has time to shut down before the
power-on pulse.

Findings:

1. **The fix is present** in the pinned kernel, in `qca_send_power_pulse()`
   (`hci_qca.c:1428-1432`): after restoring flow control, `msleep(100)` for the
   ON pulse and `usleep_range(1000, 10000)` for the OFF pulse. (The merged
   upstream form uses `usleep_range`, not the original `msleep(10)`.)
2. **It is executed in the GM1901 path**: `qca_regulator_init()` sends the OFF
   pulse at 2400 baud (`hci_qca.c:1796-1797`) and every retry repeats it via
   `qca_power_shutdown()` (`:2214`).
3. **The original guarantee degraded**: the patch's intent was "≥10 ms";
   `usleep_range(1000, 10000)` only guarantees "≥1 ms" (timer slack may wake
   it just after 1 ms). Under load or on a slow PMU this could be shorter than
   the controller needs.
4. **Could timing/scheduling negate it?** Yes in principle: the delay is a
   scheduler sleep with a 1–10 ms range; the *measured* setup budget
   (143.5 ms total, including two 100 ms waits' worth of allowances) shows the
   OFF-pulse wait returned almost immediately, so the effective inter-pulse
   gap here was ≈1 ms of `usleep` plus a few tens of milliseconds of serdev
   open/close work — not a deterministic 10 ms. However:
   - the identical code is on the hardware-validated hotdog kernel (v6.16
     `qca_send_power_pulse()` is byte-identical), so this alone cannot be the
     differentiator;
   - our failure is 100 % reproducible over 5 attempts per boot, which is not
     the "often fails at boot" pattern of the 2019 bug.
   Conclusion: **present and executed, plausible as a contributing timing
   factor, not sufficient as a root cause.** It is cheap to make deterministic
   later (`msleep(10)`), but not before the instrumented evidence exists.
5. **Related unaddressed timing issues** found in the same function:
   `serdev_device_write_buf()` result is only checked for `< 0` (a 0-byte
   “accepted” write is treated as success); `serdev_device_wait_until_sent()`
   result is discarded; the pulse is considered sent as soon as it is buffered.
   These are the actual silent failure points, and they are what the
   instrumentation plan targets.

---

## 6. January 2026 WCN399x power-sequencing series — status and relevance

Series: “Bluetooth, wifi, arm64: extend WCN driver to support WCN399x device”,
Dmitry Baryshkov. Revisions and final state (lore.kernel.org search):

| Revision | Date | Contents |
| --- | --- | --- |
| v1 | 2025-12-30 | 14 patches (PMU binding, `power: sequencing: qcom-wcn` WCN39xx support, ath10k, Bluetooth, sm8150 uart13, 5 board conversions) |
| v2 | 2026-01-06 | 14 patches, split PMU schema, `vddrfa1p3→vddrf` rename |
| v3 | 2026-01-19 | 8 patches — “dropped patches accepted by maintainers”; remaining: 2 Bluetooth patches, ath10k pwrseq, 5 DT conversions (qrb2210-rb1, qrb4210-rb2, sda660-ifc6560, sdm845-db845c, sm8150-hdk) |
| **v4 (final applicable)** | 2026-03-10/11 | **2 patches**: “Bluetooth: qca: fix ROM version reading on WCN3998 chips”, “Bluetooth: qca: enable pwrseq support for WCN39xx devices” |
| follow-up RFC | 2026-03-27 | sdm845-oneplus/Google DT conversion to pwrseq (David Heidelberg) |

Status against the **pinned kernel v7.0.0-sm8150** (source-verified):

- **Provider side merged**: `drivers/power/sequencing/pwrseq-qcom-wcn.c`
  contains `pwrseq_wcn3990_of_data` (vregs `vddxo/vddrf/vddch0/vddch1`,
  `has_vddio = true`, BT/WLAN targets, clock unit). The PMU binding and
  `sm8150.dtsi` `uart13` node are present too.
- **Consumer side NOT present**: `qca_serdev_probe()` still routes WCN399x to
  the legacy `qca_init_regulators()` path (`hci_qca.c:2450-2492`), and
  `qca_power_shutdown()` still sends the OFF pulse inside the WCN399x switch
  branch (`:2214`), i.e. the pre-v3/v4 code shape. `sm8150-hdk.dts` in this
  tree has no wcn3990/pwrseq nodes, so the v3 DT conversions are also absent.
  → The v4 Bluetooth patches are **not in our kernel**.
- pmOS/OnePlus boards do not model a `qcom,wcn3990-pmu` node at all, so even a
  backport of the v4 driver patches would be inert without DT work.

Relevance to our failure: **none demonstrated.** The legacy path already
enables VDD_IO first (array order), and the series adds no change to the power
pulse, the GENI UART, or the first HCI command. The only conceptual gain is a
formal PMU/rail model and an optional clock unit. Backporting is **not
justified** by the current evidence; it is a long-term modelling improvement
for this board (would need: PMU node in the PMIC tree, BT node conversion,
driver v4 patches, and re-validation).

---

## 7. What would change the ranking

| Observation | Re-ranking |
| --- | --- |
| TX-done kprobe fires for both pulses and for `0xfc00`, no RX-done | → D (controller not booting) becomes primary; check pulse decode/baud and rails |
| TX-done fires for pulses but not for `0xfc00`, CTS deasserted | → C primary; smallest fix is host-side flow-control sequencing |
| No TX-done for any of them | → B/G (host TX path) primary; compare 7.0.0 GENI programming against v6.16 |
| RX-done fires with bytes but HCI still times out | → E/F; inspect packet framing/event type |
| RX FIFO receives nothing while TX completes | → D/E boundary; controller silent |

---

## 8. Evidence index

- Boot/DTB/state: `artifacts/bt-investigation/20261121-live/` (dmesg-full.txt,
  identity.txt, sysfs-state.txt, regulator-summary.txt, proc-interrupts.txt,
  bt3-appended.dtb)
- Earlier captures: `artifacts/pmos/2026-11-21-bt/` (verify-bt*-01.txt,
  bt-power-diag.txt, bt-rebind-trace.txt, bt-pinmux-check.txt)
- Upstream diff vs the validated hotdog kernel:
  `docs/bluetooth/_analysis/upstream-616-vs-700-diff.md` (+ raw mirrors and
  per-file diffs in `_analysis/tmp/`)
- Hotdog working configuration: `docs/bluetooth/_analysis/hotdog-working-bt-dt.md`
- 2019 patch: <https://lists.openwall.net/linux-kernel/2019/02/25/1183>
- 2026 series: <https://lkml.iu.edu/hypermail/linux/kernel/2601.2/02221.html>
  (v3 cover), v3 patch 1: `…/2601.2/02242.html`; final v4 on lore:
  `20260311-wcn3990-pwrctl-v4-*@oss.qualcomm.com`

---

## 9. Instrumented run result — OBSERVED, decisive (2026-11-21 12:42)

One owner-approved runtime-only kprobe run (`artifacts/bt-investigation/2026-11-21-kprobe/`,
scripts `run-kprobe3.sh`, raw trace `bt-trace-full.txt`, console `run3-output.txt`).
The host ran one unbind/bind bring-up cycle (4 command attempts, 4225.0 → 4233.7 s
uptime) with 19 kprobes covering the QCA pulse/write path and the GENI TX/RX DMA
path; the failure reproduced identically.

### 9.1 What the trace proves (per attempt, all four identical)

| Observation (trace event) | Value | Meaning |
| --- | --- | --- |
| `qca_pulse on=0x0` (OFF pulse) | at 2400 baud (`set_rate baud=0x960 ret=0`) | power-off pulse issued |
| `serdev_wr count=0x1` → `tx_prep len=0x1 ret=0` → `serdev_wr_ret ret=1` | accepted 1 byte | pulse handed to GENI |
| `tx_done` (`geni_se_tx_dma_unprep`) | **+4.9 ms** after the write | completion gated by the line rate → the 0xC0 byte was shifted out at 2400 baud |
| `tx_empty ret=1`, `qca_pulse_ret ret=0` | +9.4 ms | OFF pulse completed, no error |
| `set_rate baud=0x1c200 ret=0`, `qca_pulse on=0x1` | 115200 | power-on pulse at init speed |
| `tx_done` after ON write | **+0.13 ms** | 0xFC byte shifted out at 115200 |
| `qca_pulse_ret` | +106 ms after write | `msleep(100)` observed |
| `qca_port_reopen`: `set_mctrl 0x0`, `rx_done`(unprep), `set_rate 115200`, `set_mctrl 0x6` | – | port reopened, RTS asserted (0x6 = TIOCM_RTS set) |
| `ver_req` (`qca_read_soc_version`), `hci_send` (`qca_enqueue`) | 4225.128769 / 4225.131150 | HCI 0xfc00 queued |
| `serdev_wr count=0x5` → `tx_prep len=0x5 ret=0` → `serdev_wr_ret ret=5` | accepted 5 bytes | full H4 frame |
| `tx_done` after command write | **+0.66 ms** | `01 00 fc 01 19` shifted out at 115200 |
| `rx_done` between command TX and timeout | **NONE** | no byte ever arrived from the controller |
| `ver_req_ret ret=-110` | +2.04 s | HCI command-response timeout |

RTS/flow-control sequencing also matches the design: `mctrl=0x6` (RTS asserted)
before HIC writes, `0x2`/`0x0` (RTS deasserted) during pulses and shutdown.
`set_rate` succeeded for both 2400 and 115200 (the 7.0.0 silent-error branch
never fired), and the measured pulse durations match the requested baud rates
to better than 20 %.

### 9.2 Hypothesis status after the run

| Hypothesis | Status | Evidence |
| --- | --- | --- |
| B queued but not transmitted | **REJECTED** | TX DMA completion for both pulses and the command |
| C blocked by CTS | **REJECTED as the timeout cause** | the command was transmitted; a CTS-gated TX would not complete |
| G wrong pulse baud/shape | **REJECTED at API/timing level** | `set_rate` ret 0 for 2400/115200; pulse durations 4.9 ms/0.13 ms match the bauds |
| H lost by IRQ/DMA handling (TX side) | **REJECTED** | TX completions observed for every write |
| E controller answered, host lost it | **UNLIKELY** | no RX DMA completion at all before the timeout; the RX path was armed and is exercised on each shutdown (`rx_done` unprep) |
| F malformed response | **REJECTED** | no bytes received |
| **D controller not powered/awake/not booting** | **CONFIRMED failure class** | host transmitted everything; controller produced no response and (essentially) no RX-line activity (TLMM-46 wake edge +1 over 4 attempts) |

### 9.3 Consequence

The two 2019-era power pulses are on the wire with the correct values, order,
baud rates and inter-pulse delays, and the first HCI command follows correctly.
The WCN3990 nevertheless does not answer. The remaining possible causes are all
on the module/power side and cannot be separated by software observation:

1. the four rails are *enabled in the PMIC* but not actually delivered to the
   module (population/connection/rail-set issue on this board revision);
2. the module's power-pulse decoder does not start the chip (e.g. pulse
   level/shape at the pad, or a missing always-on supply such as the 32.768 kHz
   sleep clock);
3. the chip is held in reset by a signal not modelled in the current DT.

Verifying any of these requires electrical access (module pad/rail measurement)
or a stock-Android baseline on the same unit — both owner-level hardware work,
not a kernel patch. This is why `proposed-fix.md` states that no code change is
justified, and why no further autonomous Bluetooth bring-up should be run.
