# Kernel capability audit — 7.0.0-sm8150 on GM1901

Purpose: decide whether external DisplayPort over USB-C is blocked by a missing
kernel feature/driver or only by Device Tree. Result: **not blocked by the
kernel**; every required driver and Kconfig option is present in the running
image.

## 1. Kernel identity

| Item | Value | Class |
|---|---|---|
| Release | `7.0.0-sm8150`, `#4-postmarketos-qcom-sm8150 SMP PREEMPT Fri Nov 20 09:01:17 UTC` | OBSERVED |
| Source tag | `v7.0.0-sm8150`, commit `8e126dbc4044ef2cec3ebe5754ddb05faa554af6` | UPSTREAM (pin in `manifests/sources.lock`) |
| Package | `linux-postmarketos-qcom-sm8150 7.0.0-r3` (pmaports `31061f0c…`) | UPSTREAM |
| Config | `config-postmarketos-qcom-sm8150.aarch64`, sha512 `3c2f9f6b…86bc37`; live copy `/proc/config.gz` (54 703 B) | OBSERVED |
| Modules | 826 `.ko.zst` files on disk, dependency map regenerated with kmod 34.2 | OBSERVED |

## 2. Required options (live `/proc/config.gz`)

| Option | Value | Provides | Verdict |
|---|---|---|---|
| `CONFIG_DRM` | `y` | DRM core | present |
| `CONFIG_DRM_MSM` | `y` | Qualcomm MSM DRM/KMS | present |
| `CONFIG_DRM_MSM_KMS` | `y` | KMS | present |
| `CONFIG_DRM_MSM_DPU` | `y` | SM8150 DPU display controller | present |
| `CONFIG_DRM_MSM_DP` | `y` | DisplayPort encoder/connector | present |
| `CONFIG_DRM_MSM_DSI` + `_DSI_7NM_PHY` | `y` | internal panel (untouched) | present |
| `CONFIG_DRM_MSM_KMS_FBDEV`, `CONFIG_DRM_FBDEV_EMULATION` | `y` | fbdev emulation | present |
| `CONFIG_DRM_AUX_BRIDGE` | `y` | DP AUX bridge (QMP PHY → DP controller chain) | present |
| `CONFIG_DRM_AUX_HPD_BRIDGE` | `y` | DRM HPD bridge used by `qcom-pmic-typec` | present |
| `CONFIG_PHY_QCOM_QMP_COMBO` | `y` | QMP USB3/DP combo PHY (`qcom,sm8150-qmp-usb3-dp-phy`) | present |
| `CONFIG_TYPEC` | `y` | Type-C class | present |
| `CONFIG_TYPEC_TCPM` | `y` | Type-C port manager (PD + alt modes) | present |
| `CONFIG_TYPEC_QCOM_PMIC` | `y` | PM8150B TCPC (`qcom,pm8150b-typec`) | present |
| `CONFIG_TYPEC_DP_ALTMODE` | `m` | `typec_displayport` (SVID `0xff01`, HPD VDM, OOB HPD) | present (module) |
| `CONFIG_TYPEC_MUX_FSA4480` | `y` | FSA4480 mux/orientation switch | present |
| `CONFIG_REGULATOR_QCOM_USB_VBUS` | `y` | PM8150B VBUS boost regulator | present |
| `CONFIG_USB_ROLE_SWITCH` | `y` | USB role switch class | present |
| `CONFIG_USB_DWC3_DUAL_ROLE` | `y` | DWC3 host+device | present |
| `CONFIG_USB_XHCI_HCD`, `CONFIG_USB_XHCI_PLATFORM` | `y` | USB 2/3 host controller | present |
| `CONFIG_USB_STORAGE` | `y` | mass storage (dock USB ports) | present |
| `CONFIG_USB_NET_*` (`CDC_NCM`, `CDCETHER`, `R8152`, `AX88179`, …) | `m` | dock Ethernet chipsets | present |
| `CONFIG_I2C_QCOM_GENI` | `y` | i2c4 for FSA4480 | present |
| `CONFIG_QCOM_GPI_DMA` | `y` | GENI DMA (not needed for 1–2-byte transfers) | present |
| `CONFIG_ARM_SMMU` / `CONFIG_QCOM_IOMMU` | `y` | DPU/display SMMU | present |
| `CONFIG_EXTCON` | `y` | extcon class (not used by the fix) | present |

Driver binding already observed on the live device: `disp_cc-sm8250` on
`af00000.clock-controller`, `qcom-qmp-combo-phy` on `88e8000.phy`,
`qcom-smbx-charger` on `c440000.spmi:pmic@2:charger@1000`,
`qcom-battery` fuel gauge, `arm-smmu`, `rpmhpd`, `rpmh-regulator`.

## 3. Driver-side device-tree contracts (source-verified)

These are the exact properties the drivers consume; the proposed fix only adds
them. Paths are relative to the pinned `v7.0.0-sm8150` tree.

| Driver | File | Contract |
|---|---|---|
| QMP combo PHY | `drivers/phy/qualcomm/phy-qcom-qmp-combo.c` | `mode-switch`/`orientation-switch` on the PHY node → registers a typec mux + orientation switch (`qmp_combo_register_typec`); otherwise static mode from `data-lanes`. Unconditional `drm_aux_bridge_register()`; if no DP bridge exists it logs `failed to acquire drm_bridge`. `of_graph_get_endpoint_by_regs(phy, 0, N)` is used for the static fallback only. |
| PM8150B TCPC | `drivers/usb/typec/tcpm/qcom/qcom_pmic_typec.c` | Requires a child node named **`connector`** (`device_get_named_child_node(dev, "connector")`); allocates the DRM HPD bridge from that node's fwnode; `reg` cell 0 = port block, cell 1 = PD PHY block (`0x1500`,`0x1700`); needs `vdd-vbus-supply` (already in `pm8150b.dtsi`) and optionally `vdd-pdphy-supply`. |
| TCPM | `drivers/usb/typec/tcpm/tcpm.c` | Current role on a DRP port with no `try-power-role` starts in **SRC_UNATTACHED** (presents Rp), so an Rd+Ra dock attaches as a source and TCPM enables VBUS through the TCPC. `vbus` is toggled via the `vdd-vbus` regulator. |
| DP alt mode | `drivers/usb/typec/altmodes/displayport.c` | `altmodes/displayport` with `svid = <0xff01>`, `vdo`; HPD is delivered through `drm_connector_oob_hotplug_event()` on the connector fwnode. |
| MSM DP | `drivers/gpu/drm/msm/dp/dp_link.c`, `dp_drm.c` | `data-lanes` on the DP controller output endpoint sets the physical-lane map; `dp->next_bridge = devm_drm_of_get_bridge(port 1)` → aux bridge; DP bridge exports `DRM_BRIDGE_OP_DETECT/HPD/MODES`. |
| FSA4480 | `drivers/usb/typec/mux/fsa4480.c` | `mode-switch`, `orientation-switch`, optional `vcc-supply`, optional interrupt; DP modes C/E and D/F are supported. |
| VBUS regulator | `drivers/regulator/qcom_usb_vbus-regulator.c` | `OTG_EN` in `CMD_OTG` + current limit table; binding **requires** `regulator-min-microamp` and `regulator-max-microamp`. |
| i2c GENI | `drivers/i2c/busses/i2c-qcom-geni.c` | FIFO mode is used for transfers < 32 bytes; SE-DMA is used at ≥ 32 bytes. FSA4480 register accesses are 1–2 bytes → always FIFO. |

## 4. Kernel patches: none required for the first experiment

* The OnePlus 7 Pro port carries a diagnostic `i2c-qcom-geni` patch that raises
  the DMA threshold to 65 536 because SE-DMA “wedges this SM8150 serial engine
  on transfers of 32 bytes and above”. FSA4480 traffic never reaches 32 bytes,
  so the unpatched kernel is sufficient for this experiment.
* The OnePlus 7 Pro port also carries three `qcom-pmic-typec` workarounds
  (VBUS presence from the SM status, a diagnostic log, `EXIT_SNK_BASED_ON_CC`)
  that belong to its **charging** path (9 V PD is not routed to the PMIC on this
  board; 5 V/3 A is the ceiling). They are not required to power a 5 V
  bus-powered dock or to enter DP Alt Mode, and are not part of the prepared
  fix.
* No DRM/MSM, QMP, TCPM or FSA4480 patch is missing from this kernel revision.

## 5. Runtime gaps that are *not* kernel gaps

| Gap | Where it lives | Evidence |
|---|---|---|
| No `/sys/class/typec` | DT: `typec@1500` `status="disabled"` | live DT read |
| No `/sys/class/typec_mux|switch`, no USB role switch | DT: QMP `orientation-switch` absent, FSA4480 absent, DWC3 `usb-role-switch` absent | live DT read |
| No `/dev/dri` | DT: `mdss` and `mdss_dp` `status="disabled"` | live DT read |
| No VBUS to the dock | DT: `usb-vbus-regulator@1100` `status="disabled"`; no TCPM to enable it | PM8150B registers, charger `online=0` |
| Aux-bridge probe `-ENODEV` | consequence of missing DP HPD/DP bridges (see topology §2) | dmesg |

## 6. Files inspected offline

Copied to `artifacts/displayport/20261121-1640/ksrc/`: `phy-qcom-qmp-combo.c`,
`qcom_pmic_typec{,_port,_pdphy,_pdphy_stub}.c`, `displayport.c` (altmode),
`fsa4480.c`, `tcpm.c`, `class.c`, `dp_display.c`, `dp_drm.c`, `aux-bridge.c`,
`aux-hpd-bridge.c`, `pm8150b.dtsi`, `sm8150.dtsi`, `sm8150-hdk.dts`,
`sm8150-oneplus-common.dtsi`, `usb-connector.yaml`, `fcs,fsa4480.yaml`,
`qcom,usb-vbus-regulator.yaml`, plus the SoC DTS copy used for the offline build
(`dts-src/`, 554 DTS files, 13 MB).

## 7. Mapping to the staged plan

No kernel rebuild is needed for either stage; the audit below is of the exact
running kernel (`7.0.0-sm8150 #4`) whose image, vmlinuz and initramfs are
preserved byte-for-byte by the candidate.

**Stage A (USB-C ownership + USB host):** `CONFIG_TYPEC`, `CONFIG_TYPEC_TCPM`,
`CONFIG_TYPEC_QCOM_PMIC`, `CONFIG_REGULATOR_QCOM_USB_VBUS`,
`CONFIG_USB_ROLE_SWITCH`, `CONFIG_USB_DWC3_DUAL_ROLE`, `CONFIG_USB_XHCI_HCD`,
`CONFIG_USB_NET_*`, plus the already-bound `qcom-qmp-combo-phy` (for the
orientation switch/mux). `CONFIG_TYPEC_DP_ALTMODE` and
`CONFIG_TYPEC_MUX_FSA4480` are not needed yet.

**Stage B (DisplayPort):** additionally `CONFIG_DRM_MSM`, `CONFIG_DRM_MSM_DPU`,
`CONFIG_DRM_MSM_DP`, `CONFIG_DRM_AUX_BRIDGE`, `CONFIG_DRM_AUX_HPD_BRIDGE`,
`CONFIG_TYPEC_DP_ALTMODE`, `CONFIG_TYPEC_MUX_FSA4480`, `CONFIG_I2C_QCOM_GENI`.

Because the first experiment must change one variable only, Stage A's DTB leaves
`mdss`, `mdss_dp`, `i2c4`/`qupv3_id_0`, the FSA4480 and the DP alt mode node
untouched; the capability audit above only proves they will be available when
Stage B is designed.
