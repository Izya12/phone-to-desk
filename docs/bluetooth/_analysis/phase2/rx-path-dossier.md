# Geni UART RX-path dossier — WCN3990 0xfc00 timeout (SE13 @ 0xc8c000)

Read-only source analysis, 2026-11-21. **No device access was performed.**
Pinned v7.0.0-sm8150 tree, commit `8e126dbc`.

Labels: **OBSERVED** = read in this tree (file:line given); **INFERRED** = conclusion from OBSERVED code + stated basis, hardware not proven; **UNVERIFIED** = needs runtime data.

Tree note: `include/linux/soc/qcom/geni-se.h`, `net/bluetooth/hci_sync.c`, `drivers/tty/tty_port.c`, `drivers/base/power/wakeirq.c` are in the same pinned tree but not in `artifacts/ksrc/linux-8e126db/`; marked *(full)*. DTS examples cited from `artifacts/ksrc/dts-all/`. Unmarked filenames are in the partial artifact tree.

---

## 0. Premise reconciliation: the "2 s / -110" is an HCI-core timer, not a UART property

**OBSERVED** — `0xfc00` = `EDL_PATCH_CMD_OPCODE` (`btqca.h:8`), payload `EDL_PATCH_VER_REQ_CMD 0x19`, len 1 (`btqca.h:11-12`), sent by `qca_read_soc_version()` `btqca.c:39-41`:

```c
cmd = EDL_PATCH_VER_REQ_CMD;
skb = __hci_cmd_sync_ev(hdev, EDL_PATCH_CMD_OPCODE, EDL_PATCH_CMD_LEN,
                        &cmd, event_type, HCI_INIT_TIMEOUT);
```

5 bytes on the wire = type+opcode(2)+plen+param ⇒ matches the observed 5-byte command. Called from `qca_setup()` `hci_qca.c:1986`.

**The 2 s is not this call's timeout.** `HCI_INIT_TIMEOUT` = 10 s (`include/net/bluetooth/hci.h:485`); the 2 s is `HCI_CMD_TIMEOUT` (`hci.h:486`), armed for every transmitted command by `hci_cmd_work()` — OBSERVED `hci_core.c:4153,4162-4163`:

```c
err = hci_send_cmd_sync(hdev, skb);
...
queue_delayed_work(hdev->workqueue, &hdev->cmd_timer, HCI_CMD_TIMEOUT);
```

On expiry — OBSERVED `hci_core.c:1462-1472`:

```c
bt_dev_err(hdev, "command 0x%4.4x tx timeout", opcode);   /* 1470 */
hci_cmd_sync_cancel_sync(hdev, ETIMEDOUT);                /* 1472 */
```

`hci_cmd_sync_cancel_sync()` *(full)* `hci_sync.c:682-694` sets `req_status = HCI_REQ_CANCELED`, `req_result = ETIMEDOUT`, wakes the waiter; `__hci_cmd_sync_sk()` *(full)* `hci_sync.c:156-215` then returns **-110 at ≈2 s**, long before its own 10 s `wait_event_interruptible_timeout` (`hci_sync.c:178-187`).

**INFERRED (basis: `MAX_INIT_RETRIES 3` `hci_qca.c:66` + retry loop 2048-2065)** — 1+3 = 4 attempts = the four 2 s timeouts in the archived trace. Arithmetic is self-consistent.

⇒ The 2 s says nothing about the UART. "No RX DMA completion for 2 s ⇒ controller silent" is a claim about a 2 s window **and** about proxy validity (§3).

---

## 1. Function / line index (`qcom_geni_serial.c` unless stated)

| Item | Line | Role |
| --- | --- | --- |
| `qcom_geni_serial_startup` | 1234 | per-open: conditional HW setup, then **always** `start_rx`, then `enable_irq` |
| `qcom_geni_serial_shutdown` | 1161 | `disable_irq`, `stop_tx`, `stop_rx`, `cancel_tx_cmd` |
| `qcom_geni_serial_start_rx_dma` | 872 | arms RX: S-cmd `UART_START_READ` + `geni_se_rx_dma_prep` |
| `qcom_geni_serial_stop_rx_dma` | 841 | cancel/abort S-cmd, FSM reset, `geni_se_rx_dma_unprep` |
| `qcom_geni_serial_handle_rx_dma` | 891 | completion: unprep, `SE_DMA_RX_LEN_IN`, push, re-prep |
| `qcom_geni_serial_handle_rx_fifo` | 764 | FIFO-mode counterpart (console only) |
| `handle_rx_uart` | 618 | `tty_insert_flip_string` + `tty_flip_buffer_push` |
| `handle_rx_console` | 575 | FIFO console drain |
| `qcom_geni_serial_isr` | 1046 | single ISR: M/S/DMA-TX/DMA-RX |
| `qcom_geni_serial_set_termios` | 1346 | baud/parity/word-len — **does not touch RX** |
| `geni_serial_set_rate` | 1254 | clk divider/OPP/ICC — no RX |
| `qcom_geni_serial_port_setup` | 1178 | one-shot HW init; `port->setup = true` at 1229 |
| `qcom_geni_serial_pm` / `runtime_suspend` / `runtime_resume` | 1707 / 1928 / 1940 | runtime-PM get/put; SE clock+ICC+pinctrl off/on |
| probe: `irq_set_status_flags` + `request_irq` | 1879-1885 | `IRQ_NOAUTOEN`, `IRQF_TRIGGER_HIGH`, handler `port->name` |
| probe: `platform_get_irq` / `_optional(...,1)` / wake IRQ | 1857 / 1867 / 1891-1900 | SE IRQ, DT wake IRQ, `dev_pm_set_dedicated_wake_irq` |
| `uart_ops` tables / device data | 1741 / 1764, 1984 / 1992 | console = `GENI_SE_FIFO`; **uart = `GENI_SE_DMA`** (`start_rx` 1768, `stop_rx` 1769) |
| RX DMA helpers (`qcom-geni-se.c`) | 822 `geni_se_rx_init_dma`, 849 `geni_se_rx_dma_prep`, 891 `geni_se_rx_dma_unprep` | program/unmap RX buffer |

Constants: `DMA_RX_BUF_SIZE 2048` (102), `DEF_FIFO_DEPTH_WORDS 16` (83), `UART_RX_WM 2` (86), `BYTES_PER_FIFO_WORD 4` (100), `STALE_TIMEOUT 16`/`DEFAULT_BITS_PER_CHAR 10` (80-81).
Registers: `SE_GENI_STATUS 0x40` (`geni-se.h`*(full)*:80), `SE_GENI_DMA_MODE_EN 0x258` (:87), `SE_GENI_M_IRQ_STATUS 0x610` (:90), `SE_GENI_S_IRQ_STATUS 0x640` (:97), `SE_GENI_RX_FIFO_STATUS 0x804` (:105), `SE_GENI_RX_WATERMARK_REG 0x810` (:107), `SE_GENI_RX_RFR_WATERMARK_REG 0x814` (:108), `SE_DMA_RX_IRQ_STAT 0xd40` (:115), `SE_DMA_RX_IRQ_CLR 0xd44` (:116), `SE_DMA_RX_LEN_IN 0xd54` (:117), `SE_DMA_RX_FSM_RST 0xd58` (:118); `M_GENI_CMD_ACTIVE BIT(0)` (:129), `S_GENI_CMD_ACTIVE BIT(12)` (:130), `GENI_DMA_MODE_EN BIT(0)` (:151).

---

## 2. When is RX armed, and when is it not?

### 2.1 Only arming path

**OBSERVED** — `qcom_geni_serial_startup()` 1234-1252:

```c
if (!port->setup) {                                 /* 1239 */
        ret = qcom_geni_serial_port_setup(uport);
        if (ret) return ret;
}
uart_port_lock_irq(uport);
qcom_geni_serial_start_rx(uport);                   /* 1246  always */
uart_port_unlock_irq(uport);
enable_irq(uport->irq);                             /* 1249 */
```

`qcom_geni_serial_start_rx()` (924-927) → `uport->ops->start_rx` = `qcom_geni_serial_start_rx_dma` (1768; mode `GENI_SE_DMA` 1994), body 872-889:

```c
if (qcom_geni_serial_secondary_active(uport))
        qcom_geni_serial_stop_rx_dma(uport);                            /* 877-878 */
geni_se_setup_s_cmd(&port->se, UART_START_READ, UART_PARAM_RFR_OPEN);   /* 880 */
ret = geni_se_rx_dma_prep(&port->se, port->rx_buf, DMA_RX_BUF_SIZE,
                          &port->rx_dma_addr);                          /* 882-884 */
if (ret) { dev_err(..., "unable to start RX SE DMA: %d\n", ret); qcom_geni_serial_stop_rx_dma(uport); }
```

`start_rx` has exactly one caller (1246); `startup` runs only from `uart_port_startup()` `serial_core.c:321`, which is skipped when the tty port is already initialised — OBSERVED `serial_core.c:362-365`:

```c
if (tty_port_initialized(port)) goto out_base_port_startup;   /* 362 */
retval = uart_port_startup(tty, state, init_hw);              /* 365 */
```

⇒ **`qcom_geni_serial_startup()` runs once per close→open cycle, not on every `open()` of an initialised tty.** A balanced serdev close/open always re-runs it because `uart_shutdown()` clears the flag (`serial_core.c:402-403`). **`port->setup` caching only skips the one-shot HW init (1239-1243); it never skips `start_rx`.**

### 2.2 RX not armed when

1. **Wrong ops/FIFO mode** — the `qcom,geni-debug-uart` node uses `qcom_geni_console_pops`/`GENI_SE_FIFO` (1741-1746, 1984-1990). The HCI port must be `qcom,geni-uart` → `GENI_SE_DMA` (1764-1769, 1992-1998). Check `/proc/device-tree/.../compatible`.
2. **`geni_se_rx_dma_prep()` failure** — `qcom-geni-se.c:849-863`: `-EINVAL` if `se->wrapper == NULL`, `-EIO` on `dma_mapping_error`. Failure is `dev_err`-logged, but `start_rx_dma` is `void` and `startup` returns 0 → **port opens "successfully" with RX dead** (§4.1).
3. Before the first open / after close: `rx_dma_addr == 0`, IRQ disabled, `SERPORT_ACTIVE` clear.
4. After an early return in `handle_rx_dma` (897 / 900) — not re-prepped (§3.2).
5. After a 0-byte completion (907-910) — not re-prepped (§3.3).
6. `rx_buf == NULL` — only allocated for non-console (probe 1840-1847); not a risk here.

### 2.3 Does serdev close/open tear RX down and re-arm it? Yes, every cycle

**OBSERVED** close chain: `serdev_device_close` `serdev/core.c:176-187` → `ttyport_close` `serdev-ttyport.c:144-157` (clears `SERPORT_ACTIVE` 149) → `uart_close` `serial_core.c:1701-1719` → `tty_port_close` *(full)* `tty_port.c:679-690` → `tty_port_shutdown` *(full)* `tty_port.c:332-342` (sets initialized=false) → `uart_tty_port_shutdown` (`uart_port_ops.shutdown`, `serial_core.c:2689-2693`) which is 1721-1749:

```c
scoped_guard(uart_port_lock_irq, uport)
        uport->ops->stop_rx(uport);        /* 1734 -> stop_rx_dma: cancel + unprep */
...
uart_port_shutdown(port);                  /* 1737 -> qcom_geni_serial_shutdown */
uart_change_pm(state, UART_PM_STATE_OFF);  /* 1748 -> pm_runtime_put -> resources_off */
```

Open chain: `serdev_device_open` `core.c:148-173` → `ttyport_open` `serdev-ttyport.c:95-142` → `uart_open` `serial_core.c:1924-1934` → `tty_port_open` *(full)* `tty_port.c:729-754` (activate only if not initialised) → `uart_port_activate` `serial_core.c:1936-1954` → `uart_startup` → `uart_port_startup` → `uart_change_pm(ON)` (315) → resume → `qcom_geni_serial_startup` → `start_rx`/prep → `enable_irq`; termios afterwards (`serdev-ttyport.c:118-129`).

**INFERRED (basis 1178-1232, 1615-1654)** — from the 2nd open on, `port_setup` is skipped, so packing, `geni_se_init`, `geni_se_select_mode` and `SE_UART_RX_STALE_CNT` are not reprogrammed. They survive because `geni_se_resources_off()` `qcom-geni-se.c:594-608` only selects pinctrl sleep and gates SE clocks — it does not reset the SE. If anything else reset the SE, cached `port->setup == true` would silently skip re-init.

---

## 3. `geni_se_rx_dma_unprep`: meaning and validity as a probe

**OBSERVED** — body `qcom-geni-se.c:891-898`:

```c
void geni_se_rx_dma_unprep(struct geni_se *se, dma_addr_t iova, size_t len)
{
        struct geni_wrapper *wrapper = se->wrapper;
        if (!dma_mapping_error(wrapper->dev, iova))
                dma_unmap_single(wrapper->dev, iova, len, DMA_FROM_DEVICE);
}
```

It is a **DMA unmap only** — no register write, no FIFO drain, no data move. Arm side is `geni_se_rx_dma_prep` (849-863) → `geni_se_rx_init_dma` (822-835): `SE_DMA_RX_IRQ_EN_SET = GENI_SE_DMA_DONE_EN|EOT_EN|AHB_ERR_EN` (826-829), `SE_DMA_RX_PTR_L/H` (830-831), `SE_DMA_RX_ATTR = 0` (833), `SE_DMA_RX_LEN = len` (834).

### 3.1 Both call sites

| Line | Caller | Meaning |
| --- | --- | --- |
| 866 | `qcom_geni_serial_stop_rx_dma` | **teardown** (close, port_setup, restart, prep-failure 887/920) — not a completion |
| 903 | `qcom_geni_serial_handle_rx_dma` | completion consumer, **after** two guards |

Both guarded by `if (port->rx_dma_addr)` (865 / 900). RX armed ⇔ prep succeeded and `rx_dma_addr != 0`.

### 3.2 Not every completion reaches it

**OBSERVED — no.** `handle_rx_dma` 891-922 returns early *before* the unprep:

```c
if (!qcom_geni_serial_secondary_active(uport)) return;  /* 897-898: no unprep */
if (!port->rx_dma_addr) return;                         /* 900-901: no unprep */
geni_se_rx_dma_unprep(&port->se, port->rx_dma_addr, DMA_RX_BUF_SIZE); /* 903 */
```

`secondary_active` = `SE_GENI_STATUS & S_GENI_CMD_ACTIVE` (303-306). A DMA completion arriving after the S-cmd went inactive (cancel/abort, FSM reset, or a prior completion that ended it) is **consumed with no unprep, no delivery, no re-arm**.

### 3.3 0-byte completion

**OBSERVED** 906-913: `rx_in = readl(SE_DMA_RX_LEN_IN); if (!rx_in) { dev_warn(..."0 RX bytes in!\n"); return; }` — the unprep at 903 already ran, and there is **no re-prep**: RX DMA stays disarmed until the next `start_rx`.

### 3.4 Verdict

- **"unprep fired"** ⇒ a mapped RX buffer was unmapped: completion consumed (903) **or** RX torn down (866). Indistinguishable without a call-site probe.
- **"unprep did not fire" ⇏ "no byte arrived"**. Absence is consistent with (a) RX never armed; (b) completion swallowed at 897/900; (c) FIFO-mode delivery (console only); (d) IRQ disabled during the close window or `uport->suspended` (1060-1061).

---

## 4. Silent failure modes on RX

| # | Site | Behaviour | Log? | Silent loss? |
| --- | --- | --- | --- | --- |
| 4.1 | `start_rx_dma` 885-888 | prep failed → `stop_rx_dma`; startup still returns 0 | `dev_err` per arm | **Yes** — RX dead all session |
| 4.2 | `handle_rx_dma` 897-898 | S-cmd inactive → completion discarded, no unprep/re-arm | **no** | **Yes** |
| 4.3 | `handle_rx_dma` 900-901 | `rx_dma_addr == 0` → completion discarded | **no** | **Yes** |
| 4.4 | `handle_rx_dma` 907-910 | `LEN_IN == 0` → warn, **no re-prep** | `dev_warn` | **Yes**, and RX stays dead |
| 4.5 | `isr` 1101-1102 | `RX_RESET_DONE` → `goto out_unlock` **before** `RX_DMA_DONE|RX_EOT` test | **no** | **Yes** |
| 4.6 | `isr` 1072-1075 | all four status words read then cleared at entry; bit2 (`RX_SBE` `geni-se.h`*(full)*:257, enabled as `AHB_ERR_EN` `qcom-geni-se.c:757`) and `RX_FLUSH_DONE` (:259) never handled | **no** | clear-only, never reported |
| 4.7 | `isr` 1077-1078 | `WARN_ON(M_ILLEGAL_CMD_EN)` → `goto out_unlock` | WARN | pending RX discarded |
| 4.8 | `isr` 1129 | always `IRQ_HANDLED`, even if nothing serviced | no | masks unexpected sources |
| 4.9 | `isr` 1060-1061 | `if (uport->suspended) return IRQ_NONE;` | no | yes, during system suspend |
| 4.10 | `handle_rx_uart` 624-629 | `tty_insert_flip_string` short return → remainder dropped | `dev_err_ratelimited` | yes, logged |
| 4.11 | `ttyport_receive_buf` `serdev-ttyport.c:32-33` | `!SERPORT_ACTIVE` → return 0, dropped | **no** | **Yes** (byte while serdev closed) |
| 4.12 | `qca_recv` 1279-1280 / `hci_uart_receive_buf` `hci_serdev.c:284-290` | `!HCI_UART_REGISTERED` or `!PROTO_READY` → return, caller ignores return | **no** | **Yes** |
| 4.13 | `hci_recv_frame` `hci_core.c:2922-2926` | `!HCI_UP && !HCI_INIT` → `kfree_skb` `-ENXIO` | **no** | yes |
| 4.14 | `h4_recv_buf` `hci_h4.c:189-190,211-214` | bad type/length → `-EILSEQ` | `bt_dev_err` via `qca_recv` 1284-1288 | yes, logged |

**INFERRED** — 4.2/4.3/4.4 are the only paths that lose a real RX-DMA completion with **no** kernel log; 4.4 additionally leaves RX permanently unarmed. 4.1 is loud but lets `open()` succeed.

---

## 5. Can one received byte complete the RX DMA?

**OBSERVED** — RX DMA is an open-ended 2048-byte transfer: `DMA_RX_BUF_SIZE 2048` (102) → `SE_DMA_RX_LEN = 2048` (`qcom-geni-se.c:834`). Packing 4 bytes/FIFO word: `geni_se_config_packing(..., BITS_PER_BYTE=8, BYTES_PER_FIFO_WORD=4, false, true, true)` (1225-1226). FIFO depth 16 words × 4 B = 64 B (83, 1836-1838, re-read from HW in `setup_fifos` 1138-1140). Watermarks: `geni_se_init(&port->se, UART_RX_WM=2, port->rx_fifo_depth - 2)` (1227) → `SE_GENI_RX_WATERMARK_REG = 2`, `SE_GENI_RX_RFR_WATERMARK_REG = 14` (`qcom-geni-se.c:357-358`). `SE_UART_RX_STALE_CNT = DEFAULT_BITS_PER_CHAR*STALE_TIMEOUT = 160` (1181, written 1204, never re-written).

**INFERRED (basis: 2048-byte length + 160-unit stale counter; hardware semantics not provable from source)** — a 4-byte reply can never fill 2048 B, so `RX_EOT`/`RX_DMA_DONE` can only come from the UART stale/idle timeout of 160 bit periods: ≈1.39 ms @115200, ≈53 µs @3 Mbps, ≈66 ms @2400 — all « 2 s. ⇒ **If RX DMA was armed and the controller drove the line, a 4-100 byte reply should have produced an ISR + unprep well inside 2 s.** A single byte is not serviced *immediately*, only after the stale period (INFERRED).

**INFERRED** — no short/long-packet length hazard found: the driver reads the true count from `SE_DMA_RX_LEN_IN` (906) rather than assuming the buffer length, and unmaps (903) **before** reading `rx_buf`/`LEN_IN`, so cache ordering is correct. The structural hazard is 4.4 (spurious 0-byte EOT kills RX). **UNVERIFIED** whether this SE can emit a 0-byte EOT.

---

## 6. The wake IRQ

**OBSERVED** — probe 1866-1900:

```c
if (!data->console)
        port->wakeup_irq = platform_get_irq_optional(pdev, 1);          /* 1866-1867 */
if (port->wakeup_irq > 0) {
        device_init_wakeup(&pdev->dev, true);                          /* 1892 */
        ret = dev_pm_set_dedicated_wake_irq(&pdev->dev, port->wakeup_irq); /* 1893 */
```

Request flags *(full)* `wakeirq.c:202-204`: `request_threaded_irq(..., handle_threaded_wake_irq, IRQF_ONESHOT | IRQF_NO_AUTOEN, ...)`. Handler *(full)* `wakeirq.c:153-172`:

```c
if (irqd_is_wakeup_set(...)) { pm_wakeup_event(wirq->dev, 0); return IRQ_HANDLED; }
res = pm_runtime_resume(wirq->dev);
```

Enable/disable *(full)*: only `dev_pm_arm_wake_irq`/`dev_pm_disarm_wake_irq` (driven by `dpm_suspend_noirq`/`dpm_resume_noirq`) call `enable_irq` + `enable_irq_wake`, and only `if (device_may_wakeup(...))`.

⇒ **The wake IRQ is disabled (`IRQF_NO_AUTOEN`) during normal operation; it is armed only across system suspend, so it cannot be byte-activity evidence while the port is open.** It also never reports UART/HCI state — only `pm_wakeup_event()`/`pm_runtime_resume()`.

**Second `interrupts-extended` entry — OBSERVED** (`artifacts/ksrc/dts-all/sm8150-google-flame.dts:1178-1179`, `sm8150-xiaomi-nabu.dts:1066-1067`; both SM8150, both `&uart13`):

```dts
/delete-property/interrupts;
interrupts-extended = <&intc GIC_SPI 585 IRQ_TYPE_LEVEL_HIGH>,
                      <&tlmm 46 IRQ_TYPE_EDGE_FALLING>;
```

`&uart13` = `serial@c8c000`, `interrupts = <GIC_SPI 585 IRQ_TYPE_LEVEL_HIGH>` (`sm8150.dtsi:1709-1716`). Driver index 0 = GENI SE IRQ (`platform_get_irq` 1857), index 1 = **TLMM GPIO46 edge-falling = WCN3990 host-wake**, consumed by `platform_get_irq_optional(pdev, 1)` (1867). **INFERRED** for guacamole/guacamoleb (same SoC + UART instance): GPIO46 is the expected second entry; **UNVERIFIED** for this board's own DT (not in tree).

---

## 7. `qca_port_reopen()`: is RX down at the wrong moment?

**OBSERVED** — `hci_qca.c:1743-1762`:

```c
/* Now the device is in ready state to communicate with host.
 * To sync host with device we need to reopen port. ... */
serdev_device_close(hu->serdev);      /* 1752 */
ret = serdev_device_open(hu->serdev); /* 1753 */
...
hci_uart_set_flow_control(hu, false); /* 1759 */
```

Called unconditionally at the end of `qca_regulator_init()` (`hci_qca.c:1835`), which `qca_power_on()` calls (1862), which `qca_setup()` calls (1966). Extra close/open pairs: vregs-off branch 1776-1787, and per retry 2054-2060. Order before the failing command:

`qca_power_on` → `qca_regulator_init` → [close/open if !vregs_on] → baud 2400 (1796) → pulse off (1797) → `qca_set_speed(INIT)` (1818; baud only, **no HCI command**, 1488-1491) → pulse on (1826) → **`qca_port_reopen` close+open (1752-1753)** → `qca_read_soc_version` (1986) → 0xfc00.

**OBSERVED — RX in that window:** close ⇒ `SERPORT_ACTIVE` cleared (`serdev-ttyport.c:149`, so `ttyport_receive_buf` drops, :32-33); `stop_rx` → `stop_rx_dma` (`serial_core.c:1734`) ⇒ cancel S-cmd, poll `RX_EOT`, FSM reset (849-863), `geni_se_rx_dma_unprep` (866), `rx_dma_addr = 0`; `qcom_geni_serial_shutdown` (1737) ⇒ `disable_irq` (1163); `uart_change_pm(OFF)` (1748) ⇒ SE clock/pinctrl off. Open ⇒ `uart_change_pm(ON)` (`serial_core.c:315`) → `startup` → `start_rx`/prep → `enable_irq`.

**INFERRED** — RX is genuinely down for the close/open duration (DMA unarmed, IRQ disabled, `SERPORT_ACTIVE` clear), but that window is *before* the 0xfc00 transmit, so it cannot explain a lost reply to 0xfc00 (only an unsolicited pre-command byte, dropped per 4.11). **A byte arriving between 0xfc00 TX completion and the 2 s expiry is not dropped by the reopen**, provided `start_rx_dma`'s prep succeeded.

---

## 8. Minimal runtime experiment: armed vs arrived

**P0, zero cost** — `grep -i 'qcom_geni_serial' /proc/interrupts`: the action name is `port->name` = `qcom_geni_serial_uart%d` (1849-1851, `request_irq` 1880-1881), GIC SPI 585 (`sm8150.dtsi:1714`). If its counter does not move across the 2 s wait, **no GENI SE interrupt fired at all** — decisive on its own.

**Instrumentation (5 probes, ~30 events/attempt):**

| # | Probe | Symbol / fetch | Proves |
| --- | --- | --- | --- |
| P1 | `p:rx_arm` | `qcom_geni_serial_start_rx_dma` (verify with `grep -w qcom_geni_serial_start_rx_dma /proc/kallsyms`; else `p:arm qcom_geni_serial_startup`) | an arm was attempted on this open |
| P2 | `r:prep` | `geni_se_rx_dma_prep ret=$retval` | **RX DMA armed** (ret 0); `ret != 0` ⇒ 4.1 |
| P3 | `p:isr` | `qcom_geni_serial_isr` | **an SE interrupt fired at all** — the decisive event, never probed before |
| P4 | `p:unprep` + `p:rxu` | `geni_se_rx_dma_unprep`, `handle_rx_uart bytes=$arg2` | DMA unmapped / bytes handed to tty |
| P5 | `p:qca_rx` + `r:qca_rx_ret` | `qca_recv count=$arg3 ret=$retval` | bytes reached the QCA H4 parser (`hci_qca.c:1275`) |

Do **not** probe `qcom_geni_serial_handle_rx_dma` — it is inlined and absent from `/proc/kallsyms` (see `instrumentation-plan.md` §0); P3+P4 cover it. `qcom_geni_serial_isr` was excluded from the previous run "because it would dominate the trace", but while RX is idle it emits ~0 events for a single attempt, so it is safe and is the one missing datapoint.

**Decision rule:** P2 `ret==0` **and** P3/P4 silent for 2 s ⇒ premise becomes sound (armed, nothing arrived). P2 absent/failed ⇒ 4.1 (RX never armed). P3 fires with P4/P5 silent ⇒ host RX bug 4.2-4.4, not a silent controller.

**Register read** (only if still inconclusive; needs the Tier-2 one-line `readl` in `qcom_geni_serial_isr` entry, or a read while the port is open so the SE clock is on). Base = `uport->mapbase` = **0xc8c000** (`sm8150.dtsi:1711`):

| Reg | Offset | Armed expectation | Wrong-value meaning |
| --- | --- | --- | --- |
| `SE_GENI_DMA_MODE_EN` | `+0x258` | bit0 = 1 | 0 ⇒ FIFO mode, RX DMA never used |
| `SE_GENI_STATUS` | `+0x40` | bit12 = 1 | 0 ⇒ RX S-cmd not running ⇒ 4.2 swallows completions |
| `SE_GENI_S_IRQ_STATUS` | `+0x640` | 0 after clear | non-zero in ISR ⇒ unhandled S event |
| `SE_DMA_RX_IRQ_STAT` | `+0xd40` | 0 idle; DONE(0)/EOT(1)/RESET_DONE(3) on activity | bit3 with data ⇒ 4.5 drop |
| `SE_DMA_RX_LEN_IN` | `+0xd54` | 0 idle; byte count on completion | >0 without HCI event ⇒ loss above UART |

Caveat (`instrumentation-plan.md` §4): do not read GENI MMIO while runtime-suspended; during the 2 s wait the port is open, so the SE clock is on.

---

## 9. Residual unknowns

- **UNVERIFIED** whether the SE can assert `RX_DMA_DONE|RX_EOT` with `LEN_IN == 0` (would trip 4.4).
- **UNVERIFIED** whether `S_GENI_CMD_ACTIVE` can drop between completions here (would trip 4.2 and make "no unprep" meaningless).
- **UNVERIFIED** stale-timeout units (assumed bit periods); only the programmed value 160 is OBSERVED.
- **UNVERIFIED** guacamoleb's own `interrupts-extended` GPIO (inferred from same-SoC flame/nabu).
- Re-examine the archived kprobe trace for unprep events **at the serdev closes**: their presence proves RX had been armed earlier; their total absence means `start_rx_dma` never succeeded ⇒ 4.1.
