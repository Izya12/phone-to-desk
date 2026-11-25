# Root-cause analysis — updated after the Stage A hardware run

Question: *why is the connected USB-C docking station not producing an image on
the HDMI monitor under native Linux, and what is the safest next action?*

Answer after Stage A (2026-11-21): there were **two independent blockers**, and
they were ordered by dependency.

* **Blocker A — the USB-C port had no software owner. RESOLVED and VALIDATED on
  hardware.** The owner-approved Stage A Device Tree brought up TCPM/TCPC, the
  PD contract, the data-role swap and the USB host controller. The dock now
  enumerates as a USB 2.0 hub plus Ethernet, and it also charges the phone
  (5 V/3 A PD contract). Observed in the running system, not inferred.
* **Blocker B — there is no DisplayPort/DRM path yet. STILL OPEN, now precisely
  characterised.** The dock advertises DisplayPort Alternate Mode
  (`SVID 0xff01`, mode 1, VDO `0x00000c05`), but `active = no`: the kernel
  `typec_displayport` driver cannot enter the mode because the connector side of
  the Device Tree has no `altmodes/displayport` node, and `mdss`/`mdss_dp` are
  still disabled, so no DRM device or DP connector exists.

The next action is therefore a **Stage B** Device Tree (FSA4480 SBU path, DP
alt mode node, MDSS/DPU/DP) built from the exact Stage A installed DTB, verified
offline, and presented for a separate owner approval.

## 1. What Stage A proved (OBSERVED)

| Observation | Evidence |
|---|---|
| Port owned by TCPM: `port0`, partner, PD 3.0, `vconn_source=yes`, orientation reverse | `stageA-typec-detail.txt` |
| Power role: phone **sink**, dock **source**; 5 V/3 A PD contract | `stageA-tcpm-log.txt` ("Requesting PDO 0: 5000 mV, 3000 mA") |
| Data role: **host** after `DR_SWAP` | TCPM log; `/sys/class/usb_role/*/role = host` |
| Charging works: battery charging at ≈+0.5 A, 61 % → 64 % | `stageA-result-snapshot.txt` |
| USB host: xhci + hub `1a86:809d` + Ethernet `1a86:5394` (`cdc_ether`) | `stageA-observation-2/3.txt` |
| Dock PD identity + DP SVID: `35a3:0000.0306`, SVID `0xff01`, VDO `0x00000c05` | `stageA-tcpm-log.txt` |
| No regressions: `mdss`/`mdss_dp` disabled, UFS G3, Wi-Fi, Bluetooth HID | `stageA-result-snapshot.txt`, `stageA-dmesg.txt` |

The earlier root-cause statement is therefore confirmed for Blocker A: the
failure was a **device-tree omission**, not a driver, kernel-option or PHY
defect, and one baseline-preserving DTB change was sufficient.

## 2. Blocker B — precise state and dependencies (OBSERVED + source-verified)

The dock's DisplayPort Alternate Mode data, read from the Type-C class:

| Attribute | Value | Meaning |
|---|---|---|
| `port0-partner.0/svid` | `ff01` | DisplayPort SVID |
| `port0-partner.0/mode` | `1` | DP mode 1 |
| `port0-partner.0/vdo` | `0x00000c05` | capability `UFP_D` (sink), DP signalling, plug, pin assignments **C and D** |
| `port0-partner.0/active` | `no` | mode never entered |
| `partner.type` | `ama` | PD product type *Alternate Mode Adapter* |
| `partner.accessory_mode` | `none` | not an audio/debug accessory |

Why `active = no` (source-verified in the pinned kernel):
`drivers/usb/typec/altmodes/displayport.c::dp_altmode_probe()` binds to the
partner alt-mode device but needs the **port** alt-mode
(`typec_altmode_get_partner()`) to compute compatible pin assignments. That port
alt-mode object is created only from a connector `altmodes/displayport` node, so
with the Stage A DTB there is nothing to bind: the module is loaded through the
SVID modalias but stays unused, and no Enter Mode VDM is sent.

Required Stage B chain (each step is a hard dependency of the next):

1. **FSA4480 SBU mux** on i2c4 `0x890000` @ `0x42`, enable GPIO 100
   (`bias-disable`, `output-low`), `mode-switch` + `orientation-switch`, SBU
   pair connected to connector `port@2`. Needed for DP AUX and for the QMP mux
   notification path.
2. **Connector DP alt mode** `altmodes/displayport { svid = <0xff01>;
   vdo = <0x00001c46>; }` on the `usb-c-connector` node — creates the port
   alt-mode, lets `typec_displayport` bind, enter mode 1 and receive HPD/IRQ HPD
   VDMs. Compatibility with the dock's VDO is verified statically:
   `PIN_ASSIGN_UFP_D(dock, 0x0c05) = 0x0c` (C, D) and
   `PIN_ASSIGN_DFP_D(port, 0x1c46) = 0x1c` (C, D, E) → intersection `0x0c`,
   so pin assignment C (DP-only, 4 lanes) or D (DP + USB, 2 lanes) is possible.
3. **QMP combo PHY** already bound; the Type-C mux/switch (`88e8000.phy-mux`,
   `88e8000.phy-switch`) will translate the alt-mode notification into
   `QMPPHY_MODE_DP_ONLY` (pin C) or `QMPPHY_MODE_USB3DP` (pin D).
4. **MDSS / DPU / DP controller**: `mdss`, `mdss_dp` `okay`,
   `mdss_dp_out { data-lanes = <0 1>; }` (2 lanes, HBR2 = 8.64 Gbit/s; leaves
   the other two lanes to USB or unused, matching the validated reference).
   Internally the DP controller end (`mdss_dp_out`) ↔ QMP DP port already exists
   in `sm8150.dtsi`; DPU INTF0 ↔ DP is also already wired.
5. **HPD path**: the PM8150B TCPC registers a DRM HPD bridge on the connector
   node; the QMP PHY registers the DRM AUX bridge. With `mdss_dp` enabled the
   aux-bridge probe chain closes (it currently fails with `-ENODEV`), and the
   `typec_displayport` HPD VDM reaches DRM as an out-of-band hotplug event.
6. **Result to prove**: `/dev/dri/card0`, `/sys/class/drm/card0-DP-1` with
   `status=connected`, EDID ≥ 128 B, modes list, then (separately authorised)
   a `modetest` pattern.

Not needed for Stage B: changes to DWC3 (already host-capable), VBUS source
(phone is a sink with this dock), USB role switch (already working), kernel
rebuild, userspace changes.

## 3. Ranked hypotheses — updated

| Hypothesis | Status |
|---|---|
| H-P4-A: the dock powers up and enumerates if the Type-C port is described | **CONFIRMED on hardware** |
| H-P4-B: the dock is a native DP Alt Mode partner and a DRM DP connector can be created after FSA4480 + alt mode + MDSS/DP are described | **Leading** (dock SVID/mode/VDO observed; chain source-verified) |
| Dock is a USB video bridge (DisplayLink) instead of DP Alt Mode | **Refuted**: the dock advertises SVID `ff01` and no USB video device exists on the bus |
| Dock requires the phone to source VBUS | **Refuted**: dock is a PD source (5 V/3 A) and charges the phone |
| DP PHY / board wiring defect | **Not supported**: stock DT has the full DP stack; the blocker has always been the missing alt-mode entry path |
| Kernel missing feature/driver | **Excluded** (`kernel-capability-audit.md`) |

## 4. Earliest remaining failure statement

> The first transition that still fails is **“DP Alt Mode is entered”**
> (`partner alt mode active = no`), because the connector alt-mode object does
> not exist. Behind it, the FSA4480 SBU path and the MDSS/DP devices are not
> described either. All three are Device Tree work; the hardware and drivers are
> present and, for the Type-C part, now proven.

## 5. Next action

Prepare the Stage B Device Tree from the exact installed Stage A DTB using the
same libfdt method, verify it fully offline, and ask the owner for a second,
separately authorised boot. See [`proposed-fix.md`](proposed-fix.md) and
[`validation-plan.md`](validation-plan.md) §8.
