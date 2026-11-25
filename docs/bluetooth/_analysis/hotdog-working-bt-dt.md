# Working hotdog (OnePlus 7T Pro, SM8150) WCN3990 Bluetooth device tree — reconstruction

Target repository: `Sr-0w/hotdog-linux-bringup` at commit
`47087509c4289c2580c54f5433e55366b2e00445` (`main`).
Working revision: **r15** (kernel `6.16.0-sm8150`, build `#16-oneplus-hotdog-mainline616`).
Purpose: extract the exact BT configuration so it can be compared against an
OnePlus 7 (`guacamoleb`, GM1901) DT.

Fact labels used below follow the project rules:
**OBSERVED** = stated in hardware evidence inside the repo, **UPSTREAM** = verbatim
content of the upstream/primary source named, **INFERRED** = my deduction with
basis, **NOT FOUND** = searched and absent.

The hotdog Bluetooth support is **not** a driver patch: it is entirely device-tree
plus the packaged firmware. No patch in either kernel aport touches
`drivers/bluetooth/hci_qca.c`, `drivers/bluetooth/btqca.c`,
`drivers/tty/serial/qcom_geni_serial.c`, or Bluetooth regulator/power sequencing.

---

## 0. Where the configuration lives (source map)

The `linux-oneplus-hotdog-mainline616` aport is a large numbered patch series on
top of `ClearStaff/linux-sm8150-mainline-hotdog@403b56c33e2ccdda25d90378970a5e5b928dee19`
(6.16.0). The DTS file is `arch/arm64/boot/dts/qcom/sm8150-oneplus-hotdog.dts`,
which after patch `0015` includes a shared board DTSI
`sm8150-oneplus-common.dtsi` (guacamole/hotdog/hotdogb common base).

| Fact | File | URL |
|---|---|---|
| BT DT node + sleep pins (r14 change) | `.../0025-arm64-dts-hotdog-enable-wcn3990-bluetooth.patch` | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/0025-arm64-dts-hotdog-enable-wcn3990-bluetooth.patch> |
| `firmware-name` selection (r15 change) | `.../0026-arm64-dts-hotdog-select-wcn3990-firmware.patch` | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/0026-arm64-dts-hotdog-select-wcn3990-firmware.patch> |
| Base DTS rewrite, aliases, `sm8150-oneplus-common.dtsi` include | `.../0015-arm64-dts-hotdog-source-v43-hardware-contract.patch` | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/0015-arm64-dts-hotdog-source-v43-hardware-contract.patch> |
| `&qupv3_id_2` + `&gpi_dma2` enablement (UART13 prerequisites) | `.../0016-arm64-dts-hotdog-enable-s6sy761-touchscreen.patch` | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/0016-arm64-dts-hotdog-enable-s6sy761-touchscreen.patch> |
| WCN3990 Wi-Fi rails (same PMIC rails as BT) | `.../0021-arm64-dts-hotdog-enable-wcn3990-wifi.patch` | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/0021-arm64-dts-hotdog-enable-wcn3990-wifi.patch> |
| MPSS / WLFW dependency, 5th WLAN rail | `.../0022-arm64-dts-hotdog-complete-wcn3990-mpss.patch` | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/0022-arm64-dts-hotdog-complete-wcn3990-mpss.patch> |
| Patch list / base commit | `.../APKBUILD` (pkgrel 181, `_commit=403b56c...`) | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/APKBUILD> |
| Firmware package layout | `firmware-oneplus-hotdog/APKBUILD` | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/firmware-oneplus-hotdog/APKBUILD> |
| Hardware evidence (r14/r15) | `docs/evidence/2026-08-04-mainline616-bluetooth.md` | <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/docs/evidence/2026-08-04-mainline616-bluetooth.md> |
| Base board DTS (pre-0015) — proves no BT/UART13 existed there | `ClearStaff/.../sm8150-oneplus-hotdog.dts` | <https://raw.githubusercontent.com/ClearStaff/linux-sm8150-mainline-hotdog/403b56c33e2ccdda25d90378970a5e5b928dee19/arch/arm64/boot/dts/qcom/sm8150-oneplus-hotdog.dts> |
| Common DTSI — proves no aliases/BT/pinctrl are inherited | `ClearStaff/.../sm8150-oneplus-common.dtsi` | <https://raw.githubusercontent.com/ClearStaff/linux-sm8150-mainline-hotdog/403b56c33e2ccdda25d90378970a5e5b928dee19/arch/arm64/boot/dts/qcom/sm8150-oneplus-common.dtsi> |
| Driver semantics (verbatim, unpatched in this kernel) | Linux v6.16 `hci_qca.c`, `btqca.c`, `qcom_geni_serial.c` | <https://raw.githubusercontent.com/torvalds/linux/v6.16/drivers/bluetooth/hci_qca.c> · <https://raw.githubusercontent.com/torvalds/linux/v6.16/drivers/bluetooth/btqca.c> · <https://raw.githubusercontent.com/torvalds/linux/v6.16/drivers/tty/serial/qcom_geni_serial.c> |

OBSERVED (evidence doc, r14/r15):
> "Add the WCN3990 serdev child, its logic supply, and the device-specific sleep
> pin state for GPIOs 43 through 46." (commit message of 0025)
> "UART13 registered as `ttyHS1` at `0xc8c000`" and `Bluetooth: hci0: QCA setup on
> UART is completed` (r15 hardware log).

---

## 1. (a) The Bluetooth DT node — verbatim

### 1.1 Final assembled node

Assembled from patch **0025** (node body) + patch **0026** (`firmware-name` line,
inserted immediately after `compatible`). UPSTREAM for both hunks; the merge order
is INFERRED only in the sense that the two patches apply to the same file.

```dts
&uart13 {
	status = "okay";

	/delete-property/ interrupts;
	interrupts-extended = <&intc GIC_SPI 585 IRQ_TYPE_LEVEL_HIGH>,
			      <&tlmm 46 IRQ_TYPE_EDGE_FALLING>;

	pinctrl-names = "default", "sleep";
	pinctrl-1 = <&qup_uart13_sleep>;

	bluetooth {
		compatible = "qcom,wcn3990-bt";
		firmware-name = "crnv21.bin", "crbtfw21.tlv";
		vddio-supply = <&vreg_l1a_0p75>;
		vddxo-supply = <&vreg_l7a_1p8>;
		vddrf-supply = <&vreg_l2c_1p3>;
		vddch0-supply = <&vreg_l11c_3p3>;
		max-speed = <3200000>;
	};
};
```

Source: <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/0025-arm64-dts-hotdog-enable-wcn3990-bluetooth.patch>
(and `0026` for the `firmware-name` line).

### 1.2 Raw hunk 0025 (exact patch text)

```dts
+&uart13 {
+	status = "okay";
+
+	/delete-property/ interrupts;
+	interrupts-extended = <&intc GIC_SPI 585 IRQ_TYPE_LEVEL_HIGH>,
+			      <&tlmm 46 IRQ_TYPE_EDGE_FALLING>;
+
+	pinctrl-names = "default", "sleep";
+	pinctrl-1 = <&qup_uart13_sleep>;
+
+	bluetooth {
+		compatible = "qcom,wcn3990-bt";
+		vddio-supply = <&vreg_l1a_0p75>;
+		vddxo-supply = <&vreg_l7a_1p8>;
+		vddrf-supply = <&vreg_l2c_1p3>;
+		vddch0-supply = <&vreg_l11c_3p3>;
+		max-speed = <3200000>;
+	};
+};
```

Commit message of 0025 (UPSTREAM, states the electrical intent):

> The HD1913 stock DTBO enables the four-wire QUPv3 serial engine at
> 0xc8c000 for Bluetooth and supplies the WCN3990 from PM8150 L7,
> PM8150L L2, and PM8150L L11. These match the SM8150 mainline UART13
> description and the WCN3990 supplies used by other upstream SM8150
> devices.

### 1.3 Raw hunk 0026 (exact patch text)

```dts
 	bluetooth {
 		compatible = "qcom,wcn3990-bt";
+		firmware-name = "crnv21.bin", "crbtfw21.tlv";
 		vddio-supply = <&vreg_l1a_0p75>;
```

Commit message of 0026:

> The HD1913 controller identifies itself with ROM version 0x1001, which
> causes the generic QCA filename derivation to request revision 01. The
> device firmware instead provides and successfully runs revision 21.
> Select the Hotdog NVM and rampatch names explicitly using the standard
> two-entry firmware-name property.

### 1.4 What the node does **not** contain (all NOT FOUND in the working DT)

| Property | Status in hotdog DT | Consequence / driver behaviour |
|---|---|---|
| `enable-gpios` / `bt-en` GPIO | **absent** | WCN3990 path uses regulator sequencing + UART power-pulse, not BT_EN. `devm_gpiod_get_optional(..., "enable", ...)` ⇒ NULL is legal. |
| `susclk` / any `clocks` / `clock-names` | **absent** | `devm_clk_get_optional(&serdev->dev, NULL)` ⇒ NULL is legal; `clk_prepare_enable(NULL)` is a no-op. No 32.768 kHz clock is described. |
| 32.768 kHz reference clock | **absent** | `SUSCLK_RATE_32KHZ` (32768) is only used on the non-WCN399x (`default`) branch of `qca_serdev_probe`; the WCN3990 branch never sets a rate. |
| `qcom,sw-ctrl-gpios` (`swctrl`) | **absent** | Only required for WCN6750/6855/7850. |
| `qcom,local-bd-address-broken` | **absent** | Not needed; BD address read from NVM/firmware. |
| `interrupts` on `bluetooth` child | **absent** | BT has no own IRQ line; wake-up is via the UART's second interrupt (GPIO46). |
| `status` on `bluetooth` child | **absent** | Defaults to enabled once the parent probes. |
| `vddch1-supply` on BT | **absent** | Only the WLAN node uses `ch1`; BT uses `vddch0` only. |

---

## 2. (b) The pinctrl states for GPIOs 43–46 — verbatim

### 2.1 The only state that exists: `qup_uart13_sleep` (added by 0025)

```dts
+	qup_uart13_sleep: qup-uart13-sleep-state {
+		pinmux {
+			pins = "gpio43", "gpio44", "gpio45", "gpio46";
+			function = "gpio";
+		};
+
+		cts-pins {
+			pins = "gpio43";
+			drive-strength = <2>;
+			bias-disable;
+		};
+
+		rts-pins {
+			pins = "gpio44";
+			drive-strength = <2>;
+			bias-pull-down;
+		};
+
+		tx-pins {
+			pins = "gpio45";
+			drive-strength = <2>;
+			bias-pull-up;
+		};
+
+		rx-pins {
+			pins = "gpio46";
+			drive-strength = <2>;
+			bias-disable;
+		};
+	};
```

Source: 0025 patch, added at the end of `&tlmm` (the hunk appends it after the
touchscreen `ts-int-default-state` node).

Electrical summary (UPSTREAM, from the code above):

| Pin | Sleep function | Drive | Bias |
|---|---|---|---|
| GPIO43 (CTS) | `gpio` | 2 mA | `bias-disable` |
| GPIO44 (RTS) | `gpio` | 2 mA | `bias-pull-down` |
| GPIO45 (TX) | `gpio` | 2 mA | `bias-pull-up` |
| GPIO46 (RX) | `gpio` | 2 mA | `bias-disable` |

Sleep state = all four pins leave the QUP function and become plain GPIOs with
defined bias, which is what the r14 report means by "sleep pins".

### 2.2 Is there a *default* state? → **NOT FOUND**

* `pinctrl-names = "default", "sleep";` is declared, but **only** `pinctrl-1`
  (sleep) is assigned. There is **no** `pinctrl-0` and **no** active/
  default state node for GPIOs 43–46 anywhere in the working DT.
* The base board DTS before 0015 (`sm8150-oneplus-hotdog.dts` at
  `ClearStaff@403b56c`) has **no** UART13 node and **no** QUP pin states; its
  `&tlmm` contains only touch/QUAT-MI2S states.
* `sm8150-oneplus-common.dtsi` at the same commit has **no** aliases, **no**
  UART13/BT node, and its `&tlmm` contains only `tp_irq_active`,
  `tp_rst_active`, `tp_1v8_active` (GPIO122/54/119).
* In every patch read in full here (`0015`, `0016`, `0021`–`0026`, `0156`) only
  `0025` defines GPIO43–46 states; `0025` and `0026` are the only two patches in
  the series whose content concerns the BT UART.

INFERRED consequence for the comparison target: the working hotdog DT never
programs the **active** QUP mux for the BT UART in Linux. Active pinmux is
supplied by the OnePlus bootloader, which applies a filtered HD1913 stock DTBO
to the mainline DTB — this is explicitly documented in patch 0015, which defines
`__symbols__` entries for the overlay to resolve:

```dts
+	/*
+	 * Compatibility names consumed by the filtered HD1913 bootloader DTBO.
+	 * They point at existing mainline nodes and can disappear once the
+	 * remaining DTBO fragments have been moved into this source tree.
+	 */
+	__symbols__ {
+		ufsphy_mem = "/soc@0/phy@1d87000";
+		ufshc_mem = "/soc@0/ufshc@1d84000";
+		...
+	};
```

A guacamoleb DT that does **not** get the OnePlus DTBO applied must instead
provide its own `default` pinctrl state with the QUP function for GPIO43–46
(otherwise the UART will drive unmuxed pads).

---

## 3. (c) Aliases, label resolution and interrupt properties

### 3.1 Aliases in the working DT (verbatim, from 0015)

```dts
+	aliases {
+		serial0 = &uart2;
+		display0 = &framebuffer0;
+	};
```

Source: <https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/linux-oneplus-hotdog-mainline616/0015-arm64-dts-hotdog-source-v43-hardware-contract.patch>

**There is no alias for UART13/BT**: no `serial1`, no `serial13`, no `hsuart0`,
no `bluetooth0`, no `bt0`. (Searched 0015, 0025, 0026 and the remaining DTS
patches; the final `0156` integration patch contains no DTS hunk touching
aliases or UART13/BT — verified by reading the whole 76,956-byte patch.)

### 3.2 Why it is `ttyHS1` and not `ttyHS0` (UPSTREAM, v6.16 driver)

`drivers/tty/serial/qcom_geni_serial.c` (unpatched in this kernel):

```c
#define GENI_UART_PORTS			3
...
static struct uart_driver qcom_geni_uart_driver = {
	.owner = THIS_MODULE,
	.driver_name = "qcom_geni_uart",
	.dev_name = "ttyHS",
	.nr =  GENI_UART_PORTS,
};
...
static struct qcom_geni_serial_port *get_port_from_line(int line, bool console)
{
	...
	} else {
		int max_alias_num = of_alias_get_highest_id("serial");

		if (line < 0 || line >= nr_ports)
			line = ida_alloc_range(&port_ida, max_alias_num + 1, nr_ports, GFP_KERNEL);
		else
			line = ida_alloc_range(&port_ida, line, nr_ports, GFP_KERNEL);
	...
}
...
	} else {
		drv = &qcom_geni_uart_driver;
		line = of_alias_get_id(pdev->dev.of_node, "serial");
		if (line == -ENODEV) /* compat with non-standard aliases */
			line = of_alias_get_id(pdev->dev.of_node, "hsuart");
	}
```

Mechanism (INFERRED from the code above, consistent with the OBSERVED `ttyHS1`):

1. `uart13` has **no** `serial` alias → `of_alias_get_id()` returns `-ENODEV`;
   it has no `hsuart` alias either, so `line < 0`.
2. `of_alias_get_highest_id("serial")` returns **0**, because the DT contains
   `serial0 = &uart2`.
3. The driver therefore allocates from `max_alias_num + 1 == 1`, giving
   `uport->line = 1` → **`ttyHS1`**.

So the `serial0 = &uart2` alias is functionally significant even though `uart2`
itself is not enabled by the mainline616 DTS: it pins the dynamic allocation of
the *next* alias-less QUP UART to line 1.

Comparison notes for guacamoleb:
* With **no** `serial0` alias, `of_alias_get_highest_id("serial")` returns
  `-ENODEV`(-19); `max_alias_num + 1` is then 0 or negative — behaviour must be
  checked on the target, but the port would be `ttyHS0` in the common case.
* `hsuart0 = &uart13` is an *alternative* alias the driver explicitly supports
  and would map it to line 0 → `ttyHS0`.
* The BT stack itself does not depend on the name: `hci_uart` binds over serdev
  to the `bluetooth` child node, not to `/dev/ttyHSn`. The line number only
  matters for logs, udev rules and manual `hciattach`.

### 3.3 Interrupt properties (verbatim, 0025)

```dts
+	/delete-property/ interrupts;
+	interrupts-extended = <&intc GIC_SPI 585 IRQ_TYPE_LEVEL_HIGH>,
+			      <&tlmm 46 IRQ_TYPE_EDGE_FALLING>;
```

* `interrupts` had to be deleted: the SoC DTSI `uart13` node already declares
  `interrupts`, and DT forbids having both `interrupts` and
  `interrupts-extended`.
* First entry `GIC_SPI 585 IRQ_TYPE_LEVEL_HIGH` = the GENI serial-engine IRQ
  (same interrupt as the inherited property, re-expressed).
* Second entry `&tlmm 46 IRQ_TYPE_EDGE_FALLING` = GPIO46 (the UART RX/BT wake
  line) as a secondary IRQ. UPSTREAM driver mapping: `platform_get_irq(pdev, 0)`
  is `uport->irq`; `platform_get_irq_optional(pdev, 1)` becomes
  `port->wakeup_irq` → `dev_pm_set_dedicated_wake_irq()`. Losing this second
  entry does not block BT, it only removes host wake-up from the controller.

---

## 4. (d) Clocks and regulators

### 4.1 Regulators — exactly four supplies, names fixed by the driver

`drivers/bluetooth/hci_qca.c` (v6.16, unpatched):

```c
static const struct qca_device_data qca_soc_data_wcn3990 __maybe_unused = {
	.soc_type = QCA_WCN3990,
	.vregs = (struct qca_vreg []) {
		{ "vddio", 15000  },
		{ "vddxo", 80000  },
		{ "vddrf", 300000 },
		{ "vddch0", 450000 },
	},
	.num_vregs = 4,
};
```

and they are acquired as a bulk set — **all four are mandatory** for
`qcom,wcn3990-bt` (`qca_init_regulators()` → `devm_regulator_bulk_get()`; a
missing one makes probe fail with "Failed to init regulators"):

| DT property | Phandle in hotdog DT | PMIC rail | Nominal voltage (DT) | Driver load |
|---|---|---|---|---|
| `vddio-supply` | `&vreg_l1a_0p75` | PM8150 LDO1 (a1) | 752000 µV | 15 mA |
| `vddxo-supply` | `&vreg_l7a_1p8` | PM8150 LDO7 (a7) | 1800000 µV | 80 mA |
| `vddrf-supply` | `&vreg_l2c_1p3` | PM8150L LDO2 (c2) | 1304000 µV | 300 mA |
| `vddch0-supply` | `&vreg_l11c_3p3` | PM8150L LDO11 (c11) | 3000000–3312000 µV | 450 mA |

Rail definitions (UPSTREAM, `sm8150-oneplus-common.dtsi`):
`vreg_l1a_0p75` 752000 µV, `vreg_l7a_1p8` 1800000 µV, `vreg_l2c_1p3` 1304000 µV,
`vreg_l11c_3p3` 3000000–3312000 µV, all `regulator-initial-mode = <RPMH_REGULATOR_MODE_HPM>`.
Source DTSI:
<https://raw.githubusercontent.com/ClearStaff/linux-sm8150-mainline-hotdog/403b56c33e2ccdda25d90378970a5e5b928dee19/arch/arm64/boot/dts/qcom/sm8150-oneplus-common.dtsi>

Shared-rail note (INFERRED): `vddch0` reuses the same PM8150L L11 rail that the
WLAN node calls `vdd-3.3-ch0-supply`, so the BT and WLAN 3.3 V channel supplies
are the same regulator instance.

Power sequencing (UPSTREAM, `hci_qca.c`): for WCN399x the driver
**enables** the four regulators and then the optional suspend clock in
`qca_regulator_enable()`; shutdown is the reverse — `host_set_baudrate(2400)`,
`qca_send_power_pulse(hu, false)`, `qca_regulator_disable()`:

```c
	switch (soc_type) {
	case QCA_WCN3988:
	case QCA_WCN3990:
	case QCA_WCN3991:
	case QCA_WCN3998:
		host_set_baudrate(hu, 2400);
		qca_send_power_pulse(hu, false);
		qca_regulator_disable(qcadev);
		break;
```

### 4.2 Clocks — none in the DT

* The `bluetooth` node has **no** `clocks`/`clock-names` property.
* Patch 0025/0026 add **no** `clocks`/`clock-names` to `&uart13` either. The
  UART's SE clock / interconnect votes come from the SoC `sm8150.dtsi` node
  (label `uart13`, `reg = <0xc8c000 …>`) and are never overridden.
* No 32.768 kHz reference is described for BT on hotdog. UPSTREAM code shows the
  WCN3990 branch tolerates this: `qca_serdev` stores `struct clk *susclk`
  obtained with `devm_clk_get_optional(&serdev->dev, NULL)`, and
  `SUSCLK_RATE_32KHZ` (32768) is applied only in the non-WCN399x `default`
  branch via `devm_clk_get_optional_enabled_with_rate()`.

### 4.3 Speed

```dts
+		max-speed = <3200000>;
```

UPSTREAM driver: `device_property_read_u32(&serdev->dev, "max-speed", &qcadev->oper_speed)`
→ `hu->oper_speed`, i.e. 3.2 Mbaud operating speed after patch download
(`qca_proto.oper_speed` default is 3000000, 115200 init speed).
Bandwidth analysis: the SM8150 GENI UART loopback `cts-rts-swap`/`rx-tx-swap`
properties are **absent** (not needed).

### 4.4 UART wrapper prerequisites (easy to miss)

UART13 sits in QUPv3 wrapper 2. Enabling the SE alone is not enough; the wrapper
and its GPI DMA provider must be enabled (`qcom_geni_uart_pops` uses DMA for
TX/RX, which needs `gpi_dma2`). Patch 0016 does this (UPSTREAM):

```dts
+&qupv3_id_2 {
+	status = "okay";
+};
+
+&gpi_dma2 {
+	status = "okay";
+};
```

Note that patch 0015 had *removed* the unconditional `&qupv3_id_0/1/2
{status = "okay";}` blocks from the old DTS, so wrapper 2 is re-enabled only by
0016 (the touchscreen patch) — i.e. **the BT path depends on the touchscreen
patch for its QUP wrapper and DMA provider**. A minimal DT must enable both
explicitly.

---

## 5. (e) Kernel patches relevant to Bluetooth

Series: `aports/device/testing/linux-oneplus-hotdog-mainline616/` (156 patches,
`pkgrel=181`, base `ClearStaff/linux-sm8150-mainline-hotdog@403b56c`).

| Patch | One-line summary | BT relevance |
|---|---|---|
| `0015-arm64-dts-hotdog-source-v43-hardware-contract.patch` | Rewrites the hotdog DTS onto `sm8150-oneplus-common.dtsi`; adds `aliases { serial0 = &uart2; display0 = &framebuffer0; }`, `__symbols__` for the bootloader DTBO, `/delete-property/ iommus` on QUPv3 wrapper 1. | Provides the `serial0` alias that determines `ttyHS1`; removes blanket QUP wrapper enables. |
| `0016-arm64-dts-hotdog-enable-s6sy761-touchscreen.patch` | Adds TS pinctrl + `&i2c17`; **enables `&qupv3_id_2` and `&gpi_dma2`**. | Hard prerequisite for UART13 (wrapper + GPI DMA). |
| `0021-arm64-dts-hotdog-enable-wcn3990-wifi.patch` | `&wifi` okay + 4 WLAN rails (`vdd-0.8-cx-mx`/`1.8-xo`/`1.3-rfa`/`3.3-ch0`). | Same PMIC rails as BT; Wi-Fi coexistence. |
| `0022-arm64-dts-hotdog-complete-wcn3990-mpss.patch` | Starts MPSS (`firmware-name` modem.mbn) and adds `vdd-3.3-ch1-supply`. | WLFW QMI / MPSS dependency shared with WCN3990 bring-up. |
| `0023-arm64-dts-hotdog-isolate-mpss-rmtfs.patch` | Restores the Hotdog-specific RMTFS reservation at `0xfc201000`. | Needed for MPSS/WCN3990 services. |
| `0024-arm64-dts-hotdog-enable-wifi-after-rmtfs.patch` | Re-enables Wi-Fi after RMTFS is correct. | Same subsystem. |
| **`0025-arm64-dts-hotdog-enable-wcn3990-bluetooth.patch`** | **The BT node**: `&uart13` okay, `interrupts-extended`, `pinctrl-names`/`pinctrl-1` sleep state, `bluetooth` serdev child, 4 supplies, `max-speed`. | **This is the BT change.** |
| **`0026-arm64-dts-hotdog-select-wcn3990-firmware.patch`** | Adds `firmware-name = "crnv21.bin", "crbtfw21.tlv";` to the BT child. | **This is the r15 firmware fix.** |

Explicit negative findings (all NOT FOUND):

* **No** patch touches `drivers/bluetooth/hci_qca.c`.
* **No** patch touches `drivers/bluetooth/btqca.c` or any other
  `drivers/bluetooth/*`.
* **No** patch touches `drivers/tty/serial/qcom_geni_serial.c`. (The only GENI
  patch is `0138-i2c-qcom-geni-keep-transfers-in-fifo-mode.patch`, which touches
  `drivers/i2c/busses/i2c-qcom-geni.c`, **not** the serial driver.)
* **No** Bluetooth-specific regulator/power-sequencing patch exists; sequencing is
  the stock `regulator_bulk_enable/disable` in `hci_qca.c`.
* `0156-hotdog-integrate-validated-runtime-fixes.patch` (76,956 B, the final
  squashed "net kernel delta") contains **no** occurrence of `hci_qca`,
  `btqca`, `bluetooth`, `wcn3990`, `uart13`, `serdev` or `qca` — verified by
  text search over the complete patch body.

`aports/device/testing/linux-postmarketos-sm8150-staging/` (the other directory
named in the task) contains exactly one DTS patch,
`0001-arm64-dts-qcom-add-oneplus-hotdog.patch` (6.8.7 staging kernel). That DTS
is a **minimal** tree: `aliases { serial0 = &uart2; }`, `&uart2 { status =
"okay"; }`, no `&uart13`, no `bluetooth` node, no GPIO43–46 pinctrl, no
WCN3990 Bluetooth at all. Its `APKBUILD` lists only that one patch. So this
directory is irrelevant to the working BT configuration — the BT work exists
only in the `mainline616` aport.

---

## 6. (f) Firmware package layout and `firmware-name` arity

### 6.1 Package layout (UPSTREAM, `firmware-oneplus-hotdog/APKBUILD`)

```sh
	$pkgname-bluetooth:bluetooth
...
bluetooth() {
	pkgdesc="OnePlus hotdog Bluetooth firmware"

	install -Dm644 "$builddir"/crbtfw*.tlv -t \
		"$subpkgdir/lib/firmware/qca/"
	install -Dm644 "$builddir"/crnv*.bin -t \
		"$subpkgdir/lib/firmware/qca/"
}
```

So the `firmware-oneplus-hotdog-bluetooth` subpackage installs **globbed**
`crbtfw*.tlv` and `crnv*.bin` into `/lib/firmware/qca/` (i.e. `crbtfw21.tlv` and
`crnv21.bin` plus whatever other revisions the vendor tarball has, revision 21
being the one the HD1913 runs). URL:
<https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/aports/device/testing/firmware-oneplus-hotdog/APKBUILD>

There is **no** `qca/` prefix in the DT names; the driver adds it.

### 6.2 Arity and index order of `firmware-name`

```dts
firmware-name = "crnv21.bin", "crbtfw21.tlv";
```

Two cells, and the order is **NVM first, rampatch second**. UPSTREAM
`hci_qca.c`:

```c
struct qca_serdev {
	...
	const char *firmware_name[2];
};
...
	device_property_read_string_array(&serdev->dev, "firmware-name",
					 qcadev->firmware_name, ARRAY_SIZE(qcadev->firmware_name));
...
static const char *qca_get_firmware_name(struct hci_uart *hu)   /* index 0 → NVM */
{
	...
		return qsd->firmware_name[0];
}
static const char *qca_get_rampatch_name(struct hci_uart *hu)   /* index 1 → rampatch */
{
	...
		return qsd->firmware_name[1];
}
```

UPSTREAM `btqca.c` then prefixes `qca/` and uses them verbatim:

```c
	/* Download rampatch file */
	config.type = TLV_TYPE_PATCH;
	if (rampatch_name) {
		snprintf(config.fwname, sizeof(config.fwname), "qca/%s", rampatch_name);
	} else { ... "qca/crbtfw%02x.tlv", rom_ver ... }
...
	/* Download NVM configuration */
	config.type = TLV_TYPE_NVM;
	if (firmware_name) {
		/* The firmware name has an extension, use it directly */
		if (qca_filename_has_extension(firmware_name)) {
			snprintf(config.fwname, sizeof(config.fwname), "qca/%s", firmware_name);
		} else { ... }
```

Consequences:
1. Both cells must be present in this order, else rampatch/NVM swap.
2. Because both names carry a file extension, `btqca` skips the board-id lookup
   and revision derivation entirely — this is precisely what fixed r14's
   wrong `qca/crbtfw01.tlv` request. OBSERVED r15 log:
   `QCA Downloading qca/crbtfw21.tlv` → `QCA Downloading qca/crnv21.bin` →
   `QCA setup on UART is completed`.

---

## 7. (g) Hotdog had vs. a minimal DT might lack

| Item | hotdog working DT | Risk if a minimal DT omits it |
|---|---|---|
| `&qupv3_id_2 { status = "okay"; }` | yes (via 0016) | UART13 never probes (no `ttyHS*`, no serdev). |
| `&gpi_dma2 { status = "okay"; }` | yes (via 0016) | SE probes but DMA TX/RX fails; hci_uart cannot move data. |
| All four supplies `vddio/vddxo/vddrf/vddch0` | yes (PM8150 L1/L7, PM8150L L2/L11) | `devm_regulator_bulk_get()` fails → serdev probe fails → no `hci0`. A minimal DT missing one rail is a hard failure, unlike Wi-Fi where rails are optional-ish by name. |
| `max-speed = <3200000>` | yes | Falls back to 3 Mbaud `qca_proto.oper_speed`; usually still works but is not the validated config. |
| `firmware-name` 2-cell (NVM, rampatch) | `"crnv21.bin", "crbtfw21.tlv"` | Driver derives `qca/crbtfw01.tlv` / `qca/crnv01.bin` from ROM 0x1001 (OBSERVED r14 failure) and requires aliases in the firmware package. Also omitting it means no board-id/extension shortcut. |
| Second interrupt `&tlmm 46 IRQ_TYPE_EDGE_FALLING` | yes | BT still works; host wake-up from controller (and `wakeup_irq` PM wiring) is lost. |
| `/delete-property/ interrupts;` | yes | DT invalid/`interrupts` vs `interrupts-extended` conflict — driver regressed to the SoC IRQ only or the DTB fails schema checks ("source-built DTB also passes the official device-tree schema checks" — OBSERVED). |
| `pinctrl-names = "default", "sleep"` + `pinctrl-1` sleep state (GPIO43–46 → gpio, 2 mA, cts/rx disable, rts pull-down, tx pull-up) | yes | No sleep pin state; SE runtime suspend leaves the pads in the active QUP mux, losing the validated low-power/idle behaviour. Note the *active* mux is **not** in this DT — it comes from the bootloader DTBO. |
| Active/default pinmux for GPIO43–46 | **not in DT** (bootloader DTBO) | A device without the OnePlus DTBO overlay **must** add its own `default` pinctrl state with the QUP function; otherwise the UART drives unmuxed pads. |
| `serial0 = &uart2;` alias | yes | Changes `ttyHS` line allocation: with the alias, the alias-less UART13 becomes `ttyHS1`; without it, likely `ttyHS0`. Functionally irrelevant to serdev BT, relevant to logs/udev. |
| 32.768 kHz / any clock on BT/UART | **not present** | Nothing to port; the driver tolerates a missing optional clock. Do **not** add a fake susclk. |
| `enable-gpios` | **not present** | Not needed for WCN3990 (regulator + UART power-pulse sequencing). |
| MPSS + RMTFS/WLFW provisioned (0022–0024) | yes | Not strictly required for BT HCI bring-up, but the WCN3990 subsystem shares MPSS/QMI dependencies in this port; Wi-Fi/coexistence needs it. |
| Firmware installed as `/lib/firmware/qca/crbtfw21.tlv` + `crnv21.bin` | yes (`firmware-oneplus-hotdog-bluetooth`) | `request_firmware("qca/crbtfw21.tlv")` fails → `QCA Failed to download patch`, no `hci0` setup. |

---

## 8. Open items / not verifiable from this repo

* **NOT FOUND**: the exact `default` (active) pinctrl state for GPIO43–46 in any
  in-repo file — it does not exist; see §2.2.
* **NOT VERIFIED**: the full SoC-side `uart13` node (clock names, interconnect
  paths, `reg`, wrapper address) — the file `arch/arm64/boot/dts/qcom/sm8150.dtsi`
  in the base tree was not fetched verbatim (large file); the only UART13 facts
  used here are the ones the patches themselves show (`reg` 0xc8c000 per the
  evidence doc and the 0025 commit message, `GIC_SPI 585`, and the wrapper/GPIO
  DMA enablement from 0016).
* **OBSERVED** stability caveat from the evidence doc: one r15 run entered
  Qualcomm `05c6:900e` at ~275 s uptime with no panic; repeated 600 s / 900 s
  isolation windows were clean. Active BT + HID is validated; suspend/resume is
  not.
* The r16 display-only candidate keeps this BT contract unchanged (OBSERVED,
  evidence doc).

---

### Appendix A — minimal "port this to guacamoleb" checklist derived from the above

1. Enable the QUPv3 wrapper that hosts the BT SE **and** its `gpi_dma` provider.
2. Point the BT UART node at the right serial engine, `status = "okay"`, and give
   it `interrupts-extended` = `<SE GIC irq>` + `<tlmm RX-gpio IRQ_TYPE_EDGE_FALLING>`
   (delete inherited `interrupts`).
3. Add the WCN3990 serdev child with `compatible = "qcom,wcn3990-bt"`,
   `firmware-name = "<nvm>.bin", "<rampatch>.tlv"`, the four supplies
   (`vddio`, `vddxo`, `vddrf`, `vddch0`) and `max-speed`.
4. Provide a `default` pinctrl state for the four UART pads **unless** the
   bootloader applies a stock DTBO that already muxes them (check `__symbols__`
   style overlay behaviour on the target), plus the `sleep` state.
5. Install the firmware into `/lib/firmware/qca/`.
