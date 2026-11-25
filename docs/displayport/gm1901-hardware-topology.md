# GM1901 (guacamoleb) DisplayPort / USB-C hardware topology

Stock and mainline device-tree reconstruction for the OnePlus 7 GM1901,
project `18857`, SM8150 v2.2 (SoC ID 339), hardware revision 14. All source
artefacts are local and hash-pinned in `manifests/sources.lock`.

The fix baseline is not the upstream board DTS but the **exact installed DTB**
(`bt-fix1.dtb`, SHA-256 `cca0e95e…`, reconstructed and proved in
`artifacts/displayport/20261121-1640/installed/README.md`). The planned work is
split in two dependency stages: **Stage A** = USB-C ownership + USB host (no
display), **Stage B** = DP Alt Mode + MDSS/DP. **Stage A passed on hardware on
2026-11-21** (Type-C owned by TCPM, dock hub + Ethernet enumerated, charging
works); Stage B is the remaining work. The table below marks which components
each stage needs.

## 1. Sources used

| Source | Identity | Use |
|---|---|---|
| Stock base FDT #4 | `boot_b.img` offset 70 785 044, 507 375 B, `qcom,msm-id = <339 0x20000>`, `qcom,board-id = <8 0>`, `oplus,dtsi_no = <18857>`, 3 208 nodes | vendor topology |
| Stock DTBO entry 1 | `dtbo_b.img` entry 1 (313 871 B), applied by ABL (`androidboot.dtbo_idx=1`) | vendor board additions (PM8150B, panels) |
| Mainline DTB | `bt-fix1.dtb`, 98 509 B SHA-256 `cca0e95e706f45939e3696840bdde0dbf7dd986f114911b9f2b32efab59fda40`, appended to the running boot image | current mainline topology |
| Kernel source | `linux-postmarketos-qcom-sm8150` tag `v7.0.0-sm8150`, commit `8e126dbc4044ef2cec3ebe5754ddb05faa554af6` (via pmaports `31061f0c…`) | drivers, DTSI, bindings |
| PM8150B registers | live debugfs `regmap/0-02/registers` | hardware state |

Extracted artefacts: `artifacts/displayport/20261121-1640/stock-fdt4.{dtb,txt}`,
`dtbo-entry-1.dtb`, `stock-dtbo1.txt`.

## 2. The signal path

```text
DPU (display-controller@ae01000)          INTF0
   │  dpu_intf0_out  ── graph ──▶  mdss_dp_in
   ▼
DP controller (displayport-controller@ae90000, qcom,sm8150-dp)
   │  DP link + AUX
   │  mdss_dp_out ── graph ──▶ usb_1_qmpphy_dp_in
   ▼
QMP USB3/DP combo PHY (phy@88e8000, qcom,sm8150-qmp-usb3-dp-phy)
   │  port@0 usb_1_qmpphy_out  ──▶  Type-C connector mux (port@1)
   │  port@1 usb_1_qmpphy_usb_ss_in ◀── usb_1_dwc3_ss (already linked)
   │  port@2 usb_1_qmpphy_dp_in  ◀── mdss_dp_out (already linked)
   ▼
Type-C port controller: PM8150B typec@1500 (TCPC) + TCPM
   │  orientation/mode via typec mux (QMP PHY) and SBU switch (FSA4480)
   │  HPD over PD "DisplayPort Status Update" VDM → OOB HPD bridge
   ▼
USB-C connector (usb-c-connector): port@0 data role, port@1 SS/DP mux, port@2 SBU
   ▼
FSA4480 (i2c4 0x42) — SBU1/SBU2: DP AUX pair (+ analog headset switch)
   ▼
Dock  →  DP-to-HDMI converter  →  HDMI monitor
```

Auxiliary path: the QMP combo PHY registers a DRM *aux bridge*; the PM8150B
TCPC driver (`qcom-pmic-typec`) registers a DRM *HPD bridge* on the connector
node. The DP controller's `next_bridge` is the aux bridge, which attaches the
HPD bridge last, so the DRM connector's fwnode is the USB-C connector node and
`typec_displayport` can deliver out-of-band HPD through
`drm_connector_oob_hotplug_event()`. This chain is why the current boot logs
`aux_bridge.aux_bridge.0: error -ENODEV: failed to acquire drm_bridge` — the
chain has no HPD bridge because `typec@1500` and `mdss_dp` are disabled.

## 3. Component-by-component state

Status is the state in the **running** mainline DTB (`bt-fix1.dtb`), not the
source default.

| # | Component | Stock (vendor) node | Mainline node | Status now | Driver bound now | Needed for DP |
|---|---|---|---|---|---|---|
| 1 | Display subsystem | `qcom,mdss_mdp@ae00000` (`qcom,mdss-mdp3`) | `display-subsystem@ae00000` (`qcom,sm8150-mdss`) | **disabled** | none | yes |
| 2 | Display controller (DPU) | inside mdss_mdp | `display-controller@ae01000` (`qcom,sm8150-dpu`) | child of disabled mdss | none | yes |
| 3 | DP controller | `qcom,dp_display@0` (`qcom,dp-display`) | `displayport-controller@ae90000` (`qcom,sm8150-dp`, `qcom,sm8350-dp`) | **disabled** | none | yes |
| 4 | DP/DPU graph | vendor-internal | `dpu_intf0_out` ↔ `mdss_dp_in` present | graph OK, devices off | – | yes |
| 5 | DP ↔ PHY graph | vendor-internal | `mdss_dp_out` ↔ `usb_1_qmpphy_dp_in` present | graph OK | – | yes |
| 6 | USB3/DP combo PHY | `ssphy@88e8000` (`qcom,usb-ssphy-qmp-dp-combo`) | `phy@88e8000` (`qcom,sm8150-qmp-usb3-dp-phy`) | **okay** (`qcom-qmp-combo-phy`) | yes | yes |
| 7 | PHY DP clock provider | inside ssphy | `#clock-cells=1`; `88e8000.phy::link_clk`, `::vco_div_clk` registered | okay | – | yes (dispcc DP link parent) |
| 8 | PHY orientation switch | vendor DP driver | absent (needs `orientation-switch`) | **absent** | – | yes |
| 9 | PHY output endpoint | vendor DP driver | `usb_1_qmpphy_out` **dangling** (no remote) | dangling | – | yes |
| 10 | DWC3 controller | `usb3@a600000` | `usb@a6f88000/usb@a600000` (`snps,dwc3`) | `okay`, `dr_mode="peripheral"` | dwc3 | yes (host) |
| 11 | DWC3 ports | vendor extcon | `usb_1_dwc3_hs` **dangling**, `usb_1_dwc3_ss` ↔ PHY SS | dangling | – | yes |
| 12 | Second USB controller | `usb3@a8f80000` | `usb@a8f88000` | disabled | – | no |
| 13 | QUPv3 wrapper 0 | present | `geniqup@8c0000` | **disabled** | none | yes (i2c4) |
| 14 | I2C4 (0x890000) | `i2c@890000` status ok | `i2c@890000` | disabled (parent off) | none | yes (FSA4480) |
| 15 | FSA4480 SBU/audio switch | `i2c@890000/fsa4480@42` (`qcom,fsa4480-i2c`, pinctrl gpio100 output-low) | **node absent** | absent | – | yes |
| 16 | PM8150B VBUS boost | `qcom,smb5-vbus` regulator | `usb-vbus-regulator@1100` (`qcom,pm8150b-vbus-reg`) | **disabled** | none | yes (power the dock) |
| 17 | PM8150B Type-C/PD | `smb5/typec@1500` + `usb-pdphy@1700` (`qcom,qpnp-pdphy`) | `typec@1500` (`qcom,pm8150b-typec`, regs `0x1500`,`0x1700`) | **disabled** | none | yes |
| 18 | USB-C connector descriptor | vendor PD/DP driver | **absent** (no `usb-c-connector` child, no altmode VDO) | absent | – | yes |
| 19 | USB role switch | vendor extcon | absent (`usb-role-switch` not set) | absent | – | yes |
| 20 | `vdd-pdphy` rail | vendor PD PHY supply | `vreg_l2a_3p1` 3.072 V (labels `vdd_pdphy`, `vdda_usb_hs_3p1`) | regulator exists | rpmh-regulator | yes |
| 21 | DP PHY rails | vendor | `vreg_l3c_1p2` (`vdda-phy`), `vdda_usb_ss_dp_core_1` (`vdda-pll`) | supplied by common dtsi | rpmh-regulator | yes |
| 22 | Display clocks | vendor | `dispcc@af00000` (`qcom,sm8150-dispcc`, driver `disp_cc-sm8250`) | **bound** | yes | yes |
| 23 | DPU power domain | vendor | `rpmhpd SM8150_MMCX` | bound | rpmhpd | yes |
| 24 | DPU IOMMU | vendor | `apps_smmu 0x800 0x420` | arm-smmu bound | yes | yes |
| 25 | Internal DSI | dual DSI panels | `dsi@ae94000`, `dsi@ae96000`, PHYs | all disabled | – | no (not needed for DP) |

## 4. Stock vendor properties that establish DP capability on this board

`//soc/qcom,dp_display@0` (`compatible = "qcom,dp-display"`) is a full vendor DP
display node:

* `reg`/`reg-names`: `dp_ahb`, `dp_aux`, `dp_link`, `dp_p0`, `dp_phy`,
  `dp_ln_tx0`, `dp_ln_tx1`, `dp_mmss_cc`, `qfprom_physical`, `dp_pll`,
  **`usb3_dp_com`**, `hdcp_physical`, `dp_p1` — the "usb3_dp_com" register block
  is the QMP combo PHY's DP lane block.
* `qcom,phy-version = <0x420>`; `qcom,aux-cfg0..9-settings`;
  `qcom,max-pclk-frequency-khz = <675000>`; `qcom,mst-enable`;
  `qcom,dsc-feature-enable`; `qcom,fec-feature-enable`;
  `qcom,max-dp-dsc-blks = <2>`, `qcom,max-dp-dsc-input-width-pixs = <2048>`.
* Three supplies: `vdda-1p2` (1.2 V), `vdda-0p9` (0.875 V), `refgen`.

`//soc/ssphy@88e8000` (`compatible = "qcom,usb-ssphy-qmp-dp-combo"`) carries the
vendor QMP init sequence (`qcom,qmp-phy-init-seq`, 0x3000 bytes of registers
including both USB and DP block writes), `qcom,vbus-valid-override`,
`qcom,link-training-reset`, and 5 clocks (`aux_clk, pipe_clk, ref_clk_src,
ref_clk, com_aux_clk`).

`//soc/…/qcom,usb-pdphy@1700` (`compatible = "qcom,qpnp-pdphy"`) with
`vbus-supply = <smb5-vbus>`, `vconn-supply = <smb5-vconn>` and
`qcom,default-sink-caps` proves a full PD PHY at `0x1700` in PM8150B and a VBUS
boost at `0x1100`.

`//soc/i2c@890000/fsa4480@42` (`compatible = "qcom,fsa4480-i2c"`) with
`pinctrl-0` = a gpio100 `output-low` state proves the FSA4480 is populated on
i2c4 at 0x42 — the same bus/address as the upstream HDK reference.

The historical fact recorded in the project plan — the same GM1901 produced
2560×1080@60 HDMI on this dock under LineageOS — is independent evidence that
the QMP DP lanes, SBU/AUX and HPD are wired on the hardware. It is **not** a
mainline observation.

## 5. Semantic mapping vendor → mainline

| Vendor construct | Mainline equivalent | Notes |
|---|---|---|
| `qcom,mdss-mdp3` + `qcom,dp-display` | `qcom,sm8150-mdss` + `qcom,sm8150-dpu` + `qcom,sm8150-dp` | DP is a child of MDSS and a DRM bridge, not a vendor "display driver" |
| `qcom,usb-ssphy-qmp-dp-combo` with init sequence | `qcom,sm8150-qmp-usb3-dp-phy` | the init sequence is in the driver (per-SoC tables), not DT |
| `qcom,qpnp-pdphy` + `smb5 typec@1500` | `qcom,pm8150b-typec` (TCPC) + `TCPM` | mainline merges port state machine and PD PHY into one TCPC; PD PHY at `0x1700` is the second `reg` |
| `smb5-vbus` regulator | `qcom,pm8150b-vbus-reg` at `0x1100` | same hardware OTG boost |
| `qcom,fsa4480-i2c` | `fcs,fsa4480` | mainline driver is a Type-C mux + orientation switch |
| vendor extcon / `qcom,usb-role-switch` | `usb-role-switch` property + typec class role switch | DWC3 gets the role from TCPM |
| vendor DP driver `qcom,dp-usbpd-detection` | none needed | HPD arrives OOB via `drm_connector_oob_hotplug_event()` from `typec_displayport` |
| `qcom,dp-lane-config` (vendor) | `data-lanes` in the DP output endpoint + QMP typec mux | mainline derives lane count/orientation from the Type-C mux state |

## 6. Dangling endpoints and missing links in the mainline DTB

1. `usb_1_qmpphy_out` (PHY port@0) — no `remote-endpoint`. Must point to the
   Type-C connector's mux port, otherwise TCPM has no mux to drive.
2. `usb_1_dwc3_hs` (DWC3 port@0) — no `remote-endpoint`. Must point to the
   connector's data-role port, otherwise TCPM's role switch is not connected to
   DWC3.
Stage A items (USB-C ownership and USB host only):

1. **A** `pm8150b_vbus` disabled: no VBUS regulator device, so the phone can
   never power a bus-powered dock.
2. **A** `pm8150b_typec` disabled: no TCPC/TCPM owner for the port, so no CC
   policy, no PD and no role control.
3. **A** No `usb-c-connector` child under `typec@1500` — without it the TCPC
   probe fails (`device_get_named_child_node(..., "connector")` returns NULL →
   `-EINVAL`) and no typec port, mux, switch or role switch exists.
4. **A** `usb_1_dwc3.dr_mode = "peripheral"` and no `usb-role-switch`: no host
   role can be reached.
5. **A** `usb_1_qmpphy_out` dangling and no QMP `orientation-switch`: TCPM has
   no Type-C mux/switch to drive the SuperSpeed lanes (the DP role of those
   lanes belongs to Stage B, the USB SS role to Stage A).

Stage B items (DisplayPort; deliberately excluded from the first experiment):

6. **B** No `altmodes { displayport { svid = <0xff01>; vdo = <0x00001c46>; } }`
   — TCPM would not bind `typec_displayport`, so no DP Alt Mode is entered even
   with a powered dock.
7. **B** No FSA4480 node: DP AUX has no path through the SBU mux.
8. **B** `mdss` and `mdss_dp` disabled: no DRM card, no DP connector, no encoder.

## 7. Conclusion

The mainline port is not missing a driver, a kernel option or a clock: every
required driver is built and the QMP combo PHY, dispcc, RPMh, SMMU and DWC3 are
all present and probing. What is missing is the **device-tree description of the
Type-C port and of the external display**, exactly the set of properties that
upstream `sm8150-hdk.dts` and the working OnePlus 7T Pro reference carry.

The two groups are ordered by hard dependency: items 1–5 (Stage A) must work
before any DisplayPort evidence can exist, because an unowned and unpowered
port cannot exchange PD/DP traffic. Stage A is therefore the first — and only —
planned hardware experiment; `proposed-fix.md` gives its exact, complete change
set and `validation-plan.md` its acceptance criteria.
