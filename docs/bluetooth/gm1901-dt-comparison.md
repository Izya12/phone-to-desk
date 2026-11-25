# GM1901 Bluetooth device-tree comparison — stock, mainline, reference, hotdog

> **CORRECTION 2026-11-21.** The verdict below ("no property-level defect") is
> superseded. The bt3 DT combined the TLMM GPIO46 wake interrupt with a single
> `default` pinctrl state; at probe the wake-IRQ request muxes GPIO46 (UART RX)
> to the **GPIO** function, and without a `sleep` state the pinctrl core never
> re-applies the default state (early return when `p->state == state`), so RX
> stays disconnected. Hardware registers read 0x4 (`qup13`) on GPIO43/44/45 and
> **0x0 (GPIO)** on GPIO46. See
> [`phase2-padrx-results.md`](phase2-padrx-results.md). The comparison below
> remains valid as the pre-experiment analysis.

Prepared 2026-11-21. Offline analysis of this unit's own stock artifacts plus
the pinned kernel tree and public reference sources.
Labels: **OBSERVED**, **UPSTREAM**, **INFERRED**, **UNVERIFIED**.

Sources:

1. **Stock GM1901 (this unit)**: base DTB `boot_b.img` dtsi 18857 / msm-id 339 v2
   (`docs/evidence/2026-11-20-phase0/device-dump/boot_b.json`) merged with
   `dtbo_b.img` entry 1 (dtsi 18857, pcb 12–55) by
   `tools/phase3/stock_bt_wiring.py`; output preserved in
   `artifacts/phase3-wireless/20261121-103253/stock-bt-wiring.txt` and
   `…-pinctrl.txt`.
2. **Current mainline port (guacamoleb)**: `sm8150-oneplus-guacamoleb.dts`
   from `docs/evidence/2026-11-20-phase0/upstream-port/0004-…patch` +
   `sm8150-oneplus-common.dtsi`; boot DTBs from
   `artifacts/pmos/2026-11-21-production/ufs-production-g3.dtb` (98,028 B) and
   the bt3 DTB extracted from `ufs-production-bt3.img` (98,525 B,
   SHA-256 `392226ba…d3301`).
3. **Validated working reference (OnePlus 7T Pro `hotdog`, mainline 6.16)**:
   `Sr-0w/hotdog-linux-bringup` patch 0025 (`…enable-wcn3990-bluetooth.patch`)
   and 0026 (`…select-wcn3990-firmware.patch`); evidence summary
   `docs/evidence/2026-08-04-mainline616-bluetooth.md` (r14/r15).
   Local analysis: `docs/bluetooth/_analysis/hotdog-working-bt-dt.md`.
4. **In-tree SM8150 references**: `sm8150-google-flame.dts` and
   `sm8150-xiaomi-vayu-common.dtsi` (`sm8150-mtp.dts` has no WCN3990 node;
   kernel mirror
   `artifacts/src/kernel-7.0.0-sm8150/arch/arm64/boot/dts/qcom/`).

Verdict up front: **the bt3 DT is faithful to the upstream WCN3990 contract and
to the validated hotdog configuration.** No property-level defect was found
that can explain a silent controller. The one material difference to the stock
tree is a *design* difference (stock keeps UART pins as GPIO until the vendor
driver selects its "active" state; mainline muxes them to `qup13` from probe),
and the one gap versus the hotdog reference is cosmetic (no sleep pinctrl
state). Both are analysed below.

---

## 1. Hardware mapping — verified, not assumed

| Item | Stock GM1901 (merged DTBO entry 1) | Mainline bt3 | Status |
| --- | --- | --- | --- |
| BT serial engine | `/soc/qcom,qup_uart@0xc8c000`, `qcom,msm-geni-serial-hs`, `status=ok` | `serial@c8c000` under `geniqup@cc0000`, `qcom,geni-uart`, `status=okay` | MATCH (SE13, QUPv3 wrap2 SE3) |
| Pins / function | gpio43 CTS, gpio44 RTS, gpio45 TX, gpio46 RX, function `qup13` | same four pins, `function="qup13"`, drive 2 | MATCH |
| Interrupt | GIC SPI 585 (vendor node) | `interrupts-extended = <&intc 0 585 4>, <&tlmm 46 2>` | MATCH + wake line (upstream-style) |
| Clocks | `se`, `m-ahb`, `s-ahb` (vendor driver) | `clocks = <&gcc GCC_QUPV3_WRAP2_S3_CLK>`, `clock-names="se"` (AHB clocks live on the wrapper node in mainline) | EXPECTED DIFFERENCE |
| BT supplies | `qca,bt-vdd-core = pm8150_l7` (1.8 V), `-pa = pm8150l_l2` (1.304 V), `-ldo = pm8150l_l11` (3.0–3.312 V) | `vddxo = vreg_l7a_1p8`, `vddrf = vreg_l2c_1p3`, `vddch0 = vreg_l11c_3p3`, **plus `vddio = vreg_l1a_0p75` (752 mV)** | MATCH + mandatory mainline 4th rail |
| 0.75 V "logic" rail | not modelled by the vendor BT power node | `vddio-supply = <&vreg_l1a_0p75>` — same rail the Wi-Fi node uses as `vdd-0.8-cx-mx` | CONSISTENT (shared combo-chip rail) |
| GPIO / reset / enable line | none (`qca,wcn3990` has only 3 supplies + voltage/current levels) | none (`enable-gpios` absent, `swctrl` absent) | MATCH (pulse-based enable only) |
| 32.768 kHz clock | not described | not described (`susclk` NULL; `clk_prepare_enable(NULL)` no-op) | MATCH (clock assumed always-on from PMIC) |
| Firmware | `bluetooth` partition holds `CRBTFW21.TLV` + `CRNV21.BIN` (rev 21) | `firmware-name = "crnv21.bin", "crbtfw21.tlv"` | MATCH (rev 21 = validated hotdog revision) |
| Max speed | vendor `qca,bt-...` no max-speed; Android default 3 Mbaud | `max-speed = <3200000>` | MATCH with reference |

The stock firmware partition (dump: `artifacts/phase3-wireless/20261121-103253/bluetooth-fw-contents.txt`)
contains `CRBTFW11/20/21.TLV`, `CRNV11/20/21.BIN` and per-PCB NVM
`CRNV21.B44/.B46/.B47/.B55/.B71`, i.e. a **WCN3990-class module on revision 21**
— identical generation to the working hotdog unit. It also contains
`APBTFW10/11` files for other modules, so the pick was revision-driven.

---

## 2. Full property matrix

### 2.1 Bluetooth child node

| Property | Stock GM1901 (vendor) | Mainline bt3 | Hotdog r15 (working) | sm8150 refs (flame/vayu) |
| --- | --- | --- | --- | --- |
| compatible | `qca,wcn3990` (platform node under `/vendor`) | `qcom,wcn3990-bt` | `qcom,wcn3990-bt` | `qcom,wcn3990-bt` |
| vddio-supply | — (not modelled) | `vreg_l1a_0p75` (752 mV) | `vreg_l1a_0p75` | `vreg_l1a_0p75` |
| vddxo-supply | `pm8150_l7` | `vreg_l7a_1p8` | `vreg_l7a_1p8` | `vreg_l7a_1p8` |
| vddrf-supply | `pm8150l_l2` | `vreg_l2c_1p3` | `vreg_l2c_1p3` | `vreg_l2c_1p3` |
| vddch0-supply | `pm8150l_l11` | `vreg_l11c_3p3` | `vreg_l11c_3p3` | `vreg_l11c_3p3` |
| vddch1-supply | — | — | — (Wi-Fi node only: `vdd-3.3-ch1`) | — |
| enable-gpios | — | — | — | — |
| clocks / clock-names | — | — | — | — |
| max-speed | — | 3,200,000 | 3,200,000 | 3,200,000 |
| firmware-name | — (vendor fixed names) | `"crnv21.bin\0crbtfw21.tlv"` | `"crnv21.bin","crbtfw21.tlv"` (patch 0026) | vayu: `crnv21.bin`, `crbtfw21.tlv` |
| pinctrl-* | — | — | — | — |
| status | ok | (inherited okay) | okay | okay |

Conclusion: **property-for-property identical to the validated hotdog node.**

### 2.2 UART node

| Property | Stock GM1901 | Mainline bt3 | Hotdog r15 | flame/vayu |
| --- | --- | --- | --- | --- |
| compatible | `qcom,msm-geni-serial-hs` | `qcom,geni-uart` | `qcom,geni-uart` | `qcom,geni-uart` |
| status | `ok` | `okay` | `okay` | `okay` |
| interrupts | GIC SPI 585 | `interrupts-extended` (GIC + TLMM 46 falling) | same | same |
| pinctrl-names | `default`,`active`,`sleep` | `default` | `default`,`sleep` | `default`,`sleep`? (flame: only sleep state defined) |
| pinctrl-0 (default/active) | default = **GPIO** function with pulls; active = `qup13` | **`qup13`** all four pins, drive 2, bias-disable | **not defined** (relies on bootloader DTBO) | not defined in tree |
| sleep state | yes (GPIO + pulls) | **no** | yes (`gpio` + per-pin pulls) | yes |
| clocks | se + m-ahb + s-ahb | `se` only | `se` only | `se` only |
| dmas | — (vendor driver) | none (7.0.0 uses SE-internal DMA) | `&gpi_dma2` enabled at board level (not used by v6.16 UART driver either) | none |

Notes, all verified in source or artifacts:

- The stock **default** state does *not* mux the pins: it keeps GPIO43–46 as
  `function="gpio"` with pulls (gpio43/44/46 pull-down, gpio45 pull-up), and
  the vendor driver switches to its **active** state (`function="qup13"`,
  CTS/RX bias-disable, RTS pull-down, TX pull-up) when it opens the port.
  The mainline model is the inverse: one `default` state with `qup13` and
  bias-disable that is applied from probe. This is the standard upstream
  approach and is what flame/vayu/our port use.
- Our explicit default state is **required** on this device: unlike the hotdog
  bring-up, the GM1901 boots with **dtbo erased** (project direct-boot
  requirement, see the DTS header comment in patch 0004), so there is no
  OnePlus bootloader DTBO to pre-mux GPIO43–46. Without our state the UART
  would drive unmuxed pads. The mux was verified live
  (`bt-pinmux-check.txt`: all four pins owned by `c8c000.serial`, function
  `qup13`).
- Missing **sleep** pinctrl state: harmless. `pinctrl_pm_select_sleep_state()`
  returns 0 when the state is absent (`drivers/pinctrl/core.c:1608-1615`
  returns 0 for `IS_ERR(state)`), and `pinctrl_pm_select_default_state()`
  re-applies nothing because the default state never changed. The pins simply
  stay in `qup13` across port close/open. It is a cosmetic parity gap with the
  hotdog reference, not a functional one.
- `dmas`: the pinned 7.0.0 GENI UART driver uses the SE's **internal** DMA
  engine (`geni_se_tx_dma_prep`/`geni_se_rx_dma_prep`,
  `drivers/soc/qcom/qcom-geni-se.c:797/849`, `dma_map_single` on the wrapper).
  It never requests a GPI DMA channel; `sm8150.dtsi` defines no `dmas` on any
  UART node (uart2, uart9, uart13 verified). Hence the hotdog patch 0016
  `&gpi_dma2` enablement is **not** a BT UART prerequisite and its absence on
  GM1901 is not a defect.

### 2.3 Aliases / line numbering

| | Stock | Mainline bt3 | Hotdog r15 |
| --- | --- | --- | --- |
| alias | vendor path, no mainline alias | `hsuart0 = &uart13` | no alias for uart13; `serial0 = &uart2` only |
| resulting tty | n/a | `ttyHS0` (hsuart fallback, `qcom_geni_serial.c:1798-1804`) | `ttyHS1` (ida allocation after highest serial alias) |
| effect on BT | — | none: serdev binds through the child node, not `/dev/ttyHSn` | none |

The v1 experiment failed here (`serial0` claimed for uart13 → boot abort); the
current `hsuart0` approach is supported explicitly by the driver and is
equivalent to the hotdog line-numbering outcome for BT purposes.

---

## 3. Stock-vs-mainline difference table (electrical relevance)

| # | Difference | Could it explain a silent controller? | Assessment |
| --- | --- | --- | --- |
| D1 | Stock keeps pins as GPIO until "active"; mainline muxes from probe | No — mainline mux verified live (`qup13`) | benign design difference |
| D2 | Stock `active` state sets RTS pull-down + TX pull-up; mainline default uses bias-disable for all four | **Possibly** for the pulse-decoder circuit if the SE leaves TX high-Z in some state; during the pulse the SE drives TX, so unlikely | INFERRED low risk; a candidate for a cheap DT experiment |
| D3 | No sleep pinctrl state | No — pinctrl core treats absence as "no state" (source-verified) | benign |
| D4 | Stock vendor BT power node models 3 rails; mainline requires 4 and adds `vddio = l1a_0p75` | No evidence of a wiring mismatch: the same four-rail model is used by flame/vayu/hotdog; the rail is shared with the Wi-Fi node (`vdd-0.8-cx-mx`) | benign/consistent |
| D5 | `vddch1` absent (hotdog's Wi-Fi uses PM8150L L10 for CH1) | No BT evidence; stock GM1901 Wi-Fi node has ch0 only | board difference, not BT |
| D6 | Stock has no 32.768 kHz clock property; mainline `susclk` is optional and NULL | Only if the module's sleep clock is not always-on; identical to hotdog/flame/vayu | benign/consistent |
| D7 | Board boots with DTBO erased (hotdog boots with stock DTBO applied) | **UNVERIFIED** — see §4 | environment difference worth remembering |
| D8 | `interrupts-extended` second entry (TLMM 46) present; stock overlay did not add one | No — verified the pin stayed muxed to `qup13`; the wake IRQ is only a wake source | benign |

---

## 4. What the DT cannot explain, and the one environment difference

The DT now matches a configuration that has been hardware-validated on a
sibling board (hotdog r15) with the same chip revision, same supplies, same
pins, same firmware names, same pulse-only enable mechanism. Therefore no
property-level DT defect remains as a plausible root cause of "controller
never answers".

However, one **boot-environment** difference exists and must be recorded:

- Hotdog's working DTB deliberately matches the stock identification
  (`oplus,dtsi_no = <19801>`, `oplus,pcb_range = <12 55>`, `qcom,board-id =
  <8 0>`) and provides `__symbols__` compatibility names so that the OnePlus
  bootloader applies a filtered **stock DTBO** to the mainline DTB at boot.
- GM1901 currently boots with **dtbo erased** (required by this project's
  direct-boot approach). Any bootloader-time hardware setup that the stock
  overlay/bootloader performs for the BT subsystem is therefore absent.

**UNVERIFIED** whether this matters for WCN3990: the aspects one would expect
the bootloader to touch (UART pinmux, SE protocol, regulator state) were all
either verified as correct in Linux (`qup13` mux; SE already reports
`GENI_SE_UART`, so no SE-firmware load was needed) or are driver-driven. It is
kept on the hypothesis list because it is the only systematic difference that
remains between the two boards.

---

## 5. Baseline protection

The UFS HS-G3 production DTB (`ufs-production-g3.dtb`, 98,028 B, inside the
`f94d801f…` image) remains the protected baseline. The bt3 image differs from
it by exactly the appended DTB (98525 B) and the recomputed header fields;
`verify-bt3.txt` proves the change is additive: +2 nodes
(`/soc@0/geniqup@cc0000/serial@c8c000/bluetooth`,
`/soc@0/pinctrl@3100000/qup-uart13-default-state`), properties changed only on
`/aliases`, `/soc@0/geniqup@cc0000`, `/soc@0/geniqup@cc0000/serial@c8c000`.
No UFS, regulator, or other node was touched.

---

## 6. Conclusion

- The BT DT contract is complete and correct for `qcom,wcn3990-bt` on
  `qcom,geni-uart`: four mandatory supplies, no enable GPIO (pulse-only
  enable), no clock, correct pins/function, wake IRQ, 3 Mbaud max,
  revision-21 firmware names.
- The only real deltas vs stock are intentional mainline conventions; the only
  delta vs the validated hotdog reference is the missing sleep pinctrl state
  (cosmetic) and the erased-DTBO boot environment (unverified relevance).
- Therefore **the DT is not the leading suspect for the 0xfc00 timeout**; the
  investigation must move to the UART/power-pulse execution path and to
  hardware observability.
