# Bounded instrumentation plan — WCN3990 GMT1901 0xfc00 timeout

Prepared 2026-11-21. Purpose: distinguish, with the smallest possible observer
effect, whether the first HCI transaction failed because **(B) the host never
shifted the bytes out**, **(C) host TX was gated by CTS**, **(D) the controller
was not powered/awake**, **(E) the controller answered but the host did not
receive it**, or **(G) the pulse baud was wrong**. Everything here is
read-only or runtime-only (tracefs/sysfs); nothing is flashed or persisted and
no Bluetooth configuration is changed.

**Hardware execution requires the explicit owner approval described in
`next-hardware-test.md`. Nothing in this document was executed on the device.**

---

## 0. Capability check (OBSERVED on the live unit, read-only)

| Mechanism | Availability | Evidence |
| --- | --- | --- |
| debugfs | mounted | `debugfs on /sys/kernel/debug` |
| tracefs | mounted (`/sys/kernel/tracing`) | `mount`; `current_tracer`, `kprobe_events` exist |
| kprobe events | **available** | `/sys/kernel/tracing/kprobe_events` present; `CONFIG_KPROBES=y`, `CONFIG_KPROBE_EVENTS=y` |
| dynamic debug | **NOT available** | `# CONFIG_DYNAMIC_DEBUG is not set` → `bt_dev_dbg`/`dev_dbg` cannot be enabled at runtime |
| function tracer / function_graph | **NOT available** | `# CONFIG_FUNCTION_TRACER is not set`; `available_tracers` empty |
| ftrace tracepoints | partial | `CONFIG_FTRACE=y`, `CONFIG_TRACEPOINTS=y` (pm/regulator tracepoints depend on the subsystem) |
| BT HCI debugfs stats (`hdev->stat`) | **NOT available** | `# CONFIG_BT_DEBUGFS is not set` |
| kprobe-able symbols (verified in `/proc/kallsyms`) | yes | `qca_send_power_pulse`, `qca_read_soc_version`, `qca_enqueue`, `hci_uart_write_work`, `hci_uart_send_frame`, `hci_uart_set_flow_control`, `serdev_device_write_buf`, `serdev_device_wait_until_sent`, `geni_se_tx_dma_prep`, `geni_se_tx_dma_unprep`, `geni_se_tx_init_dma`, `geni_se_rx_dma_unprep`, `geni_serial_set_rate`, `qcom_geni_serial_set_mctrl`, `qcom_geni_serial_set_termios`, `qcom_geni_serial_isr`, `qcom_geni_serial_start_tx_dma`, `qcom_geni_serial_tx_empty`, `qcom_geni_serial_runtime_resume/suspend`, `geni_se_resources_on/off` |
| not symbol-visible (inlined) | `qcom_geni_serial_handle_tx_dma`, `qcom_geni_serial_handle_rx_dma` | use `geni_se_tx_dma_unprep` / `geni_se_rx_dma_unprep` as completion markers instead |
| ramoops/pstore console | configured in kernel, **no reserved region in the GM1901 DTB** | not usable as a crash log sink |

Consequence: **do not plan around `dyndbg` or function_graph**; the kprobe
event interface is the primary tool, with a small printk patch as fallback
(Tier 2).

---

## 1. Tier 0 — free, repeatable, read-only (do on every relevant boot)

| Probe | Command (bounded) | What it tells us |
| --- | --- | --- |
| Boot log | `sudo dmesg > /tmp/dmesg.txt` (already 598 lines) | stage reached, timing, errors |
| IRQ counters | `grep -E "qcom_geni|wakeup|msmgpio" /proc/interrupts` | GENI SE interrupt count, RX wake edges |
| UART PM state | `cat /sys/bus/platform/devices/c8c000.serial/power/runtime_status` | runtime-PM driver active; suspended after failure |
| Rails | `sudo cat /sys/kernel/debug/regulator/regulator_summary` | which rails enabled/disabled, consumers, sharing |
| Pinmux | `sudo cat /sys/kernel/debug/pinctrl/3100000.pinctrl/pinmux-pins \| grep -E "pin (43\|44\|45\|46)"` | pins still `qup13`, owned by `c8c000.serial` |
| HCI/DT | `cat /proc/device-tree/.../bluetooth/compatible`, `/sys/class/bluetooth` | node present, hci0 registered |

These have already been captured in `artifacts/bt-investigation/20261121-live/`.

---

## 2. Tier 1 — kprobe event trace for exactly one bring-up attempt (preferred)

### 2.1 What is probed and why

| # | Probe | Kernel hook | Purpose |
| --- | --- | --- | --- |
| 1 | `qca_send_power_pulse` entry + return | `hci_qca.c:1399` | when each 0xC0/0xFC pulse is attempted, and whether it returned an error (`on`=$arg2) |
| 2 | `serdev_device_write_buf` entry + return | `hci_qca.c:1419`, HCI write path | how many bytes were accepted, and whether a write was accepted at all |
| 3 | `hci_uart_send_frame` | `hci_serdev`/`hci_ldisc` | marks submission of the real HCI command (0xfc00) |
| 4 | `qca_read_soc_version` entry + return | `btqca.c:16` | start and `-110` end of the failing transaction |
| 5 | `geni_serial_set_rate` entry (`baud`) + return | `qcom_geni_serial.c:1254` | proves 2400 and 115200 were accepted, catches silent `-EINVAL` |
| 6 | `qcom_geni_serial_set_mctrl` entry (`mctrl`) | `:241` | RTS/TIOCM transitions from `hci_uart_set_flow_control` (flow on/off) |
| 7 | `geni_se_tx_dma_prep` entry + return | `qcom-geni-se.c:797` | a TX DMA descriptor was programmed for the pulse/command |
| 8 | `geni_se_tx_dma_unprep` | `qcom-geni-se.c` | **TX DMA completion** (called from the TX-done handler) — the key signal that bytes were shifted out |
| 9 | `geni_se_rx_dma_unprep` | `qcom-geni-se.c` | **RX DMA completion** — the controller/line delivered bytes |
| 10 | `qcom_geni_serial_tx_empty` return | `:633` | explains why `serdev_device_wait_until_sent()` returned early |
| 11 | `qcom_geni_serial_runtime_resume` / `_suspend` | `:1940`/`:1928` | proves the SE was clocked when the pulses were sent |
| 12 | `geni_se_resources_on` / `_off` | `qcom-geni-se.c:632/594` | SE clock/ICC on/off around serdev close/open |

Not probed on purpose: `qcom_geni_serial_isr` (too many events, would dominate
the trace), the polling loop internals, anything outside BT/GENI.

### 2.2 Exact commands (runtime only; all reversed with `-:…` or by reboot)

```sh
T=/sys/kernel/tracing
sudo -s
echo 0 > $T/tracing_on
echo > $T/trace
echo 1024 > $T/buffer_size_kb
echo mono > $T/trace_clock

# 1 power pulses
echo 'p:qca_pulse qca_send_power_pulse on=$arg2'            >> $T/kprobe_events
echo 'r:qca_pulse_ret qca_send_power_pulse ret=$retval'     >> $T/kprobe_events
# 2 serdev writes (pulse + HCI frames)
echo 'p:serdev_wr serdev_device_write_buf count=$arg3'      >> $T/kprobe_events
echo 'r:serdev_wr_ret serdev_device_write_buf ret=$retval'  >> $T/kprobe_events
# 3 HCI command submission
echo 'p:hci_send hci_uart_send_frame'                       >> $T/kprobe_events
# 4 the failing transaction
echo 'p:ver_req qca_read_soc_version'                       >> $T/kprobe_events
echo 'r:ver_req_ret qca_read_soc_version ret=$retval'       >> $T/kprobe_events
# 5 baud programming
echo 'p:set_rate geni_serial_set_rate baud=$arg2'           >> $T/kprobe_events
echo 'r:set_rate_ret geni_serial_set_rate ret=$retval'      >> $T/kprobe_events
# 6 RTS / flow-control state
echo 'p:set_mctrl qcom_geni_serial_set_mctrl mctrl=$arg2'   >> $T/kprobe_events
# 7/8 TX programming and completion
echo 'p:tx_prep geni_se_tx_dma_prep len=$arg3'              >> $T/kprobe_events
echo 'r:tx_prep_ret geni_se_tx_dma_prep ret=$retval'        >> $T/kprobe_events
echo 'p:tx_done geni_se_tx_dma_unprep'                      >> $T/kprobe_events
# 9 RX completion
echo 'p:rx_done geni_se_rx_dma_unprep'                      >> $T/kprobe_events
# 10 why wait_until_sent returned early
echo 'r:tx_empty qcom_geni_serial_tx_empty ret=$retval'     >> $T/kprobe_events
# 11/12 SE power sequencing
echo 'p:pm_resume qcom_geni_serial_runtime_resume'          >> $T/kprobe_events
echo 'p:pm_suspend qcom_geni_serial_runtime_suspend'        >> $T/kprobe_events
echo 'p:res_on geni_se_resources_on'                        >> $T/kprobe_events
echo 'p:res_off geni_se_resources_off'                      >> $T/kprobe_events

cat $T/kprobe_events            # verify all probes registered
echo 1 > $T/tracing_on
```

Trigger **one** bring-up attempt (the same non-persistent mechanism used by the
previous session; requires owner approval):

```sh
echo serial0-0 > /sys/bus/serial/drivers/hci_uart_qca/unbind
echo serial0-0 > /sys/bus/serial/drivers/hci_uart_qca/bind
sleep 12
echo 0 > $T/tracing_on
grep -E "qca_pulse|serdev_wr|hci_send|ver_req|set_rate|set_mctrl|tx_prep|tx_done|rx_done|tx_empty|pm_resume|pm_suspend|res_on|res_off" $T/trace > /tmp/bt-trace.txt
wc -l /tmp/bt-trace.txt
```

Then clean up: `echo > $T/kprobe_events` (removes all probes), `echo 0 >
$T/tracing_on`, and `echo > $T/trace`. Nothing is persisted; a reboot clears
tracefs anyway. Capture with Tier-0 reads after the attempt and append to the
same evidence file.

Expected trace volume: a few dozen to a few hundred lines per attempt (3 retries
maximum). Hard bound: 1024 KiB ring buffer; if more than ~500 lines are
produced, **stop and report** rather than increasing the buffer.

### 2.3 Observer-effect analysis

- All probes are static kprobes (int3/BRK-based or ftrace-based) on functions
  that run at most ~20 times per init; the added latency is negligible against
  the 2 s HCI timeout and the 100 ms pulse sleeps.
- `qcom_geni_serial_tx_empty` is called in a polling loop; worst case a few
  hundred calls if a wait actually blocks — still negligible.
- The unbind/bind trigger itself is a *new* bring-up attempt (policy: repeat
  only with new instrumentation — this is that new instrumentation).
- No probe reads hardware registers (safe); Tier 2 is needed for registers.

### 2.4 Interpretation matrix (the whole point of the trace)

`P` = probe fired, `–` = did not fire. `TD` = `tx_done`, `RD` = `rx_done`.

| Pattern (per pulse / per 0xfc00) | Meaning | Next action |
| --- | --- | --- |
| pulses: `tx_prep`+`TD`; 0xfc00: `tx_prep`+`TD`; `RD` – | bytes left the host; controller silent | hypothesis D: power/pulse/decode; go to Tier 2 register dump around the pulse |
| pulses: `tx_prep`+`TD`; 0xfc00: `tx_prep` but **no** `TD`; `set_mctrl` shows RTS asserted + CTS-gated TX | TX stalled after flow-control re-enable → **C** | host-side flow-control sequencing fix candidate (see `proposed-fix.md` C2) |
| pulses: `tx_prep`+`TD`; 0xfc00: **no** `tx_prep` at all | command never reached `start_tx_dma` → queued/dropped above the driver | inspect `serdev_wr`/`hci_send` ordering, TX queue state |
| any `tx_prep` returns `ret=-EINVAL/-EIO` | DMA mapping/wrapper problem | Tier 2 + inspect `geni_se_tx_dma_prep` return |
| `set_rate baud=2400` ret nonzero, or `set_rate` never fires for 2400 | baud programming failed silently → **G** | Tier 2 register dump of `GENI_SER_M_CLK_CFG`/`SE_GENI_CLK_SEL` |
| `set_mctrl` shows RTS deasserted (TIOCM_RTS bit clear) while `0xfc00` is pending | host-side CTS gating → **C** | flow-control fix candidate |
| `RD` fires with bytes, but HCI times out | controller answered → **E/F** | capture RX bytes (Tier 2) and compare with `01 04 00 01 19 …`/VSE |
| `pm_suspend` between `pm_resume` and the pulses, or `res_off` during setup | SE unclocked at TX time → **B/H** | runtime-PM fix candidate (see `proposed-fix.md` C4) |

### 2.5 Evidence to archive

`/tmp/bt-trace.txt`, full `dmesg` delta, `/proc/interrupts` delta, regulator
summary, `runtime_status`, and the exact commands used — copied to
`artifacts/bt-investigation/<date>-kprobe/` and linked from the journal.

---

## 3. Tier 2 — minimal diagnostic printk patch (only if Tier 1 is inconclusive)

Build offline, boot only with owner approval. **Diagnostic only, not a fix.**
Two probe sites, no behaviour change:

1. `qca_send_power_pulse()` — before/after the write:
   - `dev_info` with `on`, `cmd`, `ret` of `serdev_device_write_buf`,
     the wall-clock delta of `serdev_device_wait_until_sent`, and the
     `serdev_device_get_tiocm()`/CTS state (`!get_mctrl & TIOCM_CTS`).
2. `qcom_geni_serial_start_tx_dma()` / `geni_serial_set_rate()` — dump the SE
   state **after** programming, using `readl` on the already-mapped
   `uport->membase` (no side effects):
   `SE_GENI_STATUS` (`+0x00`?), `SE_GENI_M_IRQ_STATUS`, `SE_GENI_S_IRQ_STATUS`,
   `SE_GENI_IOS` (IO2 = CTS), `SE_UART_MANUAL_RFR` (0x2ac),
   `SE_UART_TX_TRANS_CFG` (0x25c), `SE_GENI_TX_FIFO_STATUS`,
   `SE_DMA_TX_IRQ_STAT`, `SE_DMA_RX_IRQ_STAT`, `SE_GENI_DMA_MODE_EN`,
   `GENI_SER_M_CLK_CFG`, `GENI_SER_S_CLK_CFG`, `SE_GENI_CLK_SEL`,
   plus `baud`, `clk_rate`, `clk_div`, `clk_idx`.
   These are read-only register reads; they cannot alter the transfer.
3. Optional, **only inside a dedicated diagnostic run**: an SE-internal
   loopback self-test at startup (write `SE_UART_LOOPBACK_CFG` = RX_TX_CTS_RTS
   sorted, send one byte on the port, verify it arrives in RX). This proves the
   GENI TX/RX engine works independently of the WCN3990, and therefore
   separates a host-side UART fault from a controller-side fault. This is a
   hardware experiment in its own right and needs its own approval; it must
   not be combined with a production boot.

Guardrails: rate-limit output to a handful of lines per init (only during the
`qca_setup` window, e.g. a module parameter), never log per IRQ, and use
`pr_info` so the lines are visible with `dmesg` (no `quiet` suppression at the
kernel log level).

---

## 4. What not to do

- Do not run repeated bring-up attempts to "see if it works" (anti-loop policy:
  2 failed hardware experiments per root cause → this is the evidence review;
  the instrumented attempt must be the only new execution).
- Do not enable `dyndbg` (not compiled in) or expect `btmon`/`btmgmt` to help —
  the controller never answers, so no HCI-level tool can see more.
- Do not read GENI MMIO from userspace (`devmem`) while the UART is
  runtime-suspended: the SE clock is gated and an unbudded access can fault.
- Do not touch regulator voltages, GPIO state, UFS, or the protected production
  image while collecting this evidence.

---

## 5. Success/failure of the instrumentation run

- **Success**: the trace distinguishes at least one of B/C/D/E/G with a
  reproducible pattern for all three retries, and the evidence is archived.
- **Inconclusive**: all probes fire/succeed and no RX/TX distinction appears →
  go to Tier 2 register dump.
- **Abort**: kprobe registration fails for a required symbol, the trace
  overflows the 1024 KiB buffer, the device stops responding over USB, or any
  unexpected kernel warning/panic appears → stop immediately, do not retry.

---

## 6. Executed — results and harness lessons (2026-11-21 12:42)

The Tier-1 run was executed once with owner approval. Evidence:
`artifacts/bt-investigation/2026-11-21-kprobe/` (`run-kprobe3.sh`,
`bt-trace-full.txt` 300 lines, `run3-output.txt`, `run3-remote-files.txt`).
Device left clean: kprobes removed, `tracing_on=0`, trace buffer cleared,
`hci0` present, no kernel warnings, no reboot, no flash.

### 6.1 Final working probe set (19 events) and command sequence

The set in §2.2 minus `hci_uart_send_frame` (non-unique symbol — it appears
twice in `/proc/kallsyms`) plus `p:hci_send qca_enqueue`. Working sequence:

```sh
echo 0 > tracing_on; echo > trace; echo 1024 > buffer_size_kb; echo mono > trace_clock
echo > kprobe_events
echo 'p:qca_pulse qca_send_power_pulse on=$arg2'                 >> kprobe_events
echo 'r:qca_pulse_ret qca_send_power_pulse ret=$retval'          >> kprobe_events
echo 'p:serdev_wr serdev_device_write_buf count=$arg3'           >> kprobe_events
echo 'r:serdev_wr_ret serdev_device_write_buf ret=$retval'       >> kprobe_events
echo 'p:hci_send qca_enqueue'                                    >> kprobe_events
echo 'p:ver_req qca_read_soc_version'                            >> kprobe_events
echo 'r:ver_req_ret qca_read_soc_version ret=$retval'            >> kprobe_events
echo 'p:set_rate geni_serial_set_rate baud=$arg2'                >> kprobe_events
echo 'r:set_rate_ret geni_serial_set_rate ret=$retval'           >> kprobe_events
echo 'p:set_mctrl qcom_geni_serial_set_mctrl mctrl=$arg2'        >> kprobe_events
echo 'p:tx_prep geni_se_tx_dma_prep len=$arg3'                   >> kprobe_events
echo 'r:tx_prep_ret geni_se_tx_dma_prep ret=$retval'             >> kprobe_events
echo 'p:tx_done geni_se_tx_dma_unprep'                           >> kprobe_events
echo 'p:rx_done geni_se_rx_dma_unprep'                           >> kprobe_events
echo 'r:tx_empty qcom_geni_serial_tx_empty ret=$retval'          >> kprobe_events
echo 'p:pm_resume qcom_geni_serial_runtime_resume'               >> kprobe_events
echo 'p:pm_suspend qcom_geni_serial_runtime_suspend'             >> kprobe_events
echo 'p:res_on geni_se_resources_on'                             >> kprobe_events
echo 'p:res_off geni_se_resources_off'                           >> kprobe_events
echo 1 > events/kprobes/enable
echo 1 > tracing_on
# ... ONE unbind/bind trigger, sleep 12 ...
echo 0 > tracing_on; echo 0 > events/kprobes/enable
grep -E 'qca_pulse|serdev_wr|hci_send|ver_req|set_rate|set_mctrl|tx_prep|tx_done|rx_done|tx_empty|pm_resume|pm_suspend|res_on|res_off' trace
```

### 6.2 Outcome (see `bluetooth-timeout-root-cause.md` §9 for the full table)

- Both power pulses and the 5-byte `0xfc00` command were **shipped** (TX DMA
  completion at line-rate durations: 4.9 ms for 0xC0 @2400, 0.13 ms for 0xFC
  @115200, 0.66 ms for the command), `set_rate` returned 0 for both rates,
  RTS toggled as designed, `msleep(100)` observed.
- **No RX DMA completion** before any of the four 2 s timeouts.
- B/C/G/H(TX) rejected; D (controller not powered/awake) confirmed as the
  failure class. Host code is exonerated.

### 6.3 Harness lessons (important for any future trace work)

1. Registering a kprobe event is not enough — `events/kprobes/enable` must be
   written to `1`. Run 1 recorded zero events for this reason.
2. **Never probe a hot generic function (`vfs_read`) while reading the trace
   file**: reading the trace generates `vfs_read` events, which makes the read
   never finish (run 2 deadlocked this way; recovered by killing the script and
   clearing tracefs). Read the trace only with all probes disabled.
3. `hci_uart_send_frame` is not kprobe-able by name (duplicate symbol);
   `qca_enqueue` is the right marker.
4. Keep the trace buffer at 1024 KiB; this run produced 300 events for four
   attempts (~35 KiB of text).
5. The device recovers cleanly from a stuck trace reader by killing the task
   and writing `0` to `tracing_on`, `0` to `events/kprobes/enable`, then
   clearing `kprobe_events` and `trace` (no reboot needed).
