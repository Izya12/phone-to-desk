# BT-P2-1 — pad/RX/rail snapshot results and ROOT CAUSE

Session: 2026-11-21, runtime-only, owner-authorized measurement (one unbind/bind,
no flash, no reboot, no module load, no DT change). Device left on the unchanged
bt3 boot; all probes/tracefs cleared afterwards. This document supersedes the
"controller is silent" reading and resolves the investigation.

Labels: **OBSERVED**, **UPSTREAM**, **INFERRED**, **UNVERIFIED**.

---

## 0. Session facts

| Item | Value |
| --- | --- |
| Device | `gm1901`, `OnePlus 7`, `7.0.0-sm8150 #4`, battery 79 %, 24 °C |
| Boot image | `boot_a` = `cd8e37cd…6ccb` (bt3), verified by reading `/dev/sde11` (read-only) |
| Rollback | `/home/pmos/boot_a-rollback.img` first 27,566,080 B = `f94d801f…4442` |
| Uptime at trigger | 10,717 s (same boot since 11:04) |
| Trigger | one `unbind` + `bind` of `serial0-0`, 12 s capture |
| Result | failure reproduced 4/4 as before (timeouts 10721.96 / 10724.13 / 10726.30 / 10728.48) |
| Cleanup | `tracing_on=0`, `kprobe_events` empty, `hci0` present, UART suspended, no WARN/oops |
| Artifacts | `artifacts/bt-investigation/2026-11-21-padrx/` (trace, dmesg, IRQs, regulator, preflight, scripts) |

Instrumentation note: two benign deviations were needed and are disclosed:
`/proc/sys/kernel/kptr_restrict` was toggled 0→1→0 momentarily to read the raw
ioremap virtual addresses (`kptr_restrict=0` hashes `%pK`); and a read-only
`vfs_read` kprobe was used to validate the corrected pin-register addresses.
Neither touches Bluetooth or persistent state.

---

## 1. RX engine was armed and idle; no byte ever reached it

Four per-attempt command windows (OBSERVED, monotonic trace clock):

| Attempt | command write | TX done | `ver_req_ret -110` | GENI interrupts in window | LEN_IN | S_CMD_ACTIVE | DMA mode |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 10719.930469 | 10719.931379 | 10721.952563 | **0** | 0 | 1 | 1 |
| 2 | 10722.097309 | 10722.098851 | 10724.128676 | **0** | 0 | 1 | 1 |
| 3 | 10724.273270 | 10724.274814 | 10726.304552 | **0** | 0 | 1 | 1 |
| 4 | 10726.448473 | 10726.450005 | 10728.480676 | **0** | 0 | 1 | 1 |

- **RX was armed before every command**: `qcom_geni_serial_start_rx_dma` →
  `geni_se_rx_dma_prep` returned **0** twelve times (`len=0x800`), including the
  reopen immediately before each command (`rx_prep` at 10719.928712, ret=0).
- **The GENI ISR was completely silent for 2.02–2.03 s** after each command TX
  completed. IRQ 127 rose by exactly **+36** over the cycle, equal to the 36
  captured `qcom_geni_serial_isr` entries — i.e. every GENI interrupt happened
  during setup/teardown, **none** inside a wait window.
- At each timeout (`qca_read_soc_version` return), the SE registers read:
  `gst=0x41000` (**bit 12 = S_GENI_CMD_ACTIVE set**, plus undocumented bit 18),
  `dmam=1` (DMA mode), `sirq=0`, `mirq=0`, `rxirq=0`,
  **`rlen=SE_DMA_RX_LEN_IN=0`**, `stale=160`, `mclk=0x21`, `csel=0`.
- Conclusion (OBSERVED): the RX DMA engine was armed, clocked and waiting, and
  **the serial engine never saw a single start bit, byte, EOT or error**
  (`RX_EOT`/`RX_DMA_DONE`/`RX_SBE`/`RX_RESET_DONE` all zero). A response with
  even one byte would have raised `RX_EOT` within ~1.39 ms (160 bit periods
  @115200) and produced an ISR, plus `LEN_IN > 0`.
- The zero-length path is excluded too: it would print
  `"serial engine reports 0 RX bytes in!"` (`handle_rx_dma`, 7.0
  `qcom_geni_serial.c:906-910`) and disarm RX; that warning never appears.

## 2. UART clock and baud are exact

- `dev_pm_opp_set_rate` was captured at every rate change: the SE clock is a
  fixed **7,372,800 Hz** (`0x708000`, 48 calls) — the only level in the clock
  table, `CLK_SEL=0`.
- `GENI_SER_M_CLK_CFG = 0x21`: `SER_CLK_EN=1`, `CLK_DIV=2`.
- With the SM8150 QUP oversampling of 32 (QUP < 2.5), actual baud =
  7,372,800 / (2 × 32) = **115,200 exactly** (and 2,400 would be divider 96).
- So the ON pulse and `0xfc00` were shifted at exactly the baud the WCN3990
  expects; baud accuracy is **CONFIRMED**, closing that earlier open point.

## 3. Rails: enabled, ~1.5 ms before the OFF pulse

- `regulator_bulk_enable(num=4)` at each attempt start: 10719.803890,
  10721.971443, 10724.147629, 10726.323727 (OBSERVED).
- **Rail-enable → first OFF byte = 1.48 ms**; ON pulse write at +16.2 ms after
  rail enable; OFF TX-done → ON write = 9.83 ms. Vendor Android uses 20–100 ms
  before the first pulse and 50–100 ms between them — the mainline sequence is
  much faster, but see §5: this is no longer the leading explanation.
- All rails returned to `use=0` after the cycle; no rail error was logged.

## 4. THE ROOT CAUSE: the RX pad (GPIO46) is muxed to GPIO, not to `qup13`

Direct hardware register read after the session (read-only kprobe fetch from the
**east** TLMM tile; the first attempt in-session used the west tile and returned
zeros — corrected here):

| Pin | UART function | `CFG` (mux/drive/pull) | `IO` input level | Meaning |
| --- | --- | --- | --- | --- |
| GPIO43 CTS | module → host | **0x4** | 0 | mux = `qup13` (func 1), 2 mA, no pull |
| GPIO44 RTS | host → module | **0x4** | 1 | mux = `qup13`, idle high |
| GPIO45 TX | host → module | **0x4** | 1 | mux = `qup13`, idle high |
| **GPIO46 RX** | **module → host** | **0x0** | 0 | **mux = GPIO (func 0)**, `INTR_CFG=0xE2` (wake IRQ configured) |

The three output/CTS pins are correctly `qup13`; **only the RX pin is GPIO**.
The device is bound and running, so this is the steady state during the failed
attempts (no pinctrl write happens after probe — see the chain below).

### Mechanism (UPSTREAM source, every link verified)

1. `tools/phase3/build_bt_dtb2.py` gave the UART node
   `pinctrl-names = "default"` (single state) **and**
   `interrupts-extended = <&intc GIC_SPI 585 LEVEL_HIGH>, <&tlmm 46 EDGE_FALLING>`
   (the second entry is the dedicated wake IRQ on the RX pad).
2. Driver core applies the `default` state at probe → all four pads mux
   `qup13`, pinctrl core records `p->state = default`
   (`pinctrl/core.c:1377-1383`, early return when `p->state == state`).
3. `qcom_geni_serial_probe()` (7.0 `qcom_geni_serial.c:1889-1904`) requests the
   wake IRQ via `dev_pm_set_dedicated_wake_irq()`. On request,
   `irq_request_resources` runs `msm_gpio_irq_reqres()`
   (`drivers/pinctrl/qcom/pinctrl-msm.c:1195-1252`), which calls
   `msm_pinmux_request_gpio()` → `msm_pinmux_set_mux(gpio_func)`:
   **GPIO46 hardware mux is switched to GPIO** (and its intr_cfg programmed).
   This write bypasses the pinctrl core, so `p->state` still says `default`.
4. On every port open, `qcom_geni_serial_runtime_resume()` →
   `geni_se_resources_on()` → `pinctrl_pm_select_default_state(se->dev)` →
   `pinctrl_select_state(p, default)` → **returns 0 immediately because
   `p->state` is already `default`** → the pad is never muxed back.
5. On close, `geni_se_resources_off()` → `pinctrl_pm_select_sleep_state()`;
   the node has **no `sleep` state**, so that is a no-op as well.
6. Net: **GPIO46 remains a GPIO input forever.** The UART RX input inside the
   SE is left floating/constant, so no start bit can ever be detected. TX, RTS
   and CTS are untouched, which is exactly why every TX-side probe passed.

### Why the validated references do not have this bug

- `sm8150-google-flame.dts:1174-1181` and
  `sm8150-xiaomi-vayu-common.dtsi` define **`pinctrl-names = "default", "sleep"`
  with a sleep state that muxes all four pins to `gpio`**. The sleep state makes
  `p->state` change on close, so each reopen really re-applies `default`
  (repairing the wake-IRQ mux). The validated hotdog 6.16 bring-up
  (`Sr-0w/hotdog-linux-bringup` patch 0025, r15) uses exactly that pattern.
- The working OnePlus 7 Pro mainline DT has **no wake IRQ at all** (only the
  GIC interrupt), so nothing ever muxes GPIO46 away.
- Our bt3 DT is the only combination with a wake IRQ **and** a single
  `default` state: the one configuration that loses RX permanently.

### Cross-checks that now make sense

- IRQ128 (TLMM GPIO46 "wakeup") counts +1 per cycle **at rail-off**: it fires
  because GPIO46 is a GPIO input, not UART RX. This was previously dismissed as
  an artifact; it was in fact the smoking gun.
- `pinctrl` debugfs reported `function qup13` for pin 46 because it prints the
  *desired* state, not the hardware mux — that is why the earlier audit's
  "pinctrl is correct" was wrong.
- The earlier "controller is silent" conclusion is **REFUTED as the primary
  cause**: no host RX was ever possible. Whether the controller itself is
  healthy is UNVERIFIED until the fix is tested.

---

## 5. Corrections to the Phase 2 documents

| # | Earlier statement | Correction |
| --- | --- | --- |
| C12 | "Pinmux `qup13` verified live; pinctrl is correct." | Debugfs shows the requested state only. Hardware register read: GPIO43/44/45 = 0x4 (`qup13`), **GPIO46 = 0x0 (GPIO)**. |
| C13 | "No RX DMA completion ⇒ controller silent; fault is module-side." | Host RX was never connected to the pad. The failure is a **device-tree/mux defect in our DTB builder**, not (necessarily) the module. |
| C14 | "RX engine may have lost a real response (class F/G)." | RX engine was armed, idle and error-free for 2.03 s every time; **no byte entered it**. GENI RX software is exonerated. |
| C15 | "Baud accuracy unverified." | Exact 115200 confirmed via opp rate + divider + oversampling. |
| C16 | "The wake IRQ counter is no evidence." | It is evidence of GPIO-function on the RX pad (it fires on rail transitions because the pin is GPIO input). |

## 6. Fix v1 (prepared, NOT deployed)

**Change:** remove the second (`&tlmm 46`) interrupt from the UART node; keep
only the GIC SPI 585 interrupt. The wake IRQ is not needed for bring-up; the
pinctrl default state remains as is. This matches the working OnePlus 7 Pro DT
and is a single behavioural variable.

- Script: `tools/phase3/build_bt_dtb_fix.py` (derived from `build_bt_dtb2.py`;
  leaves the inherited plain `interrupts = <0 585 4>` untouched and does not
  create `interrupts-extended`).
- Candidate DTB: `artifacts/pmos/2026-11-21-bt/fix/bt-fix1.dtb`
  (98,509 B, SHA-256 `cca0e95e706f45939e3696840bdde0dbf7dd986f114911b9f2b32efab59fda40`).
  Verified: plain `interrupts`, no `interrupts-extended`, BT child and all four
  supplies unchanged; diff against bt3 is exactly the interrupt property.
- Candidate boot image: `artifacts/pmos/2026-11-21-bt/fix/ufs-production-bt4.img`
  (27,566,080 B, SHA-256 `8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b`),
  built offline from the verified upstream baseline
  (`220cb07f…`): vmlinuz, initramfs and cmdline byte-identical, only the appended
  DTB replaced (98,519 B region = page-aligned 98,509 B DTB).
- Alternative for later (reference-faithful, keeps wake-up): add the
  flame/vayu/hotdog `qup-uart13-sleep` state (`function = "gpio"`) and
  `pinctrl-names = "default", "sleep"`. With that, attempt 1 after probe can
  still see the stolen pin, but the automatic retry cycle re-applies `default`
  and attempts 2–4 would work. Do not combine both changes in the first test.

**Expected result of v1:** the first `0xfc00` after boot gets a response; dmesg
shows `Bluetooth: hci0: QCA setup on UART is completed` instead of `tx timeout`;
`SE_DMA_RX_LEN_IN` becomes non-zero if measured; firmware `crnv21.bin`
`crbtfw21.tlv` are already installed in `/lib/firmware/qca` (verified on device).

**Falsification:** if the timeout persists with the fixed DTB, the pin mux is
not the whole story (next suspects: module really silent, RX pad/board open) and
the electrical procedure applies.

## 7. Limitations

- Root-cause register evidence was taken **after** the session, not inside the
  wait window (no second trigger was authorised). It is valid as steady state
  because the no-op chain means no pinctrl write occurs after probe; but it is
  not a sampled time series.
- The first in-session pad fetch used the wrong TLMM tile (west instead of east)
  and returned zeros; the corrected east-tile read was taken afterwards and is
  the one reported here.
- The module's own health is still UNVERIFIED: it was never heard, and its TX
  pad level with rails on was not sampled.

## 8. Archives

`artifacts/bt-investigation/2026-11-21-padrx/`:
`preflight.txt`, `run-console.txt`, `trace.txt` (501 lines), `kprobes-armed.txt`,
`irq-before.txt`, `irq-after.txt`, `irq-127-128-after.txt`, `dmesg-after.txt`,
`regulator-after.txt`, `runtime-status.txt`, `pinmux-after.txt`,
`pinconf-after.txt`, `pad-registers-post-session.txt`, `run-padrx.sh`,
`arm-probes.dryrun.sh`, `padval-validate.sh`, `padval-validate-output.txt`,
`dump-node.py`, `dump-serial.py`, `dump-state.py`, trace tar `btp2.tar.gz`.
