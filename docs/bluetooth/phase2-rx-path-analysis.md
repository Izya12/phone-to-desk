# Phase 2 — GENI UART receive-path analysis (SE13 @ 0xc8c000, WCN3990)

Prepared 2026-11-21. Offline source analysis of the pinned kernel
`8e126dbc4044ef2cec3ebe5754ddb05faa554af6` (`v7.0.0-sm8150`).
Source files: `artifacts/ksrc/linux-8e126db/…` (verified identical to the
pinned commit by SHA-256) and the full pinned tree in the `pmos-data` volume.
No device access. Full line-level dossier: `_analysis/phase2/rx-path-dossier.md`.

Labels: **OBSERVED** (source read), **UPSTREAM** (source + link/commit),
**INFERRED** (basis stated), **UNVERIFIED**.

---

## 1. Why the RX path is the weakest link in the existing evidence

The November 21 kprobe run observed **host TX only**. Its "no response" claim
rested on the absence of `geni_se_rx_dma_unprep()` events. That function is a
bare `dma_unmap_single()` (`drivers/soc/qcom/qcom-geni-se.c:891-898`), called
both from the completion handler and from teardown. It is not a completion
counter and it has silent-loss neighbours. This document follows the whole RX
chain to determine what can and cannot be concluded.

---

## 2. Data-path map (pinned source)

| Role | Function | File:line |
| --- | --- | --- |
| Port open (per Open) | `qcom_geni_serial_startup` → `start_rx` | `qcom_geni_serial.c:1234-1250` |
| Arm RX DMA | `qcom_geni_serial_start_rx_dma` | `:872-889` |
| SG DMA prep | `geni_se_rx_dma_prep` → `geni_se_rx_init_dma` | `qcom-geni-se.c:849-863, 822-835` |
| IRQ entry | `qcom_geni_serial_isr` | `:1046-1130` |
| RX completion | `qcom_geni_serial_handle_rx_dma` | `:891-922` |
| Byte delivery | `handle_rx_uart` | `:760-820` |
| Unmap helper | `geni_se_rx_dma_unprep` | `qcom-geni-se.c:891-898` |
| Stop RX / teardown | `qcom_geni_serial_stop_rx_dma` | `:841-870` |
| Port close | `qcom_geni_serial_shutdown` | `:1161-1176` |
| Runtime PM | `runtime_suspend/resume` → wrapper `power_state` → `geni_se_resources_on/off` | `:1928-1960`, `qcom-geni-se.c:~1000+` |

RX mode is fixed: `qcom_geni_uart_data.mode = GENI_SE_DMA`; the FIFO handler is
only used by the console/poll path (`isr:1115-1124`). Therefore a normally
received byte must traverse `ISR → handle_rx_dma → handle_rx_uart`.

---

## 3. Arming and disarming across the failed sequence

OBSERVED sequence of the driver for each setup attempt
(`hci_qca.c:1764-1836`):

1. `serdev_device_close()` → `qcom_geni_serial_shutdown()` → `disable_irq`,
   `stop_tx`, `stop_rx` → `stop_rx_dma()` → cancel S-cmd, unprep if
   `port->rx_dma_addr` (trace: `rx_done` at 4225.005536 etc.).
2. `serdev_device_open()` → `uart_port_activate` → `startup()` →
   `port_setup()` (only if `!port->setup`) → **`start_rx` → `start_rx_dma`** →
   `uart_change_pm(ON)`/runtime resume → `geni_se_resources_on` (re-applies the
   default pinctrl state).
3. 2400 baud → OFF pulse → 115200 → ON pulse.
4. `qca_port_reopen()` = close (trace `rx_done` at 4225.128349) + open
   (`start_rx` again) → then `0xfc00` is written.

The 12 `rx_done` unpreps in the trace are all at close/teardown. Because
`stop_rx_dma()` only calls `geni_se_rx_dma_unprep()` when `port->rx_dma_addr`
is non-zero, **each unprep proves that a previous `start_rx_dma()` succeeded**
(`geni_se_rx_dma_prep` returned 0 and the address was stored). Two such
pre-command arms exist per attempt. The reopening immediately before the
command uses the same startup path and logs no error on failure
(`start_rx_dma` prints `"unable to start RX SE DMA"` on error; no such line is
in the captured dmesg). INFERRED, not measured: RX DMA was armed during the
2 s wait.

**The old run never probed arming.** A probe on
`geni_se_rx_dma_prep` return value is the missing measurement.

---

## 4. What a short HCI response does to this RX engine

- The RX DMA buffer is `DMA_RX_BUF_SIZE = 2048 B` (`:102`); a 20-byte vendor
  event cannot fill it.
- Completion of a short packet relies on the SE UART RX-stale timer:
  `SE_UART_RX_STALE_CNT` is programmed with `rxstale = 10 * 16 = 160` bit
  periods (`:1181,1204`, `STALE_TIMEOUT 16`, `DEFAULT_BITS_PER_CHAR 10`),
  ≈1.39 ms at 115200. When the line goes idle after the last byte the SE
  raises `RX_EOT` (or `RX_DMA_DONE` on length), the ISR calls
  `handle_rx_dma()` (`isr:1112-1113`), the driver unmaps, reads
  `SE_DMA_RX_LEN_IN` (`handle_rx_dma:906`), delivers via `handle_rx_uart`, and
  re-arms. So a normal short response *should* complete and be visible.
- No length-field or packing misbehaviour was found that would suppress a
  short packet.

---

## 5. Silent failure modes (source-verified)

1. **`RX_RESET_DONE` short-circuit.** ISR clears all status words at entry
   (`:1072-1075`), then if `dma_rx_status & RX_RESET_DONE` does
   `goto out_unlock` **before** testing `RX_DMA_DONE|RX_EOT`
   (`:1101-1102`). A completion coincident with a reset-done is dropped
   without unprep and without a log.
2. **Guards in the completion handler.** `!qcom_geni_serial_secondary_active()`
   (`:897`) and `!port->rx_dma_addr` (`:900`) return silently. If the S-cmd
   is not active (or RX was not armed), a real EOT/DONE is swallowed.
3. **Zero-length completion disarms RX.** `rx_in == 0` prints
   `"serial engine reports 0 RX bytes in!"` and returns **without re-arming**
   (`:907-910`). RX stays dead for the rest of the session. No such warning
   exists in the captured dmesg (598-line boot log and the kprobe run's
   `dmesg-after.txt`), so this path is not confirmed — but the warning is
   rate-limited-free `dev_warn`, so its absence is meaningful.
4. **AHB err bit masked.** Bit 2 of the DMA RX IRQ status is enabled as
   `AHB_ERR` (`qcom-geni-se.c:757`) but the ISR never inspects it; an AHB error
   is not reported.
5. **Parity/break paths set `drop_rx`** and discard the bytes
   (`isr:1085-1092`); a framing artefact on the first bit would discard a
   whole completion (`=drop`).
6. **Above the UART:** `ttyport_receive_buf()` drops when `SERPORT_ACTIVE` is
   not set (`serdev-ttyport.c:32-33`); `qca_recv()` returns `-EUNATCH` when
   the protocol is not registered and the caller ignores the return
   (`hci_serdev.c:290`); `hci_recv_frame()` drops when HCI is neither up nor
   initializing (`hci_core.c:2922-2926`). These are normal state guards, not
   expected to fire here, but they are silent.
7. **ISR always returns `IRQ_HANDLED`** even when it ignored everything
   (`:1129`), so an unhandled RX condition cannot be detected from statistics.

---

## 6. Which of the four collapsed explanations is still possible?

| Explanation | Status | Notes |
| --- | --- | --- |
| (a) No electrical signal at RX | **not excluded** | pad never observed; chip silence is the leading hypothesis |
| (b) Signal present but UART did not detect it | **not excluded** | would require clock/pad/pinmux fault; pinmux is correct, SE clock was programmed (TX works) |
| (c) RX detected but DMA never completed | **not excluded** | stale/done mechanism unproven for this instance; the ISR was not probed |
| (d) Data delivered but discarded by tty/HCI/QCA | **unlikely** | would have produced an unprep (no), and HCI is initializing during setup, so `hci_recv_frame` accepts |

The current evidence cannot separate (a), (b) and (c). The next experiment's
register snapshot separates them directly: `SE_DMA_RX_LEN_IN > 0` proves (c)
and excludes (a); `LEN_IN == 0` with RX armed makes (b)/(c) much less likely;
pad-level activity of GPIO46 independently checks (a).

---

## 7. IRQ, wake-up IRQ and runtime PM

- **GENI IRQ 127** (`GIC SPI 617` in `/proc/interrupts`, level) is requested by
  `qcom_geni_serial_probe` (`:1873-1878`) with `IRQF_TRIGGER_HIGH` and
  `IRQ_NOAUTOEN`; it is enabled by startup. Trace deltas were +8–10 per attempt,
  versus 3–4 TX-DMA completions plus M_CMD/S-command events. The counter cannot
  be decomposed into byte activity; an RX completion would add only a few
  counts and is indistinguishable.
- **IRQ 128** is the TLMM GPIO46 (host RX pad) dedicated wake IRQ
  (`interrupts-extended` second entry, `IRQ_TYPE_EDGE_FALLING`, `vayu`/`flame`
  use the same). `dev_pm_set_dedicated_wake_irq()` requests it with
  `IRQF_NO_AUTOEN`; it is armed only across system suspend, not during normal
  runtime. The observed +1 per cycle occurs after `geni_se_resources_off` and
  rail-off (`bt-trace-full.txt` 4234.223798–224048), i.e. a pad/power
  transition, and it must not be read as a received byte. **During the 2 s
  waits it was disabled and therefore carries zero information.**
- **Runtime PM:** during the wait the port is open → runtime active. The trace
  shows `pm_suspend`/`res_off` only after the last attempt. So runtime suspend
  did not stop the receiver during a 2 s wait. `qcom_geni_serial_startup`
  leaves `port->setup` cached from the first open; this skips only one-time
  FIFO/packing setup, never `start_rx` (`:1239-1248`).
- **Pinctrl:** the DT has only a `default` state; `geni_se_resources_on()`
  re-applies it at every open (live `pinctrl-pins` shows `c8c000.serial` /
  `qup13` on all four pins). There is no sleep state to lose RX in.
- **Wake IRQ side effect worth knowing:** `msm_gpio_irq_reqres()` calls
  `msm_pinmux_request_gpio()`, which can mux the pin to the GPIO function when
  the IRQ is *requested* (`pinctrl-msm.c:249-261,1195-1252`). The serial
  device's default pinctrl state is re-applied by `geni_se_resources_on()` on
  every open, and the live dump confirms `qup13`, so this is not a
  persisting defect — but it is an untested difference to the working
  reference DT (see `phase2-android-comparison.md` §4).

---

## 8. Post-pinned upstream RX changes (not in our kernel)

From the pinned repo history (UPSTREAM, commit ids in
`_analysis/phase2/upstream-history-dossier.md`):

| Commit | Release | Subject (short) | Relevance |
| --- | --- | --- | --- |
| `b93062b6d8a1` | v7.2 | GENI UART: fix RX DMA stall on zero-length `SE_DMA_RX_LEN_IN` | Directly addresses failure mode §5.3; candidate only |
| `0b1837c04d23` | v7.1 | RTS/flow-control fix | Would affect flow gating, not seen in trace |
| `452d6fa37ae9` | v7.1 | kfifo flush | TX-side only |
| `ca2584d841b6` | v7.1 | `PAR_EN` bit fix (`UART_RX_PAR_EN` moved bit 3→4) | Parity config; we have parity disabled |
| `4e93c65f8782` | v7.3 | write-after-close UAF | Teardown only |
| `9f168e4de5fd` | v7.1 | hci_qca consumer pwrseq for WCN39xx | Enablement for a PMU DT node, not a fix |

**Do not backport blindly.** None of these is demonstrated to fix "silent
controller"; they are falsifiable candidates that become relevant only if the
next experiment shows bytes were received (`b93062b6d8a1` first) or that RTS
state was wrong at the command (`0b1837c04d23`). Our dmesg contains no
`"serial engine reports 0 RX bytes in!"`, which weakens the zero-length
scenario but does not eliminate the reset-done path of §5.1.

---

## 9. What would settle the RX question (input to the next experiment)

Single runtime-only session, no reboot/flash:

1. `p:rx_arm qcom_geni_serial_start_rx_dma` (if symbol present) and
   `r:rx_prep geni_se_rx_dma_prep ret=$retval` — proves arming/re-arming and
   the return code, per attempt.
2. `p:isr qcom_geni_serial_isr` — counts genuine GENI interrupts and shows
   whether any occurred inside the wait windows (the decisive missing datum).
3. `p:rx_unprep geni_se_rx_dma_unprep` (as before) plus
   `p:rx_deliver handle_rx_uart bytes=$arg2` (if symbol exists) — proves a
   completion was delivered.
4. At `qca_read_soc_version` return (each `-110`), read-only register fetch:
   `SE_DMA_RX_LEN_IN (0xd54)`, `SE_DMA_RX_IRQ_STAT (0xd40)`,
   `SE_GENI_S_IRQ_STATUS (0x640)`, `SE_GENI_STATUS (0x40)`,
   `SE_GENI_DMA_MODE_EN (0x258)`; and TLMM pad levels for GPIO43–46
   (`0x3100000 + n*0x1000 + 0x4`, bit 0 = input value) plus the pad config
   register (`+0x0`, expected value for `qup13`/ds2/bias-disable) as a
   fetch-validity check.
5. IRQ counters before/after (`127`, `128`) and the port runtime status, to
   exclude reads against a suspended SE.

Decision rules:

- `LEN_IN > 0` or ISR/`rx_deliver` inside the wait → host RX lost the bytes
  → class R (software), and `b93062b6d8a1` becomes the first candidate.
- `LEN_IN == 0`, RX armed (`rx_prep ret=0`), ISR silent, GPIO46 static
  (idle high or floating, no edges) → controller never transmitted
  → class S (module side).
- GPIO46 floating/low with the module rails "enabled" → the module's I/O is
  not powered → supply/board-level class A/B/J.
- RX never armed (`rx_prep` fails or `rx_arm` absent) → class G, code-level,
  fixable.
