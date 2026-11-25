# Reference comparison — SM8150 DisplayPort Alt Mode and USB-C host

Goal: reconstruct the minimal, evidence-backed device-tree recipe that made USB-C
host mode and DisplayPort Alt Mode work on SM8150 mainline, for adaptation to the
OnePlus 7 (`guacamoleb`, GM1901). Research date 2026-11-21; no hardware touched.

Labels: **OBSERVED** = read from the cited source (URL or local path);
**UPSTREAM** = read from upstream Linux; **INFERRED** = conclusion, basis stated.
In condensed excerpts several `port@N` blocks may share a line and diff markers
may be folded onto one line; property names and values are verbatim, and each
condensation is marked.

## 1. Scope and method

| Ref | What | Pin |
|---|---|---|
| R1 | `Sr-0w/hotdog-linux-bringup` — working OnePlus 7T Pro (`hotdog`) SM8150 port | patches @ `47087509c4289c2580c54f5433e55366b2e00445`; docs @ `main` |
| R2 | Upstream `arch/arm64/boot/dts/qcom/sm8150-hdk.dts` | tag `v6.16` |
| R3 | OnePlus 7 Pro (`guacamole`) postmarketOS port — closest board family | `TheDankMan94/oneplus7pro-postmarketos` @ `621a307d16a7a20987b31bf2e70273df23019635`, local `artifacts/ksrc/tmp/github/oneplus7pro-postmarketos` |
| R4 | Our `guacamoleb` baseline | `artifacts/src/kernel-7.0.0-sm8150` (Linux 7.0.0) + `docs/evidence/2026-11-20-phase0/upstream-port/0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch` |
| R5 | Stock GM1901 device tree (vendor Android) | stock base FDT #4 from `artifacts/device/2026-11-20-slot-b/boot_b.img` + `dtbo_b.img` entry 1; extracted per `gm1901-hardware-topology.md` |

Method (**OBSERVED**): HTTP fetch of the §7 URLs; GitHub API listing of the hotdog
patch series and `docs/evidence`; code search `"card0-DP-1"` (1 hit) and
`"DisplayPort"` (29 hits); local `read`/`grep` of R3 and R4. The hotdog series is
numbered to `0156` (154 files; `0093`/`0094` absent — **OBSERVED** listing). Names
mentioning `usb`, `typec`, `superspeed`, `displayport`, `dp`, `role`, `phy`, `mdss`:
`0048`, `0049`, `0050`, `0051`, `0052`, `0151`, `0154`, plus `0037` (FSA4480),
which the filter misses but `0048` builds on (**INFERRED** from `0048`'s diff
terminating the `fsa4480_sbu_mux` endpoint that `0037` creates).

## 2. Verified working reference: OnePlus 7T Pro (hotdog)

**OBSERVED**: the feature is **device tree only**. The evidence doc lists
`CONFIG_TYPEC`, `CONFIG_TYPEC_TCPM`, `CONFIG_TYPEC_QCOM_PMIC`,
`CONFIG_TYPEC_MUX_FSA4480`, `CONFIG_USB_ROLE_SWITCH`,
`CONFIG_REGULATOR_QCOM_USB_VBUS`, `CONFIG_USB_DWC3_DUAL_ROLE`, `CONFIG_USB_XHCI_HCD`,
`CONFIG_USB_STORAGE` as already enabled: "This was a device-tree gap only."

### 2.1 The three ordered DT patches

**(a) `0037-arm64-dts-hotdog-enable-fsa4480-discovery.patch`** — purpose
(**OBSERVED**): describe the FSA4480 before any Type-C policy; "The HD1913 stock
runtime tree places the FSA4480 USB-C analog switch at address 0x42 on QUPv3
wrapper 0 serial engine 4. Its active-low enable is GPIO 100." Endpoint exposed
but left dangling on purpose. No prerequisites. Changed (**OBSERVED**, condensed):

```dts
&tlmm { fsa_usbc_ana_en: fsa-usbc-ana-en-state { pins = "gpio100";
	function = "gpio"; drive-strength = <2>; bias-disable; output-low; }; };
&qupv3_id_0 { /delete-property/ iommus; status = "okay"; };
&i2c4 {
	/delete-property/ dmas;
	/delete-property/ dma-names;
	clock-frequency = <100000>;
	status = "okay";
	typec-mux@42 {
		compatible = "fcs,fsa4480";
		reg = <0x42>;
		pinctrl-names = "default";
		pinctrl-0 = <&fsa_usbc_ana_en>;
		mode-switch;
		orientation-switch;
		port { fsa4480_sbu_mux: endpoint {}; };
	};
};
```

**(b) `0048-arm64-dts-hotdog-enable-usb-role-switching.patch`** — purpose
(**OBSERVED**): the controller "is pinned to peripheral mode, so the port can only
ever be a device. Nothing drives a role switch, the PM8150B Type-C block stays
disabled, and its VBUS regulator is never enabled". Explicitly **USB 2.0 only**
(QMP PHY stays disabled, `maximum-speed = "high-speed"` stays). Prereqs: `0037`
and `#include <dt-bindings/usb/pd.h>` for `PDO_FIXED()`. Changed (**OBSERVED**,
`port@N` blocks condensed):

```dts
&usb_1_dwc3 { dr_mode = "otg"; maximum-speed = "high-speed";
	phys = <&usb_1_hsphy>; phy-names = "usb2-phy"; usb-role-switch; };
&usb_1_dwc3_hs { remote-endpoint = <&pm8150b_role_switch_in>; };
&pm8150b_vbus { status = "okay"; };
&pm8150b_typec {
	vdd-pdphy-supply = <&vdda_usb_hs_3p1>;
	status = "okay";
	connector {
		compatible = "usb-c-connector";
		power-role = "dual"; data-role = "dual"; self-powered;
		source-pdos = <PDO_FIXED(5000, 3000, ...)>;
		sink-pdos   = <PDO_FIXED(5000, 3000, ...)>;
		op-sink-microwatt = <10000000>;
		ports {
			port@0 { pm8150b_role_switch_in: endpoint {
				remote-endpoint = <&usb_1_dwc3_hs>; }; };
			port@1 { pm8150b_sbu_mux_in: endpoint {
				remote-endpoint = <&fsa4480_sbu_mux>; }; };
		};
	};
};
```

Note (**OBSERVED**): no `regulator-min/max-microamp` on `&pm8150b_vbus`, unlike HDK.

**(c) `0049-arm64-dts-hotdog-enable-superspeed-and-displayport.patch`** — purpose
(**OBSERVED**): undo the USB-2.0-only description ("the combo PHY was forced off,
the controller was capped to high speed and given the high-speed PHY alone, and the
USB block was told to take the UTMI clock as its pipe clock"); enable the DP
controller on two lanes; add a DP altmode. States the port numbering: "port@0 is
the data role, port@1 is the SuperSpeed and DisplayPort mux on the combo PHY, and
port@2 is the SBU mux. The FSA4480 moves from port@1 to port@2." Prereqs: `0048`,
FSA4480 from `0037`. Changed (**OBSERVED**, diff markers folded):

```dts
&usb_1 { /* remove qcom,select-utmi-as-pipe-clk */ status = "okay"; };
&usb_1_qmpphy { /* was status="disabled" */ orientation-switch; };
&usb_1_qmpphy_out { remote-endpoint = <&pm8150b_typec_mux_in>; };
&usb_1_dwc3 { dr_mode = "otg"; usb-role-switch;
	/* removed: maximum-speed="high-speed", phys=<&usb_1_hsphy>,
	   phy-names="usb2-phy" */ };
&mdss_dp { status = "okay"; };
&mdss_dp_out { data-lanes = <0 1>; };
/* inside connector: */
	altmodes { displayport {
		svid = /bits/ 16 <0xff01>;
		vdo = <0x00001c46>; }; };
/* ports: */	port@1 { pm8150b_typec_mux_in: endpoint {
			remote-endpoint = <&usb_1_qmpphy_out>; }; };
		port@2 { pm8150b_sbu_mux_in: endpoint {   /* moved from port@1 */
			remote-endpoint = <&fsa4480_sbu_mux>; }; };
```

**INFERRED** (basis: `0049` only deletes the board's `status = "disabled"` and
never writes `status = "okay"` for `usb_1_qmpphy`): hotdog relies on the SoC
`.dtsi` default there; upstream HDK sets it explicitly.

### 2.2 Evidence that it works

Source `docs/evidence/2026-08-07-mainline616-usb-role.md` (URL in §7). Tested
(**OBSERVED**): mainline-oriented 6.16 kernel booted as
`#43-oneplus-hotdog-mainline616`; plain host PC, powered Type-C dock, and a SanDisk
Cruzer Fit `0781:5571` through the dock; then `r43` (`0049`) re-tested on the same
dock for SuperSpeed and video.

**Role switch** (**OBSERVED**): before the patches `/sys/class/typec` did not
exist. Host PC:

```
/sys/class/typec/port0   power_role source [sink]   data_role host [device]
  usb_power_delivery_revision 3.0   /sys/class/typec/port0-partner  (PC seen)
usb_vbus 0 users 2000mA   c440000.spmi:pmic@2:typec@1500-vdd-vbus
```

Powered dock — host while still a power sink (**OBSERVED**):

```
/sys/class/typec/port0   power_role source [sink]   data_role [host] device
pm8150b-charger online=1 status=Full
tcpm-source-psy-...typec@1500 online=1   usb_vbus 0 users
```

**Enumeration** (**OBSERVED**): `usb1` `1d6b:0002`, `usb2` `1d6b:0003` root hubs;
`1-1` `05e3:0610` 4-port hub; `1-1.1` `0bda:8153` RTL8153 → `r8152 v1.12.13` →
`eth0` (no carrier, `ethtool` "Link detected: no"); storage `0781:5571` →
`/dev/sdg`, 64 MiB read at 6.0 MB/s. After `r43`: `2-1` hub **5000**, `2-1.1`
RTL8153 **5000**, `usb2` root hub **10000**.

**DisplayPort Alt Mode actually working** (**OBSERVED**, verbatim):

```
/sys/class/typec/port0-partner/port0-partner.1   svid=ff01  active=yes
/sys/class/drm/card0-DP-1                        connected  enabled
modes: 2560x1440, 1920x1080, ...                 EDID: 384 bytes, MAG 271QPX
/sys/kernel/debug/dri/0/state   connector[36]: DP-1   crtc=crtc-1
```

Doc states (**OBSERVED**): DP controller binds to the DPU (`bound
ae90000.displayport-controller`), `typec_displayport` altmode driver loads, EDID
read, CRTC assigned, internal DSI panel keeps its own connector/CRTC. Monitor
**MAG 271QPX**, preferred `2560x1440@59.95`; 60 Hz visually correct, 120 Hz
permanently corrupt. `dp_debug` (**OBSERVED**): 2-lane HBR2, budget ~8.64 Gbps —
@120: 497,750 kHz, 18 bpp, ~8.96 Gbps (over budget); @60: 241,500 kHz, 30 bpp,
~7.25 Gbps (fits). The doc calls the 120 Hz behaviour a driver defect (no mode
pruning, silent drop to 18 bpp), not a DT problem.

**DP audio is NOT working** (**OBSERVED**, with `0050`–`0052` applied):
`qcom-q6afe: AFE enable for port 0x6020 failed -110`; `q6afe-dai: ASoC error
(-110): at snd_soc_dai_prepare() on DISPLAY_PORT_RX_0`. The ADSP-firmware
explanation is "a hypothesis, not a conclusion".

**Corroboration** (**OBSERVED**): `docs/status.md` "USB-C host / dock" — "… USB 3,
storage, Ethernet enumeration and **DisplayPort video at 2560x1440@60** work …
DP mode pruning, DP audio and docked suspend remain."
`docs/evidence/2026-08-20-smb5-v4-dock-validation.md` — "DisplayPort was reported
connected; this run did not repeat the earlier visual 2560x1440 confirmation"; an
unpowered dock "could not train its DisplayPort link and timed out."

## 3. Upstream reference: `sm8150-hdk.dts` (Linux v6.16)

**UPSTREAM** — `raw.githubusercontent.com/torvalds/linux/v6.16/arch/arm64/boot/dts/qcom/sm8150-hdk.dts`
(identical via `git.kernel.org/...?h=v6.16`). Condensed, values verbatim:

```dts
&pm8150b_typec {
	status = "okay";
	vdd-pdphy-supply = <&vreg_l2a_3p1>;
	connector {
		compatible = "usb-c-connector";
		power-role = "source"; data-role = "dual"; self-powered;
		source-pdos = <PDO_FIXED(5000, 3000, PDO_FIXED_DUAL_ROLE |
					 PDO_FIXED_USB_COMM | PDO_FIXED_DATA_SWAP)>;
		altmodes { displayport {
			svid = /bits/ 16 <0xff01>; vdo = <0x00001c46>; }; };
		ports {
			port@0 { pm8150b_hs_in: endpoint {
				remote-endpoint = <&usb_1_dwc3_hs>; }; };
			port@1 { pm8150b_typec_mux_in: endpoint {
				remote-endpoint = <&usb_1_qmpphy_out>; }; };
			port@2 { pm8150b_typec_sbu_out: endpoint {
				remote-endpoint = <&fsa4480_sbu_mux>; }; };
		};
	};
};
&i2c4 { clock-frequency = <100000>; status = "okay";
	typec-mux@42 { compatible = "fcs,fsa4480"; reg = <0x42>;
		interrupts-extended = <&tlmm 152 IRQ_TYPE_LEVEL_LOW>;
		vcc-supply = <&vreg_bob>; mode-switch; orientation-switch;
		port { fsa4480_sbu_mux: endpoint {
			remote-endpoint = <&pm8150b_typec_sbu_out>; }; }; }; };
&usb_1_qmpphy { status = "okay";
	vdda-phy-supply = <&vreg_l3c_1p2>;
	vdda-pll-supply = <&vreg_l18a_0p8>; orientation-switch; };
&usb_1_qmpphy_out { remote-endpoint = <&pm8150b_typec_mux_in>; };
&usb_1_dwc3 { dr_mode = "otg"; usb-role-switch; };
&usb_1_dwc3_hs { remote-endpoint = <&pm8150b_hs_in>; };
&pm8150b_vbus { regulator-min-microamp = <500000>;
	regulator-max-microamp = <3000000>; status = "okay"; };
&mdss { status = "okay"; };
&mdss_dp { status = "okay"; };
&mdss_dp_out { data-lanes = <0 1>; };
```

**Port numbering, common to R1/R2** (**OBSERVED** in `0049`'s message and R2):
connector `port@0` = data role (→ `usb_1_dwc3_hs`), `port@1` = SuperSpeed+DP mux
(→ `usb_1_qmpphy_out`), `port@2` = SBU/orientation mux (→ FSA4480). PHY side
(**UPSTREAM**, `sm8150.dtsi` lines 3566–3592): `port@0` = `usb_1_qmpphy_out`,
`port@1` = `usb_1_qmpphy_usb_ss_in` (→ `usb_1_dwc3_ss`), `port@2` =
`usb_1_qmpphy_dp_in` (→ `mdss_dp_out`) — the last two already wired in the SoC
`.dtsi`.

Differences (**OBSERVED**): HDK is `power-role = "source"`, no sink PDO, no
`op-sink-microwatt`; hotdog is `"dual"` with both PDOs and 10 W so it can sink from
a dock. HDK's FSA4480 has an interrupt on tlmm 152 and `vcc-supply`; hotdog's has
an enable GPIO (100) and neither.

## 4. OnePlus 7 Pro (`guacamole`) postmarketOS port — closest board family

Local snapshot (**OBSERVED**): `artifacts/ksrc/tmp/github/oneplus7pro-postmarketos`,
origin `https://github.com/TheDankMan94/oneplus7pro-postmarketos.git`, HEAD
`621a307d16a7a20987b31bf2e70273df23019635` (2026-11-07), kernel package
`linux-postmarketos-qcom-sm8150` on a 6.17-era mainline.

### 4.1 What its docs claim as verified

- **USB host/OTG verified 2026-10-12** (**OBSERVED**, `docs/PLAN.md:84-87`): before
  — "a USB thumb drive did not show up at all. The DWC3 controller (`usb@a600000`)
  was fixed to `dr_mode = "peripheral"`, and the PM8150B Type-C port (`typec@1500`)
  and VBUS regulator (`usb-vbus-regulator@1100`) were disabled." The fix was
  **device tree only** (config already had `TYPEC_QCOM_PMIC`, `USB_ROLE_SWITCH`,
  `USB_DWC3_DUAL_ROLE`, `REGULATOR_QCOM_USB_VBUS`), "Modelled on
  `hotdog-linux-bringup` patches 0048/0049." Verified: "a SanDisk thumb drive
  (`0781:55a9`) enumerated at SuperSpeed on `xhci-hcd` and opened in Files.
  Attached to a PC the port reports `[sink]` / `[device]`, USB gadget SSH works and
  the VBUS boost stays off."
- **README** (**OBSERVED**, `README.md:40`): "USB Host (OTG) — Working … a USB
  thumb drive enumerates at SuperSpeed and mounts in Files."
- **Type-C/PD patches `0021`/`0023`/`0024`** (**OBSERVED**, files in
  `device/testing/linux-postmarketos-qcom-sm8150/`): `0021-…typec-count-vbus-above-vsafe0v-as-present`,
  `0023-…typec-log-port-status-on-vbus-irq`, `0024-…typec-exit-the-sink-state-on-cc-only`.
  Per `CLAUDE.md:42` and `docs/PLAN.md:204-207`: `0021` also counts VBUS present
  when `TYPEC_SM_STATUS` is not at vSafe0V; `0023` is diagnostics only; `0024` sets
  `EXIT_SNK_BASED_ON_CC` (`TYPE_C_EXIT_STATE_CFG` bit 0, `0x1550`) at init.
- **9 V PD never reaches the PMIC; 5 V/3 A ceiling** (**OBSERVED**, `README.md:41`,
  `CLAUDE.md:42`, `docs/PLAN.md:207`): "9 V PD negotiates (kernel patches
  `0020`–`0024`) but the board never passes 9 V to the PMIC, so 15 W is the
  ceiling"; at 9 V the charger's `USBIN` ADC reads 0 V and the Type-C block reads
  vSafe0V — "a board-level over-voltage switch on the VBUS path is the likely
  reason". Conclusion: "5 V/3 A is the PD ceiling on this board."

### 4.2 Exact working DT shape

**OBSERVED** in `base_guacamole_working.dts` (flattened `dtc -I dtb -O dts`; all
cross-references numeric phandles):

```dts
usb-vbus-regulator@1100 {                       /* line 4427 */
	compatible = "qcom,pm8150b-vbus-reg"; status = "okay";
	reg = <0x1100>; phandle = <0xd5>; };
typec@1500 {                                    /* line 4434 */
	compatible = "qcom,pm8150b-typec"; status = "okay";
	reg = <0x1500 0x1700>;
	vdd-vbus-supply = <0xd5>;
	vdd-pdphy-supply = <0xad>;
	connector {
		compatible = "usb-c-connector";
		power-role = "dual"; data-role = "dual"; self-powered;
		source-pdos = <0x26019096>;
		sink-pdos = <0x2601912c>;
		op-sink-microwatt = <0xe4e1c0>;
		ports {
			port@0 { endpoint { remote-endpoint = <0x531>; phandle = <0x530>; }; };
			port@1 { endpoint { remote-endpoint = <0x532>; phandle = <0x533>; }; };
		};
	};
};
phy@88e8000 {                                   /* lines 3657-3703 */
	compatible = "qcom,sm8150-qmp-usb3-dp-phy";
	status = "okay";
	vdda-phy-supply = <0x6b>; vdda-pll-supply = <0x6a>;
	orientation-switch;
	ports {
		port@0 { endpoint { remote-endpoint = <0x533>; phandle = <0x532>; }; };
		port@1 { endpoint { remote-endpoint = <0xaf>;  phandle = <0xba>;  }; };
		port@2 { endpoint { remote-endpoint = <0xb0>;  phandle = <0xc7>;  }; };
	};
};
usb@a600000 {                                   /* lines 3793-3829 */
	compatible = "snps,dwc3";
	phys = <0xb8 0xb9 0x00>;                    /* usb2-phy, usb3-phy */
	phy-names = "usb2-phy", "usb3-phy";
	dr_mode = "otg";
	usb-role-switch;
	usb-psy-name = "pm8150b-charger";
	ports {
		port@0 { endpoint { remote-endpoint = <0x530>; phandle = <0x531>; }; };
		port@1 { endpoint { remote-endpoint = <0xba>;  phandle = <0xaf>;  }; };
	};
};
```

Resolving phandles (**OBSERVED**, same file): connector `port@0` ↔ DWC3 `port@0`
(data role); connector `port@1` ↔ QMP `port@0` (SS/DP mux); QMP `port@1` ↔ DWC3
`port@1` (SS); QMP `port@2` ↔ `displayport-controller@ae90000` `port@1` (DP). PDO
decode (**INFERRED** from the observed hex, consistent with `docs/PLAN.md:86`
"source PDO 5 V / 1.5 A, sink PDO 5 V / 3 A"): `0x26019096` = 5 V/1.5 A,
`0x2601912c` = 5 V/3 A, `0xe4e1c0` = 15,000,000 µW = 15 W. `vdd-pdphy-supply`
phandle `0xad` = PM8150 `ldo2`, `regulator-min/max-microvolt = <0x2ee000>` =
3,072,000 µV (**OBSERVED**, lines 5154–5158) — the same 3.1 V HS-PHY rail hotdog
calls `vdda_usb_hs_3p1`.

### 4.3 What the guacamole port does **not** implement

All **OBSERVED** in `base_guacamole_working.dts`: **no DP alt mode** (no `altmodes`
node anywhere; connector has only `port@0`/`port@1`, no `port@2`); **no FSA4480**
(string absent, so the SBU/orientation mux is unmodelled); **DP controller
disabled** (`displayport-controller@ae90000` `status = "disabled"`, line 4004, its
`port@1` still pointing at QMP `port@2`, and no `data-lanes` property); DP node has
`#sound-dai-cells = <0>` but no machine `dai-link` referencing it. Its
`display-subsystem@ae00000` is `status = "okay"` (line 3912) — internal display
works there, unlike our baseline.

## 5. Comparison matrix

Legend: **yes** = present/enabled in the cited source; **no** = absent or
disabled; **?** = not determinable. `[h]`=R1, `[hd]`=R2, `[g]`=R3, `[b]`=R4.

| # | Capability | hotdog 7T Pro | sm8150-hdk v6.16 | guacamole 7 Pro | guacamoleb baseline |
|---|---|---|---|---|---|
| 1 | PM8150B `typec@1500` enabled | yes `[h 0048]` | yes `[hd]` | yes `[g]` | **no** — `pm8150b.dtsi:63` disabled `[b]` |
| 2 | VBUS regulator enabled | yes `[h 0048]` | yes +500 mA…3 A `[hd]` | yes `[g]` | **no** — `pm8150b.dtsi:57` disabled `[b]` |
| 3 | connector + PDOs | yes — dual, src+sink, 10 W `[h 0048]` | yes — `"source"` only `[hd]` | yes — dual, 5 V/1.5 A src, 5 V/3 A sink, 15 W `[g]` | **no** `[b 0004]` |
| 4 | DP altmode `ff01`/`0x1c46` | yes `[h 0049]` | yes `[hd]` | **no** (no `altmodes`) `[g]` | **no** `[b 0004]` |
| 5 | FSA4480 SBU mux | yes — `0x42` on `i2c4`, GPIO 100 `[h 0037]` | yes — `0x42` on `i2c4`, tlmm 152 IRQ `[hd]` | **no** (absent) `[g]` | **no** in mainline; stock base FDT #4 has `i2c@890000/fsa4480@42`, compatible `qcom,fsa4480-i2c`, enable on GPIO 100 `[r5]` |
| 6 | QMP `orientation-switch` | yes `[h 0049]` | yes `[hd]` | yes `[g]` | **no** — supplies only, `oneplus-common:529-533` `[b]` |
| 7 | QMP ↔ connector mux graph | yes `[h 0049]` | yes `[hd]` | yes — conn `port@1` ↔ QMP `port@0` `[g]` | **no** — `usb_1_qmpphy_out` empty, `sm8150.dtsi:3573` `[b]` |
| 8 | DWC3 role switch | yes `[h 0048/0049]` | yes `[hd]` | yes + `usb-psy-name` `[g]` | **no** — `dr_mode="peripheral"` `[b oneplus-common:539-541]` |
| 9 | HS data-role graph | yes `[h 0048]` | yes `[hd]` | yes `[g]` | **no** — `usb_1_dwc3_hs` empty, `sm8150.dtsi:3743` `[b]` |
| 10 | `mdss` enabled | yes (outside these patches; panel works) `[h]` | yes `[hd]` | yes `[g:3912]` | **no** — `sm8150.dtsi:3875` `[b]` |
| 11 | `mdss_dp` enabled | yes `[h 0049]` | yes `[hd]` | **no** — `[g:4004]` | **no** — `sm8150.dtsi:3991` `[b]` |
| 12 | DP `data-lanes = <0 1>` | yes `[h 0049]` | yes `[hd]` | **no** property `[g]` | **no** `[b 0004]` |
| 13 | DP audio | **no** — DSP `-110` `[h]` | not described `[hd]` | no `[g]` | no `[b]` |

Row 12 for guacamoleb (**OBSERVED**): board patch `0004` has no display/DP hunk, so
`mdss_dp_out` gets no board-level `data-lanes`.

## 6. What transfers to guacamoleb, what does not, what must be verified

Stage mapping of the reference material: the Type-C + role-switch + SuperSpeed
half (hotdog `0037`/`0048`/`0049` first part, HDK TCPC/connector nodes, and the
OnePlus 7 Pro working host-mode tree) is **Stage A**; the DP alt-mode, FSA4480
SBU, QMP DP and MDSS/DP halves are **Stage B** and are not part of the first
experiment.

**Transfers.**
- **OBSERVED/INFERRED**: the three-step order (FSA4480 → `pm8150b_typec` + VBUS +
  role switch → QMP/DP enablement) is board-independent on SM8150/PM8150B; both R1
  and R3 use it, R3 explicitly "Modelled on hotdog 0048/0049".
- **OBSERVED**: values needing no re-derivation — altmode `svid = /bits/ 16
  <0xff01>`, `vdo = <0x00001c46>`, connector port role mapping, `data-lanes =
  <0 1>` (2-lane, matching the DP+USB pin assignment), `dr_mode = "otg"` +
  `usb-role-switch`, `orientation-switch`, `usb_1_qmpphy_out` →
  `pm8150b_typec_mux_in`.
- **OBSERVED**: our baseline is ahead of hotdog `0049` — both PHYs already in the
  DWC3 `phys` list (`sm8150.dtsi:3733`), no `maximum-speed` cap, no
  `qcom,select-utmi-as-pipe-clk`, `usb_1_qmpphy` already `status = "okay"` with
  supplies (`oneplus-common:529-533`); hotdog had to remove all of those.
- **OBSERVED**: `mdss_dp_out` ↔ `usb_1_qmpphy_dp_in` and `usb_1_qmpphy_usb_ss_in` ↔
  `usb_1_dwc3_ss` are already wired inside `sm8150.dtsi` (3577–3592, 3747–3753);
  only the connector-side graph plus `status`/`data-lanes` are new.

**Does not transfer.**
- **OBSERVED**: hotdog `0037` bus/GPIO facts — `i2c4` = QUPv3 wrapper 0 SE 4, slave
  `0x42`, enable **GPIO 100**, plus `/delete-property/ iommus` on `qupv3_id_0` and
  `dmas`/`dma-names` on `i2c4`.
- **OBSERVED**: HDK's FSA4480 `interrupts-extended = <&tlmm 152 …>` and
  `vcc-supply = <&vreg_bob>` — hotdog uses neither.
- **OBSERVED**: `vdd-pdphy-supply` naming differs (`vdda_usb_hs_3p1` vs
  `vreg_l2a_3p1` vs numeric `0xad`) but all three are the same 3.072 V rail
  (**INFERRED** equivalence from observed microvolt values); the board file must
  use a label that exists in its included `.dtsi`.
- **OBSERVED**: `op-sink-microwatt` 10 W (hotdog) vs 15 W (guacamole) is policy,
  not hardware; guacamole's sink PDO is 5 V/3 A because 9 V never reaches its PMIC.
- **OBSERVED**: guacamole's DP is **disabled**, with no altmode and no FSA4480, so
  its working-host DT is **not** evidence for DP on that family — it proves only
  the role-switch + SuperSpeed half.

**Verified on this unit from the stock GM1901 device tree (R5).**
Source: stock base FDT #4 (slot B `boot_b.img`, offset 70 785 044, 507 375 B,
`oplus,dtsi_no = <18857>`, 3 208 nodes) and DTBO entry 1, extracted read-only in
this phase. This closes the three open items above:

- **OBSERVED** — `//soc/i2c@890000` (`qcom,i2c-geni`, `status = "ok"`) contains
  `fa4480@42` with `compatible = "qcom,fsa4480-i2c"`, `reg = <0x42>`, and
  `pinctrl-0` pointing at a `fsa_usbc_ana_en_n@100` state whose `mux`/`config`
  children are `pins = "gpio100"; function = "gpio"; drive-strength = <2>;
  bias-disable; output-low`. That is **the same bus (i2c4 / 0x890000), address
  (0x42) and GPIO (100)** as hotdog `0037`, and confirms that the mainline bus
  number mapping (`i2c@890000` = `i2c4`) is correct.
- **OBSERVED** — the stock tree contains a full vendor DP implementation for this
  board: `//soc/qcom,dp_display@0` (`compatible = "qcom,dp-display"`) with a
  `usb3_dp_com` register range and DP AUX/link/PHY/PLL registers, and
  `//soc/ssphy@88e8000` (`compatible = "qcom,usb-ssphy-qmp-dp-combo"`) with a
  vendor QMP init sequence containing both USB and DP block writes. DP capability
  is therefore established for GM1901; it was not an assumption imported from
  hotdog.
- **OBSERVED** — the stock PM8150B node set includes the PD PHY
  (`//soc/…/qcom,usb-pdphy@1700`, `compatible = "qcom,qpnp-pdphy"`,
  `vbus-supply` = `smb5-vbus`, `vconn-supply` = `smb5-vconn`) and the VBUS boost
  (`qcom,smb5-vbus`). The stock `typec@1500` state machine block is present inside
  `qcom,qpnp-smb5`.
- **Still open / verified only at run time**: cable orientation, actual pin
  assignment negotiated with this specific dock, the dock chipset (native DP
  Alt Mode vs a USB video bridge) and whether it is the same dock as the earlier
  LineageOS test. The validation plan resolves all four in the first boot.

Earlier label-level evidence (kept for the record): stock guacamoleb DTBO label
space contains `fsa4480`, `fsa4480-i2c-handle`, `ext_disp`,
`ext_disp_audio_codec`, `extcon_usb1`
(`docs/evidence/2026-11-20-phase0/device-dump/dtbo_b.json`, `dtbo_a.json`,
`boot_b.json`).
- **OBSERVED**: `mdss` is disabled in our baseline (`sm8150.dtsi:3875`), so DP is a
  dependent step after the internal display path, not an independent one.
- **OBSERVED**: DP audio fails even on hotdog (DSP `-110`) and must not be counted
  as part of a working target.

## 7. Source URL list

Fetched successfully (HTTP 200):

```
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/docs/evidence/2026-08-07-mainline616-usb-role.md
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/docs/evidence/2026-08-20-smb5-v4-dock-validation.md
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/main/docs/status.md
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0037-arm64-dts-hotdog-enable-fsa4480-discovery.patch
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0048-arm64-dts-hotdog-enable-usb-role-switching.patch
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0049-arm64-dts-hotdog-enable-superspeed-and-displayport.patch
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0050-arm64-dts-hotdog-add-displayport-audio-link.patch
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0051-asoc-sm8150-accept-the-displayport-backend.patch
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0052-asoc-q6afe-dai-make-displayport-a-playback-widget.patch
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0151-power-supply-qcom-smbx-select-USB3-SDP-current.patch
https://raw.githubusercontent.com/Sr-0w/hotdog-linux-bringup/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0154-usb-gadget-allow-900-mA-SuperSpeed-VBUS-draw.patch
https://raw.githubusercontent.com/torvalds/linux/v6.16/arch/arm64/boot/dts/qcom/sm8150-hdk.dts
https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/arch/arm64/boot/dts/qcom/sm8150-hdk.dts?h=v6.16
```

GitHub API (read-only MCP), not raw fetches: listing
`aports/device/testing/linux-oneplus-hotdog-mainline616` @ `47087509…`; listing
`docs/evidence` @ `main`; code search `"card0-DP-1"` (1 hit), `"DisplayPort"`
(29 hits).

Local sources read: `oneplus7pro-postmarketos/{README.md, CLAUDE.md, docs/PLAN.md,
docs/PORTING.md, base_guacamole_working.dts}`;
`kernel-7.0.0-sm8150/arch/arm64/boot/dts/qcom/{sm8150.dtsi,
sm8150-oneplus-common.dtsi, pm8150b.dtsi}`;
`docs/evidence/2026-11-20-phase0/upstream-port/0004-…-guacamoleb.patch`;
`docs/evidence/2026-11-20-phase0/device-dump/{dtbo_a,dtbo_b,boot_a,boot_b}.json`;
`vendor24/arch__arm64__boot__dts__qcom__sm8150-qupv3.dtsi`.
