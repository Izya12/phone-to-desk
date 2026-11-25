# WCN3990 Bluetooth bring-up: pinned `7.0.0-sm8150` vs upstream Linux v6.16 — behavioural diff

**Question:** why does the WCN3990 stay silent (`Bluetooth: hci0: command 0xfc00 tx timeout`, `-110`)
on the pinned tree while everything else probes clean, given that v6.16 is the known-working baseline?

| | |
|---|---|
| Local tree | `artifacts/src/kernel-7.0.0-sm8150/` (kernel string `Linux version 7.0.0-sm8150`, `#4-postmarketos-qcom-sm8150`) |
| Baseline | `torvalds/linux` tag **v6.16**, one `web_fetch` per file (`raw.githubusercontent.com/torvalds/linux/v6.16/<path>`) |
| Method | `git diff --no-index` per file pair + manual review; direction verified mechanically (every `-` line exists in the local tree). Raw baseline copies and per-file diffs: `docs/bluetooth/_analysis/tmp/v616/` |
| Labels | **OBSERVED** = this unit / this boot · **DIFF** = source-verified difference · **INFERRED** · **UNVERIFIED** = needs hardware/data |

Verdict vocabulary: **REGRESSION** = 7.0.0 behaviour differs from the validated v6.16 behaviour *in the WCN3990 path*;
**NOT A FACTOR** = difference exists but cannot explain this symptom; **UNVERIFIED** = plausible, not proven.

---

## 0. The failure under analysis (OBSERVED, live unit)

`artifacts/bt-investigation/20261121-live/dmesg-full.txt`, same boot as `identity.txt`
(`gm1901`, `androidboot.project_codename=guacamoleb`, kernel `7.0.0-sm8150`):

```
[    6.023345] Bluetooth: hci0: setting up wcn399x
[    8.166869] Bluetooth: hci0: command 0xfc00 tx timeout
[    8.167261] Bluetooth: hci0: Reading QCA version information failed (-110)
[    8.184518] Bluetooth: hci0: Retry BT power ON:0
... 4 attempts total (retries 0,1,2 + final), identical every time
```

* `8.166869 − 6.023345 = 2.143 s` = HCI command timeout (2 s) + **≈143 ms** of `qca_regulator_init` work
  (2 power pulses, 100 ms boot delay, port close/open). Both pulse `wait_until_sent()` calls evidently
  returned quickly, so the pulse *bytes drained*; there is no multi-100 ms stall.
* **No** `qcom_geni_serial` / regulator / serdev / firmware error lines anywhere in the log.
* BT UART is `c8c000.serial` (QUP wrapper `cc0000.geniqup`), serdev client `serial0-0`
  (`sysfs-state.txt`, `identity.txt SERDEV=`): `.../c8c000.serial:0/serial0-0/bluetooth/hci0`.
* `/sys/bus/platform/devices/c8c000.serial: suspended` → this kernel is running the **runtime-PM** GENI
  driver; on v6.16 the same attribute reports `unsupported` (no runtime PM in that driver).
* Live DT (parsed from `artifacts/bt-investigation/20261121-live/bt3-appended.dtb`):

```
/soc@0/geniqup@cc0000/serial@c8c000/bluetooth
    compatible = "qcom,wcn3990-bt"
    firmware-name = "crnv21.bin", "crbtfw21.tlv"
    max-speed = 0x0030d400            (= 3200000)
    vddch0-supply / vddio-supply / vddrf-supply / vddxo-supply  (all four present)
    (no enable-gpios, no swctrl-gpios, no clocks/clock-names)
```

  Supplies, `max-speed` and firmware pair are **identical to the validated hotdog node**
  (`docs/bluetooth/_analysis/hotdog-working-bt-dt.md:60-81`), i.e. the regulator/firmware contract that the
  WCN3990 driver expects is present. The DT/pinctrl question is flagged in §6 but is outside the requested file set.

Consequence for the diff: any candidate must be able to produce silence **without logging anything**, i.e. a
wrong-but-successful baud/clock programme, or a silently gated TX path — not a probe error.

---

## 1. Bluetooth / QCA layer — `hci_qca.c`, `btqca.c`, `btqca.h`

| File | Function | v6.16 behaviour | 7.0.0 behaviour | Risk / impact | Verdict |
|---|---|---|---|---|---|
| `btqca.h` | WCN3990 constants | `POWERON 0xFC`, `POWEROFF 0xC0`, `EDL_PATCH_VER_REQ_CMD 0x19`, `EDL_PATCH_CMD_OPCODE 0xFC00` | **byte-identical file** (diff = 0 hunks) | pulse bytes and failing command opcode cannot differ | NOT A FACTOR |
| `hci_qca.c` | `qca_send_power_pulse` | flow-ctrl off → write pulse → `wait_until_sent(100 ms)` → flow-ctrl on → 100 ms / 1-10 ms | **identical** (`:1399-1435` vs `:1396-1432`) | pulse framing cannot differ | NOT A FACTOR |
| `hci_qca.c` | `qca_regulator_init` | close → reg enable → open → 2400 → off-pulse → init speed 115200 → on-pulse → reopen | **identical** (`:1764-1836` vs `:1728-1799`) | the whole “un-brick then boot” sequence is unchanged | NOT A FACTOR |
| `hci_qca.c` | `qca_port_reopen` | close/open + `hci_uart_set_flow_control(hu,false)` | **identical** (`:1743-1762` vs `:1707-1726`) | RTS/CTS resync unchanged | NOT A FACTOR |
| `hci_qca.c` | `qca_set_speed` | 2400/115200 via `host_set_baudrate`, flow-ctrl around oper-speed change | **identical** (`:1482-1574` vs `:1479-1568`) | baud switching logic unchanged | NOT A FACTOR |
| `hci_qca.c` | `qca_power_on`, `qca_regulator_enable/disable`, `qca_init_regulators` | regulators + optional pwrseq + susclk | **identical** (diff has no hunks in `:2214-2374` region) | power acquisition unchanged | NOT A FACTOR |
| `hci_qca.c` | `qca_serdev_probe` | regulator/gpio/clk acquisition for WCN3990; `.driver.shutdown` | same acquisition; HFP move to capability flag; `serdev_device_driver.shutdown` field | shutdown callback relocation is called on the same path; HFP irrelevant to WCN3990 | NOT A FACTOR |
| `hci_qca.c` | `qca_setup` retry tail | on failure: `qca_power_shutdown()` **then** retry up to 3×, then return | on failure: warn, `qca_power_shutdown()`, close/open, retry only while `retries < MAX_INIT_RETRIES`; **final failed attempt no longer powers down** (`:2046-2068` vs `:2007-2025`) | changes what the *next* retry inherits; cannot cause the first `0xFC00` timeout | NOT A FACTOR |
| `hci_qca.c` | `qca_hw_error` | no SSR-recovery block | extra `msleep(50)` + clears `QCA_SSR_TRIGGERED/QCA_IBS_DISABLED` (`:1612-1690` vs `:1609-1646`) | post-crash recovery only; no crash occurred | NOT A FACTOR |
| `hci_qca.c` | `qca_recv` | `h4_recv_buf(hu, …)` | `h4_recv_buf(hu->hdev, …)` (`:1282` vs `:1279`) | H4 demux API adaptation — coherent with this tree’s `hci_h4.c`; RX demux semantics are outside the requested file set | UNVERIFIED (not a UB, but cannot be diffed here) |
| `hci_qca.c` | `qca_open`, ISO recv, HFP flag | `kzalloc`, no ISO, HFP by soc_type | `kzalloc_obj`, `H4_RECV_ISO`, `QCA_CAP_HFP_HW_OFFLOAD` (`:588`, `:233`, `:1266`) | allocation/capability only | NOT A FACTOR |
| `btqca.c` | `qca_read_soc_version` (issues the failing command) | `cmd = EDL_PATCH_VER_REQ_CMD; __hci_cmd_sync_ev(hdev, EDL_PATCH_CMD_OPCODE, EDL_PATCH_CMD_LEN, &cmd, event_type, HCI_INIT_TIMEOUT)` | **identical** (no hunk); `:33-41` | the exact command that times out is formatted and timed identically | NOT A FACTOR |
| `btqca.c` | firmware naming / retry fallbacks | `hpbtfw`/`hpnv` for WCN6855; WCN6750 fallback after `qca_download_firmware` | `wcnhpbtfw`/`wcnhpnv`; WCN6750 fallback inside `qca_download_firmware`; extra WCN3998 `rom_ver` (`:582-607`, `:788-806`, `:833-875`, `:931-950`) | WCN3990 branch (`else rom_ver`) and `crbtfw21/crnv21` path unchanged; never reached anyway | NOT A FACTOR |

Exact local lines for the rows above ("identical" rows verified by both absence of hunks and a direct read):

```c
/* hci_qca.c:1399-1418  (v6.16 :1396-1415 — same code) */
static int qca_send_power_pulse(struct hci_uart *hu, bool on)
{
	int timeout = msecs_to_jiffies(CMD_TRANS_TIMEOUT_MS);
	u8 cmd = on ? QCA_WCN3990_POWERON_PULSE : QCA_WCN3990_POWEROFF_PULSE;
	...
	serdev_device_write_flush(hu->serdev);
	hci_uart_set_flow_control(hu, true);
	ret = serdev_device_write_buf(hu->serdev, &cmd, sizeof(cmd));
	...
	serdev_device_wait_until_sent(hu->serdev, timeout);
	hci_uart_set_flow_control(hu, false);
```

```c
/* hci_qca.c:1795-1798, 1818, 1826, 1835  (v6.16 :1761, :1782, :1790, :1799) */
		/* Forcefully enable wcn399x to enter in to boot mode. */
		host_set_baudrate(hu, 2400);
		ret = qca_send_power_pulse(hu, false);
...
	qca_set_speed(hu, QCA_INIT_SPEED);          /* -> 115200 */
...
		ret = qca_send_power_pulse(hu, true);   /* 0xFC at 115200 */
...
	return qca_port_reopen(hu);
```

```c
/* btqca.c:39-41 — the command that times out */
	cmd = EDL_PATCH_VER_REQ_CMD;
	skb = __hci_cmd_sync_ev(hdev, EDL_PATCH_CMD_OPCODE, EDL_PATCH_CMD_LEN,
				&cmd, event_type, HCI_INIT_TIMEOUT);
```

**Conclusion for the BT/QCA layer:** every function that powers, un-bricks, re-bauds and re-opens the
controller, and the command that times out, are **byte-identical** to v6.16. The regression is not here.

---

## 2. `hci_ldisc.c`, `hci_serdev.c`, `serdev-ttyport.c`, serdev core

| File | Function | v6.16 | 7.0.0 | Risk / impact | Verdict |
|---|---|---|---|---|---|
| `hci_ldisc.c` | `hci_uart_set_flow_control` | `serdev_device_set_flow_control(hu->serdev, !enable); serdev_device_set_rts(hu->serdev, !enable);` | **identical** (`:311-322`) | the boolean polarity that disables flow control and deasserts RTS during the pulse is unchanged | NOT A FACTOR |
| `hci_ldisc.c` | `hci_uart_register_dev` / `_set_proto` | `set_bit(HCI_UART_PROTO_INIT)` in `hci_uart_set_proto` | moved into `hci_uart_register_dev` (`:686` vs `:713`) | ldisc (non-serdev) registration path only | NOT A FACTOR |
| `hci_ldisc.c` | `hci_uart_tty_open` | `kzalloc` | `kzalloc_obj` (`:492`) | cosmetic | NOT A FACTOR |
| `hci_serdev.c` | whole file | — | **byte-identical** (9443 B both) | serdev open/close/baudrate/flow-control/RX callback unchanged | NOT A FACTOR |
| `serdev-ttyport.c` | whole file | — | **byte-identical** (7986 B both) | `CRTSCTS` is force-set at open (`:126-129`), `tty_set_termios()` return is never checked (`:168-169`), `set_tiocm` reaches `uart_tiocmset → qcom_geni_serial_set_mctrl` — all unchanged | NOT A FACTOR |
| `core.c` | `serdev_drv_probe` | `dev_pm_domain_attach(dev, true)`, detach on probe failure | `dev_pm_domain_attach(dev, PD_FLAG_ATTACH_POWER_ON \| PD_FLAG_DETACH_POWER_OFF)` (`:402-403`); no detach on failure | changes when a serdev power domain is powered; the live DT has no `power-domains` on `serial@c8c000`/`bluetooth` | NOT A FACTOR (UNVERIFIED if a genpd is added later) |
| `core.c`/`serdev.h` | driver shutdown | `driver.shutdown` used directly | `serdev_device_driver.shutdown` + bus-level `serdev_drv_shutdown` (`core.c:417,431`, `serdev.h:68`) | `hci_qca.c` registers the same callback either way; it only acts for QCA6390 | NOT A FACTOR |
| `core.c` | allocation | `kzalloc` | `kzalloc_obj` (`:438`) | cosmetic | NOT A FACTOR |

```c
/* hci_ldisc.c:311-322 — identical in both trees */
void hci_uart_set_flow_control(struct hci_uart *hu, bool enable)
{
	...
	if (hu->serdev) {
		serdev_device_set_flow_control(hu->serdev, !enable);
		serdev_device_set_rts(hu->serdev, !enable);
		return;
	}
```

> Note: `serdev_device_set_rts()` reaches the GENI UART through `uart_tiocmset → qcom_geni_serial_set_mctrl`
> (`SE_UART_MANUAL_RFR`), because `serdev-ttyport` uses `tty->ops->tiocmset`; GENI provides `set_mctrl`, not
> `.tiocmset`. Both trees behave identically here.

---

## 3. GENI UART — `qcom_geni_serial.c` (the only substantially rewritten file on this path)

The two trees are different **designs**: v6.16 programs the baud inline in `set_termios()` and manages SE
resources directly from the port PM callback; 7.0.0 moves baud programming behind a `dev_data->set_rate()`
callback and moves SE resource management behind runtime PM, adds RS485, dynamic ports and a SE-firmware
load stage. 30 hunks, +168/−321 lines.

| # | Function | v6.16 behaviour | 7.0.0 behaviour | Risk / impact | Verdict |
|---|---|---|---|---|---|
| 1 | `qcom_geni_serial_set_termios` baud programming | inline `get_clk_div_rate()`; only bails if it returns 0; **always** writes `GENI_SER_M/S_CLK_CFG` at the end; max baud 4 Mbaud | calls `port->dev_data->set_rate()` first and **returns before applying any termios** on error; the rate code additionally rejects `clk_div > 4095` and writes `SE_GENI_CLK_SEL`; max baud 8 Mbaud | pulse baud (2400) and on-pulse/EDL baud (115200) are computed by a different algorithm with a **new error path**; on error the whole termios write (baud, `CRTSCTS→UART_CTS_MASK`, word length) is skipped silently (the tty layer cannot return an error) | **REGRESSION** / UNVERIFIED as this boot’s cause |
| 2 | `geni_serial_set_rate` | does not exist | new: `geni_se_clk_freq_match(se, baud*sampling_rate, &clk_idx, &clk_rate, false)`; `clk_div = DIV_ROUND_UP(...)`; `-EINVAL` if `clk_div > CLK_DIV_MSK>>CLK_DIV_SHFT`; writes `GENI_SER_M_CLK_CFG`, `GENI_SER_S_CLK_CFG`, `SE_GENI_CLK_SEL` | a different SE clock/divider may be selected than v6.16’s `clk_round_rate()` + 2 %/5 % tolerance search; `SE_GENI_CLK_SEL` is written here but **not at all** by v6.16 | wrong baud ⇒ the WCN3990’s Tx-pin power-pulse decoder never recognises 0xC0/0xFC ⇒ controller never boots ⇒ `0xfc00` timeout | **REGRESSION** / UNVERIFIED |
| 3 | port PM / SE resources | `qcom_geni_serial_pm()` directly `geni_icc_enable()` → `dev_pm_opp_set_rate(clk_rate)` → `geni_se_resources_on()` and the reverse (`:1591-1613`) | `qcom_geni_serial_pm()` only `pm_runtime_resume_and_get()` / `pm_runtime_put_sync()`; the actual enable/disable happens in new `runtime_resume/suspend` → `geni_serial_resource_state()`; `devm_pm_runtime_enable()` added in probe | SE wrapper clocks + ICC vote + pinctrl are now conditional on runtime-PM state machine; a short-circuited/failed resume (return value ignored by the `void` pm callback) leaves the SE unclocked while the tty still accepts writes; `qca_send_power_pulse()` ignores `wait_until_sent()`’s result ⇒ **completely silent** TX stall | **REGRESSION** / UNVERIFIED |
| 4 | `qcom_geni_serial_port_setup` | `if (proto != GENI_SE_UART) { dev_err(); return -ENXIO; }` (`:1164`) | `if (proto == GENI_SE_INVALID_PROTO /*255*/) { geni_load_se_firmware(se, GENI_SE_UART); } else if (proto != GENI_SE_UART) …` (`:1186-1196`) | adds a firmware-load stage ahead of FIFO/DMA init; if reached it re-programs `GENI_FW_RAM`, xfer mode and clock control, and forces FIFO mode before the driver selects DMA; normally fails verbosely if `firmware-name` absent | **REGRESSION** / UNVERIFIED (only fires if the bootloader did not load SE firmware) |
| 5 | probe plumbing | clk/ICC/OPP init inlined; `uart_add_one_port()` at `:1770`; no runtime PM | same init moved into `geni_serial_resource_init()`; RS485 added (`uart_get_rs485_mode()`, `rs485_config/supported`); `devm_pm_runtime_enable()` at `:1902`, `uart_add_one_port()` at `:1904` | enabler for #3; RS485 ops are inert without DT properties | NOT A FACTOR (except as enabler) |
| 6 | port allocation | static `qcom_geni_uart_ports[3]`, `GENI_UART_PORTS` (`:159`) | `devm_kzalloc` + IDA over `CONFIG_SERIAL_QCOM_GENI_UART_PORTS` (=8 in this kernel) (`:277-280`) | line numbering only; BT got `ttyHS0` via `hsuart0` alias | NOT A FACTOR |
| 7 | TX/RX data paths (`start_tx`, `start_tx_dma`, `setup_tx`, `start_rx`, `isr`) | no RS485 | identical except `qcom_geni_set_rs485_mode()` calls (`:686`, `:1097`), which return immediately unless `SER_RS485_ENABLED` | guarded by `uport->rs485.flags`; DT has no RS485 properties | NOT A FACTOR |
| 8 | DMA mode selection | `qcom_geni_uart_data.mode = GENI_SE_DMA` (`:1840`) | `qcom_geni_uart_data.mode = GENI_SE_DMA` (unchanged) | mode is the same; no `dmas`/GPI requirement in either | NOT A FACTOR |

Exact lines:

```c
/* 7.0.0 qcom_geni_serial.c:1364-1366 — every termios error is silent to the caller */
	baud = uart_get_baud_rate(uport, termios, old, 300, 8000000);
	ret = port->dev_data->set_rate(uport, baud);
	if (ret)
		return;
```

```c
/* v6.16 qcom_geni_serial.c:1314-1318 — no such abort path, and clk writes are unconditional */
	clk_rate = get_clk_div_rate(port->se.clk, baud,
		sampling_rate, &clk_div);
	if (!clk_rate) { dev_err(...); return; }
	...
/* v6.16 :1409-1410 (end of set_termios, always reached on success) */
	writel(ser_clk_cfg, uport->membase + GENI_SER_M_CLK_CFG);
	writel(ser_clk_cfg, uport->membase + GENI_SER_S_CLK_CFG);
```

```c
/* 7.0.0 :1270-1282 — new algorithm, new hard error path */
	ret = geni_se_clk_freq_match(&port->se, baud * sampling_rate, &clk_idx, &clk_rate, false);
	if (ret) { dev_err(port->se.dev, "Failed to find src clk for baud rate: %d ret: %d\n", baud, ret); return ret; }
	clk_div = DIV_ROUND_UP(clk_rate, baud * sampling_rate);
	/* Check if calculated divider exceeds maximum allowed value */
	if (clk_div > (CLK_DIV_MSK >> CLK_DIV_SHFT)) {
		dev_err(port->se.dev, "Calculated clock divider %u exceeds maximum\n", clk_div);
		return -EINVAL;
	}
...
	writel(ser_clk_cfg, uport->membase + GENI_SER_M_CLK_CFG);
	writel(ser_clk_cfg, uport->membase + GENI_SER_S_CLK_CFG);
	writel(clk_idx & CLK_SEL_MSK, uport->membase + SE_GENI_CLK_SEL);
```

```c
/* 7.0.0 :1707-1721 — pm callback no longer touches hardware directly */
static void qcom_geni_serial_pm(struct uart_port *uport, unsigned int new_state, unsigned int old_state)
{
	if (old_state == UART_PM_STATE_UNDEFINED) old_state = UART_PM_STATE_OFF;
	if (new_state == UART_PM_STATE_ON && old_state == UART_PM_STATE_OFF)
		pm_runtime_resume_and_get(uport->dev);
	else if (new_state == UART_PM_STATE_OFF && old_state == UART_PM_STATE_ON)
		pm_runtime_put_sync(uport->dev);
}
/* v6.16 :1598-1613 equivalent branch, direct and unconditional */
	if (new_state == UART_PM_STATE_ON && old_state == UART_PM_STATE_OFF) {
		geni_icc_enable(&port->se);
		if (port->clk_rate) dev_pm_opp_set_rate(uport->dev, port->clk_rate);
		geni_se_resources_on(&port->se);
	} else if (...) {
		geni_se_resources_off(&port->se); dev_pm_opp_set_rate(uport->dev, 0); geni_icc_disable(&port->se);
	}
```

```c
/* 7.0.0 :1186-1196 — new firmware stage in UART setup */
	proto = geni_se_read_proto(&port->se);
	if (proto == GENI_SE_INVALID_PROTO) {
		ret = geni_load_se_firmware(&port->se, GENI_SE_UART);
		if (ret) { dev_err(uport->dev, "UART firmware load failed ret: %d\n", ret); return ret; }
	} else if (proto != GENI_SE_UART) {
		dev_err(uport->dev, "Invalid FW loaded, proto: %d\n", proto);
		return -ENXIO;
	}
```

`CLK_DIV_MSK = GENMASK(15,4)` (`include/linux/soc/qcom/geni-se.h:134-135`), `UART_OVERSAMPLING = 32`
(`qcom_geni_serial.c:79`), halved to 16 for `QUP_SE_VERSION_2_5` (0x20050000, same header `:299`).
So 7.0.0 rejects any case whose SE source clock / 38400 exceeds 4095, i.e. a `se` clock above ~157.3 MHz;
v6.16 has no such limit and would still program a (truncating) divider.

---

## 4. GENI SE — `qcom-geni-se.c`

| Function | v6.16 | 7.0.0 | Risk | Verdict |
|---|---|---|---|---|
| SE firmware loader (`geni_find_protocol_fw`, `geni_configure_xfer_mode`, `geni_load_se_fw`, `geni_load_se_firmware`, `:992-1360`, entry `:1312`) | absent | present; forces `GENI_SE_FIFO` for UART and reprograms `GENI_FW_RAM`/xfer mode | only reachable through §3 row 4 | REGRESSION-enabler / UNVERIFIED |
| `geni_se_probe` | `desc->num_clks` gated, `sa8255p_qup_desc` | ACPI/desc refactor, SA8255P desc added (`:1362`) | none for SM8150 | NOT A FACTOR |
| `geni_se_clk_freq_match`, `geni_se_clk_tbl_get`, `geni_icc_*`, `geni_se_resources_on/off` | — | **identical** (local `:712` vs v6.16 `:618`) | shared code, no behavioural delta | NOT A FACTOR |

---

## 5. Ranked shortlist — 3 most plausible regression candidates

### 5.1 GENI UART baud/termios programming is now fallible and silent
* `qcom_geni_serial.c:1364-1366` (`set_rate` → early `return`), `:1254-1308` (`geni_serial_set_rate`,
  new `-EINVAL` at `:1277-1282`, `SE_GENI_CLK_SEL` at `:1306`) vs v6.16 `:1314`/`:1409-1410`.
* Mechanism: the WCN3990’s external Tx-pin circuit only decodes a `0xC0` sent at **2400 baud**
  (`hci_qca.c:1796`, comment `:1405-1413`) and a `0xFC` at **115200**. If the 2400-baud programme is
  rejected, `tty_set_termios()` still returns success, `serdev_device_set_baudrate()`’s result is discarded by
  `host_set_baudrate()` (`hci_qca.c:1391-1397`, `void`), and the pulse is emitted at the previous rate →
  controller never enters boot mode → `0xfc00` timeout with **no error anywhere**.
* For: it is the only changed code that directly governs the pulse baud; the whole BT layer is identical.
* Against: both new error paths are `dev_err`-logged, and the live dmesg has **no** GENI errors — so a *hard*
  rejection did not happen in this boot. A silent *different-but-successful* divider (`clk_idx`/`SE_GENI_CLK_SEL`
  path absent in v6.16) remains possible.
* Verdict: **REGRESSION, UNVERIFIED**. Falsify with dyndbg on `qcom_geni_serial` (`dev_dbg` at local `:1284`
  prints `desired_rate/clk_rate/clk_div/clk_idx` for the 2400 and 115200 calls) and on `hci_qca`
  (`bt_dev_dbg` “sending power pulse %02x”, local `:1415`).

### 5.2 GENI SE resources are now gated behind runtime PM
* `qcom_geni_serial.c:1707-1721` (new `pm`), `:1615-1654` (`geni_serial_resources_on/off`),
  `:1928-1955` (`runtime_suspend/resume`), `:1902` (`devm_pm_runtime_enable`) vs v6.16 `:1591-1613`
  (direct `geni_icc_enable`/`geni_se_resources_on`, no runtime PM).
* Mechanism: `qca_regulator_init()`/`qca_port_reopen()` close and reopen the tty 3-4 times
  (`hci_qca.c:1777-1786`, `1752-1759`); each close now suspends the SE (ICC vote dropped, wrapper clocks and
  pinctrl off) and each open must resume it through the runtime-PM state machine. If a resume is skipped
  (`pm_runtime_resume_and_get()` on an already-`RPM_ACTIVE` device) or fails (return ignored by the `void`
  callback), TX FIFO/DMA never drains, `serdev_device_wait_until_sent()` times out into a discarded return
  value, and the HCI command silently never leaves the port → `-110` with no log.
* For: live sysfs proves this boot runs the runtime-PM driver (`c8c000.serial: suspended`, which v6.16 could
  not report); it is the only silent-failure-capable difference found.
* Against: the runtime-PM accounting looks balanced on paper; no `-EIO`/`-EACCES` is printed anywhere.
* Verdict: **REGRESSION, UNVERIFIED**. Falsify with dyndbg on `qcom_geni_serial` + `cat
  /sys/bus/platform/devices/c8c000.serial/power/runtime_status` sampled immediately after a failed setup,
  and with the `power/usage_count`/`runtime_error` attributes.

### 5.3 UART setup gained an SE-firmware load stage
* `qcom_geni_serial.c:1186-1196` + `qcom-geni-se.c:992-1360`/`:1312` (v6.16 `:1164` has only the `-ENXIO` test).
* Mechanism: if the QUP protocol register reads `GENI_SE_INVALID_PROTO` (255) for SE13 — plausible if the
  phone bootloader never loaded UART firmware for this SE — 7.0.0 tries `geni_load_se_firmware()` from a DT
  `firmware-name` that the live wrapper node does not have. On failure the serdev open fails (loud, and would
  have broken BT probe, which did not happen). If a firmware *is* found, the loader programs `GENI_FW_RAM`,
  forces FIFO mode and toggles SE clock control before the driver’s own FIFO/DMA init — a materially different
  bring-up order.
* For: it changes UART bring-up itself, not just timing.
* Against: live boot reached `setting up wcn399x` and issued `0xfc00`, so port setup succeeded → proto was
  valid → this path almost certainly did not run.
* Verdict: **REGRESSION, UNVERIFIED (low)**.

---

## 6. What the live evidence does and does not rule out

Ruled out by OBSERVED data:
* probe/open/regulator/firmware failures — BT probe succeeded and `hci0` reached `qca_setup`/`0xFC00`;
* a multi-100 ms TX stall before the command — total pre-command time is ≈143 ms;
* the BT/QCA driver code as the differentiator — it is byte-identical to the validated baseline;
* a loud GENI baud error — none logged (weakens 5.1’s error branch, not its wrong-divider branch).

Not covered by the requested file set (flagged for the parent, not analysed here):
* DT/pinctrl: the live `qup-uart13-default-state` muxes **all four** pins (`gpio43-46`) with `bias-disable`
  and `drive-strength = <2>` in one state, while mainline `sm8150.dtsi` defines no uart13 state at all
  (`:2649-2661` has i2c13/spi13 only); the validated hotdog node uses separate default/sleep states.
  UART CTS/RX bias and TX drive strength are electrical preconditions for both the power pulse and the
  first command, and are independent of the kernel version.
* DT aliases: live DT has only `display0` + `hsuart0`; the validated reference adds `serial0 = &uart2`
  (changes only `ttyHS` numbering — BT is `ttyHS0` here, `ttyHS1` there).
* `ath10k` shares all four WCN3990 rails (`vdd-3.3-ch0`, `vdd-1.8-xo`, `vdd-1.3-rfa`, `vdd-0.8-cx-mx`):
  rail state left by WiFi is part of the WCN3990 power contract and is not visible in the requested files.

---

## 7. Appendix — file-level summary

| File | Local size | v6.16 size | Diff hunks | Note |
|---|---|---|---|---|
| `drivers/bluetooth/hci_qca.c` | 72375 | 73667* | 7 | only HFP/retry/hw_error/H4-API/shutdown moves; power path identical |
| `drivers/bluetooth/btqca.c` | 26513 | 25852 | 6 | WCN6750/6855/3998 only; `qca_read_soc_version` identical |
| `drivers/bluetooth/btqca.h` | 4640 | 4640 | 0 | identical |
| `drivers/bluetooth/hci_ldisc.c` | 20552 | 20568 | 3 | `set_flow_control` identical; PROTO_INIT move |
| `drivers/bluetooth/hci_serdev.c` | 9443 | 9443 | 0 | identical |
| `drivers/tty/serdev/serdev-ttyport.c` | 7986 | 7986 | 0 | identical |
| `drivers/tty/serdev/core.c` | 21617 | 21156 | 6 | PM-domain attach flags; shutdown plumbing |
| `include/linux/serdev.h` | 10214 | 10171 | 1 | `shutdown` callback field |
| `drivers/tty/serial/qcom_geni_serial.c` | 57008 | 51246 | 30 | **the only real behavioural rewrite on the path** |
| `drivers/soc/qcom/qcom-geni-se.c` | 44559 | 29343 | 15 | SE firmware loader added; probe refactor |

\* v6.16 copy extracted from the fetched source; size differs from the raw 72375-byte local file partly because
the baseline was saved with LF endings after stripping the transport wrapper.

Reproduce: baseline mirrors + per-file `git diff --no-index` output are in
`docs/bluetooth/_analysis/tmp/v616/` (e.g. `diff_qcom_geni_serial.c.txt`); live evidence in
`artifacts/bt-investigation/20261121-live/`.
