# WCN3990 initialization state machine — GM1901, kernel 7.0.0-sm8150

Prepared 2026-11-21. Offline source analysis + bounded read-only device queries.
Labels: **OBSERVED** (this unit), **UPSTREAM** (source/board), **INFERRED** (basis
stated), **UNVERIFIED**, **FAILED** (actual attempt).

Pinned artifacts used throughout:

| Item | Value | Source |
| --- | --- | --- |
| Kernel tree | `v7.0.0-sm8150`, commit `8e126dbc4044ef2cec3ebe5754ddb05faa554af6`, pkgrel 3, build `#4-postmarketos-qcom-sm8150` 2026-11-20 09:01:17 UTC | `manifests/sources.lock`; live `/proc/version` |
| Extracted source mirror (this analysis) | `artifacts/src/kernel-7.0.0-sm8150/` (BT, TTY/serdev, GENI, pinctrl-core, DTS, bindings) | copied from `/data/ksrc-full` in the `pmos-data` volume |
| Boot image in `boot_a` now | `ufs-production-bt3.img`, SHA-256 `cd8e37cd9785f8a0cac871c163bf835b3d0ad1c95e6a486ca3cdac8982046ccb` | `Get-FileHash`; matches the reported `cd8e37cd` prefix |
| Appended DTB (bt3) | 98,525 B, SHA-256 `392226ba3caef95d80fac582e158fb28263991192217b750ef385d15e79d3301` | `artifacts/bt-investigation/20261121-live/bt3-appended.dtb` |
| Protected production image | `ufs-production-g3.img`, SHA-256 `f94d801f8e17f26ff062041ab4ce4246fdb2c600e5ed5f09db18ef64ae324442` | `artifacts/pmos/2026-11-21-production/` |
| Live boot dmesg | 598 lines, saved verbatim | `artifacts/bt-investigation/20261121-live/dmesg-full.txt` |

The running system is the same boot that produced `verify-bt3-01.txt`
(OBSERVED: uptime 1498 s vs 174 s in the archived capture, same build, same
`hci0`). No new Bluetooth bring-up was triggered for this investigation.

---

## 1. Where the code is

| Layer | File (mirror) | Key symbols:line |
| --- | --- | --- |
| DT → serdev | `drivers/tty/serdev/core.c` | `serdev_drv_probe` ~:400, `serdev_device_open` :148, `serdev_device_write_buf` :227 |
| serdev → tty | `drivers/tty/serdev/serdev-ttyport.c` | `ttyport_open` :95, `ttyport_write_buf` :75, `ttyport_open` forces CRTSCTS :126 |
| tty → HCI serdev glue | `drivers/bluetooth/hci_serdev.c` | `hci_uart_open` :114, `hci_uart_register_device_priv` :303 |
| HCI UART ldisc-level helpers | `drivers/bluetooth/hci_ldisc.c` | `hci_uart_set_flow_control` :311, `hci_uart_setup` :392 |
| Qualcomm driver | `drivers/bluetooth/hci_qca.c` | `qca_serdev_probe` :2374, `qca_open` :578, `qca_setup` :1906, `qca_power_on` :1838, `qca_regulator_init` :1764, `qca_send_power_pulse` :1399, `qca_set_speed` :1482, `qca_port_reopen` :1743, `qca_power_shutdown` :2214, `qca_regulator_enable` :2298, `qca_init_regulators` :2344 |
| Qualcomm ROM commands | `drivers/bluetooth/btqca.c` / `btqca.h` | `qca_read_soc_version` :16, `qca_uart_setup` :766; `EDL_PATCH_VER_REQ_CMD` 0x19, pulses 0xFC/0xC0 |
| HCI core | `net/bluetooth/hci_core.c` | `hci_cmd_work` :4138, `hci_cmd_timeout` :1462, timer armed with `HCI_CMD_TIMEOUT` :4162-4163 |
| GENI UART | `drivers/tty/serial/qcom_geni_serial.c` | `probe` :1781, `port_setup` :1178, `startup` :1234, `set_termios` :1346, `geni_serial_set_rate` :1254, `start_tx_dma` :669, `start_rx_dma` :872, `isr` :1046, `handle_tx_dma` :1029, `handle_rx_dma` :891, runtime PM :1928/:1940 |
| GENI SE common | `drivers/soc/qcom/qcom-geni-se.c` | `geni_se_resources_off` :594, `geni_se_resources_on` :632, `geni_se_select_dma_mode` :393, `geni_se_tx_dma_prep` :797, `geni_se_rx_dma_prep` :849, `geni_load_se_firmware` :1312 |
| serial core | `drivers/tty/serial/serial_core.c` | `uart_write` :610, `uart_chars_in_buffer` :654, `uart_wait_until_sent` :1751 (polls `ops->tx_empty`) |
| pinctrl PM | `drivers/pinctrl/core.c` | `pinctrl_select_bound_state` :1608 (returns 0 for "no such state"), `pinctrl_pm_select_sleep_state` :1665 |
| SoC DT | `arch/arm64/boot/dts/qcom/sm8150.dtsi` | `qupv3_id_2` :1560, `uart13` :1709 |

---

## 2. The actual WCN3990 path on this kernel (source-linked)

Stages, in real order. "Observed" = what the live boot shows; logs are quoted
from `dmesg-full.txt`.

### S1 — DT parse and serdev enumeration (OBSERVED, success)
- `bluetooth` child under `/soc@0/geniqup@cc0000/serial@c8c000` with
  `compatible = "qcom,wcn3990-bt"`; serdev driver matches via
  `qca_bluetooth_of_match` (`hci_qca.c:2756`) and `qca_serdev_probe` (:2374).
- Expected: serdev device created, driver bound.
- Evidence: `serial serial0: tty port ttyHS0 registered` (0.472952 s);
  later `Bluetooth: hci0: setting up wcn399x` proves the serdev driver ran.

### S2 — GENI UART probe (OBSERVED, success)
- `qcom_geni_serial_probe` (:1781). Line number comes from the `hsuart0`
  alias (`of_alias_get_id(...,"serial")` → `-ENODEV`, fallback `"hsuart"` →
  0, :1798-1804) → `ttyHS0`. Second interrupt = TLMM 46 wake line
  (:1867, `dev_pm_set_dedicated_wake_irq` :1891).
- Evidence: `c8c000.serial: ttyHS0 at MMIO 0xc8c000 (irq = 127, base_baud = 0)
  is a MSM` (0.472790 s); `/proc/interrupts` IRQ 127 = `GICv3 617 Level
  qcom_geni_serial_uart0`, IRQ 128 = `msmgpio 46 Edge c8c000.serial:wakeup`.

### S3 — pinctrl activation (OBSERVED, success)
- Default state `qup-uart13-default-state` (all four pins, `function="qup13"`,
  drive-strength 2, bias-disable) is applied by the driver core at probe and
  re-applied by `geni_se_resources_on` (:632) on every runtime resume.
- Evidence (live, after the failure): pinmux-pins shows pins 43–46
  `device c8c000.serial function qup13 group gpio4x`
  (`artifacts/pmos/2026-11-21-bt/bt-pinmux-check.txt`). **The mux is correct.**

### S4 — GENI SE identification / firmware stage (INFERRED from absence of errors)
- `qcom_geni_serial_port_setup` (:1178) reads `GENI_SE_PROTO`. If INVALID it
  calls `geni_load_se_firmware()` (:1312) and requires a `firmware-name` on the
  **wrapper**; a missing property would print
  `Failed to read firmware-name property` and a missing file would defer probe.
  **Neither message exists in dmesg** → the bootloader had already programmed
  SE13 as UART; the new 7.0.0 SE-firmware path was not taken. (Also proves the
  7.0.0-only `geni_load_se_firmware` stage is not implicated.)

### S5 — UART clocks/ICC/runtime PM (OBSERVED, success)
- `geni_se_resources_on` enables SE clock + ICC; 7.0.0 runs this from
  `qcom_geni_serial_runtime_resume` (:1940) via `uart_change_pm`
  (`qcom_geni_serial_pm` :1707 → `pm_runtime_resume_and_get`).
- Evidence: `c8c000.serial` reports `runtime_status = suspended` now (port
  closed after the failed setup) — proving the 7.0.0 runtime-PM driver is in
  use. `cc0000.geniqup` reports `unsupported` (wrapper has no runtime PM).

### S6 — serdev open + ttyport open (OBSERVED, success)
- `hci_uart_register_device_priv` (:303) opens the serdev at registration;
  `ttyport_open` (:95) creates the tty, and — important — **forces 8N1 +
  CRTSCTS** (`serdev-ttyport.c:126`) before any QCA code runs. CRTSCTS is
  therefore ON at every open unless explicitly cleared.
- Evidence: `hci0` exists; no open/close errors.

### S7 — Bluetooth regulator acquisition (OBSERVED, success)
- `qca_serdev_probe` WCN3990 branch (:2450-2492): `qca_init_regulators`
  (:2344) with `{vddio, vddxo, vddrf, vddch0}` (`qca_soc_data_wcn3990`,
  :2121); `vregs_on = false`; no `enable-gpios`; `susclk` optional
  (`devm_clk_get_optional`, :2487) — our DT has no `clocks`, so susclk = NULL
  and `clk_prepare_enable(NULL)` is a no-op (:2318).
- Evidence: `/sys/kernel/debug/regulator/regulator_summary`
  (`artifacts/bt-investigation/20261121-live/regulator-summary.txt`):
  `serial0-0-vddio` (PM8150 L1, 752 mV, 15 mA), `-vddxo` (L7, 1.8 V, 80 mA),
  `-vddrf` (PM8150L L2, 1.304 V, 300 mA), `-vddch0` (PM8150L L11, 3.0–3.312 V,
  450 mA). All four were acquired; each rail is shared (`open=2`) with the
  Wi-Fi node's handsets.

### S8 — `qca_setup` entry and retry loop (OBSERVED)
- `hci_uart_setup` (`hci_ldisc.c:392`, shared by the serdev and line-discipline
  paths) calls `qca_setup` (:1906). `bt_dev_info("setting up %s")` at :1961.
  Loop label `retry:` :1965, `qca_power_on` :1966.
- Evidence: `[6.023345] Bluetooth: hci0: setting up wcn399x`.

### S9 — regulator power-on + `qca_regulator_init` (OBSERVED as "no error")
- `qca_power_on` (:1838) → `qca_regulator_init` (:1764):
  1. `vregs_on == false` → `serdev_device_close()`, `qca_regulator_enable()`
     (:2298: `regulator_bulk_enable` in array order **vddio → vddxo → vddrf →
     vddch0**, then `clk_prepare_enable(susclk)`), `serdev_device_open()`.
     Expected: VDD_IO first, then the other three; no explicit inter-rail delay.
  2. `host_set_baudrate(hu, 2400)` (:1391 → `serdev_device_set_baudrate`).
  3. `qca_send_power_pulse(hu, false)` — power-OFF pulse, byte **0xC0**,
     at 2400 baud (:1399-1435).
  4. `qca_set_speed(hu, QCA_INIT_SPEED)` (:1482) → `host_set_baudrate(115200)`
     (`qca_proto.init_speed`, :2088).
  5. `qca_send_power_pulse(hu, true)` — power-ON pulse, byte **0xFC**, at
     115200 baud, followed by `msleep(100)`.
  6. `qca_port_reopen` (:1743): `serdev_device_close()`,
     `serdev_device_open()`, then `hci_uart_set_flow_control(hu, false)`.
- Flow-control polarity (must not be guessed from the boolean):
  `hci_uart_set_flow_control(hu, true)` → serdev branch
  (`hci_ldisc.c:319-323`) → `serdev_device_set_flow_control(serdev, false)` +
  `serdev_device_set_rts(serdev, false)` = **flow control OFF, RTS
  de-asserted**. `(hu, false)` = **flow control ON (CRTSCTS), RTS asserted**.
  Inside the pulse: flush TX, flow OFF/RTS low, write one byte,
  `serdev_device_wait_until_sent(100 ms)`, flow ON/RTS high,
  then `msleep(100)` (on) or `usleep_range(1000, 10000)` (off).
- Observed: no error, no warning, no timeout from this stage.

### S10 — 143.5 ms setup window (OBSERVED timing, important)
- `setting up wcn399x` 6.023345 → `command 0xfc00 tx timeout` 8.166869 =
  **2.143524 s**. With `HCI_CMD_TIMEOUT = msecs_to_jiffies(2000)`
  (`include/net/bluetooth/hci.h:486`), the command was handed to the
  transport ≈ **143.5 ms** after the setup message.
- That is consistent with: `msleep(100)` (S9.5) + `usleep_range(1000,10000)`
  (S9.3) + a few tens of ms of open/close/regulator work. It also proves the
  two `serdev_device_wait_until_sent()` calls did **not** burn their 100 ms
  budget (they returned immediately) — see §4.

### S11 — initial HCI command path (OBSERVED, success up to the UART)
- `qca_setup` :1986 → `qca_read_soc_version` (`btqca.c:16`) →
  `__hci_cmd_sync_ev(hdev, 0xfc00, 1, &cmd=0x19, HCI_EV_VENDOR, HCI_INIT_TIMEOUT)`
  (`btqca.c:40-41`, `HCI_EV_VENDOR=0xff`, `HCI_INIT_TIMEOUT=10 s`).
- HCI core enqueues it; `hdev->send` is `hci_uart_send_frame` →
  `qca_enqueue` (`hci_qca.c:894`) → `qca->txq` → `hci_uart_tx_wakeup` →
  `hci_uart_write_work` (`hci_serdev.c:57`) → `serdev_device_write_buf` →
  `ttyport_write_buf` → `uart_write` (`serial_core.c:610`) → `kfifo_in` +
  `__uart_start` → `qcom_geni_serial_start_tx_dma` (:669) →
  `qcom_geni_serial_setup_tx` + `geni_se_tx_dma_prep` (:797).
- Packet on the wire would be `01 00 fc 01 19` (H4 command, opcode 0xfc00 LE,
  plen 1, sub-command 0x19).
- Nothing in this path returns an error to BT core; `serdev_device_write_buf`
  returns the number of bytes *buffered*, not transmitted.

### S12 — HCI command timer (OBSERVED, FAILED)
- `hci_cmd_work` arms `hdev->cmd_timer` for 2 s (:4162-4163).
  `hci_cmd_timeout` (:1462) fires, prints `command 0x%4.4x tx timeout`
  (:1470) and calls `hci_cmd_sync_cancel_sync(hdev, ETIMEDOUT)`.
- `-110` returned to `btqca.c` = `-ETIMEDOUT` from that cancellation.
  **This is an HCI command-response timeout, not a UART TX timeout.**
- Evidence: `[8.166869] command 0xfc00 tx timeout`,
  `[8.167261] Reading QCA version information failed (-110)`.

### S13 — retry loop (OBSERVED, FAILED)
- `qca_setup` :2050-2064: `qca_power_shutdown(hu)` (:2214 → 2400 baud, 0xC0
  pulse, rails off), serdev close/open, `retries++`,
  `bt_dev_warn("Retry BT power ON:%d")`, `goto retry`, max
  `MAX_INIT_RETRIES = 3` (:66).
- Observed sequence: failures at 8.167, 10.343, 12.519, 14.694 (`Retry …
  0/1/2` at 8.185/10.361/12.535). A second manual unbind/rebind at 81.1 s
  repeated the whole thing identically (`Retry … 0..2`, 83.30–89.83).

### S14/S15 — version decode, firmware selection/download (NOT REACHED)
- `qca_read_soc_version` only proceeds if a VSE arrives with
  `cresp=0, rtype=EDL_APP_VER_RES_EVT` and length 20 (`btqca.c:49-68`).
- Firmware names are selected earlier (`qca_get_firmware_name`/`_rampatch_name`
  `hci_qca.c:259/270`, DT `firmware-name = "crnv21.bin","crbtfw21.tlv"`) but
  **actually requested only in `qca_uart_setup`** (`btqca.c:766`, request at
  :582/:590) which runs after the version read (:2024).
- Consequence: **missing/failed firmware cannot explain this failure.** The
  controller never got far enough to ask for a file.

### S16/S17 — operational baud negotiation / controller setup (NOT REACHED)
- `qca_set_speed(QCA_OPER_SPEED)` (:1998) would send HCI 0xfc48 and wait for
  the baud-change vendor event; `qca_uart_setup` would download
  `crbtfw21.tlv` + `crnv21.bin`. Neither happens.

---

## 3. First divergence

The first **observable** divergence is at the boundary between S11 and S12:
the command was accepted by the transport, its 2 s completion timer expired,
and **no HCI event of any kind** (neither Command Complete, Command Status,
nor Qualcomm VSE) was delivered. Everything up to S11 is software-success:
each step either returned 0 or produced no error, and the observable side
effects (port registered, serdev bound, rails enabled, pins muxed) are present.

The first **hardware-level** transition that was expected but unproven at the
time of the original analysis was between S9.3/S9.5 and S11: whether the
0xC0/0xFC power pulses actually reached the WCN3990 and whether the controller
was awake when `01 00 fc 01 19` was shifted out. **The 12:42 instrumented run
resolved the host half: both pulses and the command were shifted out at the
correct baud rates and the controller never responded** (see root-cause §9).
The remaining unknown is on the module side (power delivery / pulse decode /
chip boot), not in this state machine.

Timing evidence bounds the failure window: after `setting up wcn399x` the
driver spent ≈143.5 ms before submitting 0xfc00. That includes `msleep(100)`
after the ON pulse, so the pulse sequence itself is *plausibly* complete —
but `serdev_device_wait_until_sent()` returned early for both pulses
(no 100 ms was spent there), so "byte handed to the UART" is all that is
proven, not "byte on the wire".

---

## 4. The silent-failure points (why no log tells us more)

| Point | Code | What is checked | Failure mode |
| --- | --- | --- | --- |
| Pulse byte buffered? | `hci_qca.c:1419` | only `ret < 0`; a `0` return (SERPORT not active) is treated as success | pulse silently not transmitted |
| Pulse drained? | `hci_qca.c:1425` `serdev_device_wait_until_sent` | return value discarded; `uart_wait_until_sent` polls `ops->tx_empty` (`serial_core.c:1804`) | may return before the DMA/TX command even reaches the FIFO |
| GENI TX command started? | `qcom_geni_serial_start_tx_dma:669-699` | logs only if `geni_se_tx_dma_prep` fails | DMA programmed but no TX_DMA_DONE IRQ → silent stall |
| DMA/SE errors | `qcom_geni_serial_isr:1046` | reads/clears `SE_DMA_TX_IRQ_STAT`, but only acts on `TX_DMA_DONE` (`:1095`); AHB error bits are not logged | DMA fault is invisible |
| TX gated by CTS | GENI `UART_CTS_MASK` cleared when CRTSCTS (`:1405-1408`); CRTSCTS set by `qca_port_reopen`/`ttyport_open` | nothing | TX waits for CTS forever; no log, no timeout at UART level |
| RX path | `handle_rx_dma:891`, `handle_rx_uart:618` | logs only "0 RX bytes" warning and flip-buffer overflow | a lost/never-arriving response is indistinguishable |
| Baud applied? | `geni_serial_set_rate:1254`; `set_termios:1364-1366` returns **silently** if `set_rate` fails | `dev_err` only inside `set_rate` | wrong baud with no HCI-layer evidence |

Live counters (`/proc/interrupts`, `proc-interrupts.txt`): GENI IRQ 127 had
**74** interrupts since boot (expected: pulse/command TX completions across the
two setup attempts, plus startup/RX activity), and the TLMM 46 wake IRQ fired
**twice**. These numbers prove the SE produced *some* interrupts but cannot
separate TX completion from RX/error sources — hence the kprobe plan.

---

## 5. What is proven, and what is not

| Claim | Status |
| --- | --- |
| DT → serdev → GENI probe → hci0 registration all succeed | OBSERVED |
| All four WCN3990 rails are acquired and are enabled during setup | OBSERVED (regulator summary, rebind trace) |
| Rail enable order is vddio first, then vddxo/vddrf/vddch0 | UPSTREAM (`regulator_bulk_enable` array order `hci_qca.c:2123-2130`) |
| GPIO43–46 are muxed to `qup13`, owner `c8c000.serial` | OBSERVED (pinctrl debugfs) |
| The 0xC0/0xFC pulse code and the 2019 post-off-pulse delay are present | UPSTREAM (see `wcn3990-initialization-analysis` §6 and root-cause doc) |
| HCI 0xfc00 was submitted to the UART transport and its 2 s timer expired | OBSERVED (and, since the 12:42 run, its 5 bytes are proven transmitted) |
| The pulse byte was actually shifted out on the wire | **PROVEN** (kprobe run 2026-11-21 12:42: TX DMA completion 4.9 ms after the 0xC0 write at 2400 baud and 0.13 ms after the 0xFC write at 115200 — see root-cause §9) |
| The controller was powered/awake when 0xfc00 was sent | **NO** — no response and no RX data at all; the controller never became active |
| The controller received 0xfc00 and chose not to answer | UNVERIFIED (no evidence either way; the only RX-line activity was one wake edge over four attempts) |
| The controller answered and the host lost it | **REJECTED** (no RX DMA completion before any timeout; RX path armed and exercised on every shutdown) |
| Firmware loading is involved | RULED OUT (not reached) |

---

## 6. WCN3990 pulse-handling implementation in this kernel (source-verified)

`qca_send_power_pulse()` (`hci_qca.c:1399-1435`), verified byte-for-byte:

```c
	serdev_device_write_flush(hu->serdev);
	hci_uart_set_flow_control(hu, true);          /* flow OFF, RTS deasserted */
	ret = serdev_device_write_buf(hu->serdev, &cmd, sizeof(cmd));
	...
	serdev_device_wait_until_sent(hu->serdev, timeout);   /* 100 ms, result discarded */
	hci_uart_set_flow_control(hu, false);         /* flow ON, RTS asserted */

	/* Give to controller time to boot/shutdown */
	if (on)
		msleep(100);
	else
		usleep_range(1000, 10000);
```

- Pulse values (`btqca.h:36-37`): ON `0xFC`, OFF `0xC0`. Send as a **single raw
  byte**, not an H4 frame; baud is set by the caller (`2400` for OFF,
  `115200` = `qca_proto.init_speed` for ON).
- Off pulse is sent on every power-on and on every power-off
  (`qca_regulator_init:1796-1797`, `qca_power_shutdown:2214`).
- The hardware comment (:1405-1414) states the pulse is decoded by an external
  circuit on the module's TX pin, and that hardware flow control **must** be
  off while sending — implementation matches.
- Historical patch check (see `bluetooth-timeout-root-cause.md` §5): the 2019
  "10 ms after power-off pulse" fix is present as `usleep_range(1000, 10000)`,
  i.e. an **at-least-1 ms** guarantee, not an at-least-10 ms guarantee.

`qca_port_reopen()` (:1743-1762) closes and reopens the serdev so that the
host's RTS/CTS state is resynchronised, then calls
`hci_uart_set_flow_control(hu, false)` — which turns CRTSCTS **on**. From that
moment the GENI hardware will not shift out any byte unless CTS (the
controller's RTS) is asserted. If the controller did not boot, this makes the
0xfc00 timeout inevitable even if the host TX path is otherwise healthy.

---

## 7. Evidence index

- Live dmesg: `artifacts/bt-investigation/20261121-live/dmesg-full.txt`
- Identity/uptime: `…/identity.txt`
- Runtime/regulator/serdev state: `…/sysfs-state.txt`, `…/regulator-summary.txt`
- IRQ counters: `…/proc-interrupts.txt`
- DTB in use: `…/bt3-appended.dtb` (extractor: `artifacts/bt-investigation/extract_bt3_dtb.py`)
- Pre-flash DTB verification: `artifacts/pmos/2026-11-21-bt/verify-bt3.txt`
- Post-boot capture (previous session): `artifacts/pmos/2026-11-21-bt/verify-bt3-01.txt`
- Rebind trace: `artifacts/pmos/2026-11-21-bt/bt-rebind-trace.txt`
- Pinctrl ownership: `artifacts/pmos/2026-11-21-bt/bt-pinmux-check.txt`
- Source tree comparison vs v6.16: `docs/bluetooth/_analysis/upstream-616-vs-700-diff.md`
