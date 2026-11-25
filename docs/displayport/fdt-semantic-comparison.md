# GM1901 DisplayPort — complete semantic FDT comparison

Generated offline from the exact DTB files in `artifacts/displayport/20261121-1640/`. Every node and property difference is listed; phandle-bearing properties are compared by resolved target, not raw number.

| DTB | file | size | SHA-256 |
|---|---|---|---|
| production | `bt-fix1.dtb` | 98509 B | `cca0e95e706f45939e3696840bdde0dbf7dd986f114911b9f2b32efab59fda40` |
| stageA_installed | `stageA.dtb` | 99165 B | `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` |
| candidate_B1_typec | `stageB1-typec-only.dtb` | 99673 B | `287a1e4d55514575387f3f5943903ff68f3746b21496acd1f3be855dfce462a8` |
| candidate_B2_display | `stageB2-display-only.dtb` | 99188 B | `d6dc862cad9c654e5a30ce208229232e2db3b7a562107f90ad5763285cbab167` |
| candidate_Bfull | `stageB.dtb` | 99696 B | `1752d9ebc1f9f3d5a8ba965dc4dfcfac43ee03487d68a8376e9c8eb5551d5ae5` |

## Preservation checks (production fixes)

* **production**: UFS node identical to production = True; UFS `limit-hs-gear` = 3; Bluetooth nodes identical = True
* **stageA_installed**: UFS node identical to production = True; UFS `limit-hs-gear` = 3; Bluetooth nodes identical = True
* **candidate_B1_typec**: UFS node identical to production = True; UFS `limit-hs-gear` = 3; Bluetooth nodes identical = True
* **candidate_B2_display**: UFS node identical to production = True; UFS `limit-hs-gear` = 3; Bluetooth nodes identical = True
* **candidate_Bfull**: UFS node identical to production = True; UFS `limit-hs-gear` = 3; Bluetooth nodes identical = True

## Production DTB -> installed Stage A DTB

* left: `cca0e95e706f45939e3696840bdde0dbf7dd986f114911b9f2b32efab59fda40` (98509 B)
* right: `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` (99165 B)

The installed running DTB is Stage A. It is derived from the production DTB by libfdt editing, so no phandle is renumbered.

### Added nodes (6)

* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector`
  * `compatible` = 'usb-c-connector'
  * `data-role` = 'dual'
  * `op-sink-microwatt` = (15000000,)
  * `power-role` = 'dual'
  * `self-powered` = hex:
  * `sink-pdos` = (637636908,)
  * `source-pdos` = (637636758,)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports`
  * `#address-cells` = (1,)
  * `#size-cells` = (0,)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@0`
  * `reg` = (0,)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@0/endpoint`
  * `phandle` = (265,)
  * `remote-endpoint` = ('phandle:0x107->/soc@0/usb@a6f8800/usb@a600000/ports/port@0/endpoint',)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@1`
  * `reg` = (1,)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@1/endpoint`
  * `phandle` = (266,)
  * `remote-endpoint` = ('phandle:0x108->/soc@0/phy@88e8000/ports/port@0/endpoint',)

### Removed nodes (0)

* none

### Changed properties (10)

* `/soc@0/phy@88e8000`
  * `orientation-switch`: None -> hex:
* `/soc@0/phy@88e8000/ports/port@0/endpoint`
  * `remote-endpoint`: None -> ('phandle:0x10a->/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@1/endpoint',)
* `/soc@0/spmi@c440000/pmic@2/typec@1500`
  * `status`: 'disabled' -> 'okay'
* `/soc@0/spmi@c440000/pmic@2/typec@1500`
  * `vdd-pdphy-supply`: None -> ('phandle:0xad->/soc@0/rsc@18200000/pm8150-rpmh-regulators/ldo2',)
* `/soc@0/spmi@c440000/pmic@2/usb-vbus-regulator@1100`
  * `regulator-max-microamp`: None -> (3000000,)
* `/soc@0/spmi@c440000/pmic@2/usb-vbus-regulator@1100`
  * `regulator-min-microamp`: None -> (500000,)
* `/soc@0/spmi@c440000/pmic@2/usb-vbus-regulator@1100`
  * `status`: 'disabled' -> 'okay'
* `/soc@0/usb@a6f8800/usb@a600000`
  * `dr_mode`: 'peripheral' -> 'otg'
* `/soc@0/usb@a6f8800/usb@a600000`
  * `usb-role-switch`: None -> hex:
* `/soc@0/usb@a6f8800/usb@a600000/ports/port@0/endpoint`
  * `remote-endpoint`: None -> ('phandle:0x109->/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@0/endpoint',)

## Installed Stage A -> candidate B1 (Type-C isolation, offline only)

* left: `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` (99165 B)
* right: `287a1e4d55514575387f3f5943903ff68f3746b21496acd1f3be855dfce462a8` (99673 B)

Adds only the Type-C side: i2c4/QUP0, FSA4480, connector port@2 SBU link and the connector-side DP alt-mode node. MDSS/DP are not touched (still disabled).

### Added nodes (8)

* `/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42`
  * `compatible` = 'fcs,fsa4480'
  * `mode-switch` = hex:
  * `orientation-switch` = hex:
  * `pinctrl-0` = ('phandle:0x10b->/soc@0/pinctrl@3100000/fsa-usbc-ana-en',)
  * `pinctrl-names` = 'default'
  * `reg` = (66,)
* `/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42/port`
* `/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42/port/endpoint`
  * `phandle` = (268,)
  * `remote-endpoint` = ('phandle:0x10d->/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@2/endpoint',)
* `/soc@0/pinctrl@3100000/fsa-usbc-ana-en`
  * `bias-disable` = hex:
  * `drive-strength` = (2,)
  * `function` = 'gpio'
  * `output-low` = hex:
  * `phandle` = (267,)
  * `pins` = 'gpio100'
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/altmodes`
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/altmodes/displayport`
  * `svid` = hex:ff01
  * `vdo` = (7238,)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@2`
  * `reg` = (2,)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@2/endpoint`
  * `phandle` = (269,)
  * `remote-endpoint` = ('phandle:0x10c->/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42/port/endpoint',)

### Removed nodes (0)

* none

### Changed properties (3)

* `/soc@0/geniqup@8c0000`
  * `status`: 'disabled' -> 'okay'
* `/soc@0/geniqup@8c0000/i2c@890000`
  * `clock-frequency`: None -> (100000,)
* `/soc@0/geniqup@8c0000/i2c@890000`
  * `status`: 'disabled' -> 'okay'

## Installed Stage A -> candidate B2 (display isolation, offline only)

* left: `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` (99165 B)
* right: `d6dc862cad9c654e5a30ce208229232e2db3b7a562107f90ad5763285cbab167` (99188 B)

Adds only MDSS/DP enablement and 2-lane DP; no Type-C change.

### Added nodes (0)


### Removed nodes (0)

* none

### Changed properties (3)

* `/soc@0/display-subsystem@ae00000`
  * `status`: 'disabled' -> 'okay'
* `/soc@0/display-subsystem@ae00000/displayport-controller@ae90000`
  * `status`: 'disabled' -> 'okay'
* `/soc@0/display-subsystem@ae00000/displayport-controller@ae90000/ports/port@1/endpoint`
  * `data-lanes`: None -> (0, 1)

## Installed Stage A -> candidate B-full (offline only, FAILED on hardware)

* left: `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` (99165 B)
* right: `1752d9ebc1f9f3d5a8ba965dc4dfcfac43ee03487d68a8376e9c8eb5551d5ae5` (99696 B)

The all-in-one candidate that hung the device on 2026-11-21 20:02-20:20 local. Not for reuse without new evidence.

### Added nodes (8)

* `/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42`
  * `compatible` = 'fcs,fsa4480'
  * `mode-switch` = hex:
  * `orientation-switch` = hex:
  * `pinctrl-0` = ('phandle:0x10b->/soc@0/pinctrl@3100000/fsa-usbc-ana-en',)
  * `pinctrl-names` = 'default'
  * `reg` = (66,)
* `/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42/port`
* `/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42/port/endpoint`
  * `phandle` = (268,)
  * `remote-endpoint` = ('phandle:0x10d->/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@2/endpoint',)
* `/soc@0/pinctrl@3100000/fsa-usbc-ana-en`
  * `bias-disable` = hex:
  * `drive-strength` = (2,)
  * `function` = 'gpio'
  * `output-low` = hex:
  * `phandle` = (267,)
  * `pins` = 'gpio100'
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/altmodes`
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/altmodes/displayport`
  * `svid` = hex:ff01
  * `vdo` = (7238,)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@2`
  * `reg` = (2,)
* `/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@2/endpoint`
  * `phandle` = (269,)
  * `remote-endpoint` = ('phandle:0x10c->/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42/port/endpoint',)

### Removed nodes (0)

* none

### Changed properties (6)

* `/soc@0/display-subsystem@ae00000`
  * `status`: 'disabled' -> 'okay'
* `/soc@0/display-subsystem@ae00000/displayport-controller@ae90000`
  * `status`: 'disabled' -> 'okay'
* `/soc@0/display-subsystem@ae00000/displayport-controller@ae90000/ports/port@1/endpoint`
  * `data-lanes`: None -> (0, 1)
* `/soc@0/geniqup@8c0000`
  * `status`: 'disabled' -> 'okay'
* `/soc@0/geniqup@8c0000/i2c@890000`
  * `clock-frequency`: None -> (100000,)
* `/soc@0/geniqup@8c0000/i2c@890000`
  * `status`: 'disabled' -> 'okay'

