# Fixes — Stage A applied and validated, Stage B prepared

Status: **Stage A is running on the phone and accepted on hardware.** Stage B is
designed but not built, not flashed and not authorised.

## 1. Stage A — applied and validated (OBSERVED)

The Stage A DTB was written to `boot_a` by the owner and booted once. Result:
TCPM owns the port, the dock is a PD source (5 V/3 A contract), the phone is a
USB host, the dock's USB 2.0 hub and Ethernet enumerate, charging works and no
regression occurred. Full result: `current-dock-state.md` §1 and the
`stageA-*` evidence files.

| Item | Value |
|---|---|
| Stage A DTB (now installed) | `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` (99 165 B) |
| Stage A boot image (now in `boot_a`) | `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` (27 570 176 B) |
| Previous production image (restore asset) | `8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b` (on device as `/home/pmos/ufs-production-bt4.img`) |
| Runtime FDT of this boot | `808e2946cebde4619102113192a9c9c649d76f471be71b4c32e016cd37515f79` (differs from the DTB only by the 6 kernel boot fixups) |

Stage A change set (for the record, 6 added nodes + 10 properties, derived from
the exact pre-Stage-A installed DTB with libfdt): `typec@1500` + connector
(dual/dual, PDOs), `vdd-pdphy-supply`, `usb-vbus-regulator@1100` enabled with a
0.5–3 A window, QMP `orientation-switch` and endpoint termination, DWC3
`dr_mode="otg"` + `usb-role-switch`. UFS/Bluetooth/UFS-gear fixes were preserved
byte-for-byte (verified before writing).

## 2. Stage B — precise design from the Stage A observations

The dock answered the key question itself: it is a **native DisplayPort
Alternate Mode partner**, product type *Alternate Mode Adapter* (PD product type
AMA), SVID `0xff01`, mode 1, VDO `0x00000c05` (UFP_D sink; pin assignments C and
D). `active = no` only because the connector alt mode was never described.

Stage B must add, in this dependency order, to the **currently installed Stage A
DTB** (same libfdt method, no source rebuild):

| # | Addition | Detail | Purpose |
|---|---|---|---|
| 1 | FSA4480 SBU mux | `&tlmm` state `fsa-usbc-ana-en`: `gpio100`, `function=gpio`, `drive-strength=<2>`, `bias-disable`, `output-low`; `&qupv3_id_0`/`&i2c4` `okay` + `clock-frequency=<100000>`; `typec-mux@42` (`fcs,fsa4480`) with `mode-switch`, `orientation-switch`, `port/endpoint` | DP AUX/SBU routing and the mux notification path |
| 2 | Connector SBU port | `usb-c-connector/ports/port@2` ↔ `fsa4480_sbu_mux` | completes the Type-C graph for the FSA4480 |
| 3 | DP alt mode | `usb-c-connector/altmodes/displayport { svid = /bits/ 16 <0xff01>; vdo = <0x00001c46>; }` | creates the port alt-mode so `typec_displayport` binds, enters mode 1 and delivers HPD |
| 4 | MDSS | `&mdss { status = "okay"; }` | DRM/KMS device exists |
| 5 | DP controller | `&mdss_dp { status = "okay"; }`; `&mdss_dp_out { data-lanes = <0 1>; }` | 2-lane DP (HBR2 8.64 Gbit/s); leaves two lanes to USB/unused; matches validated reference and dock pin assignments C/D |
| 6 | (implicit) HPD bridge | the PM8150B TCPC already registers the DRM HPD bridge; enabling the DP controller closes the aux-bridge chain that currently fails `-ENODEV` | hotplug + EDID reach DRM |

Why `vdo = <0x00001c46>`: it is the value proven on the OnePlus 7T Pro reference
and in the upstream HDK. Static compatibility with **this** dock's VDO:

* dock: `PIN_ASSIGN_UFP_D(0x0c05) = 0x0c` → pin assignments C (DP-only, 4 lanes)
  and D (DP + USB, 2-lane DP + USB 3);
* port: `PIN_ASSIGN_DFP_D(0x1c46) = 0x1c` → pin assignments C, D, E;
* intersection `0x0c` is non-empty → the DP driver accepts the partner and will
  choose C or D according to the dock's DP Status Update
  (`DP_STATUS_PREFER_MULTI_FUNC` → D, otherwise C). Either choice works with a
  2-lane `data-lanes` configuration.

Explicitly **not** part of Stage B: DWC3/VBUS/role changes (already validated),
kernel rebuild, initramfs, userspace changes, DP audio.

### 2.1 Expected Stage B observation chain

```text
i2c4 probes -> typec-mux@42 binds (fsa4480)
port0-partner.0 active = yes            (Enter Mode VDM accepted)
QMP mux state C or D                     (qmp_combo_typec_mux_set)
mdss/DPU/DP probe -> /dev/dri/card0
aux_bridge probe succeeds
typec_displayport HPD VDM -> card0-DP-1 status = connected
EDID >= 128 B, modes list
(separately authorised) modetest pattern -> visible image on the monitor
```

### 2.2 Baseline preservation requirements for the Stage B build

The Stage B DTB must be produced by editing the **currently installed**
`stageA.dtb` file (or the identical DTB extracted from the running image) with
libfdt; the build must prove:

* exactly the Stage B additions appear, nothing else changes;
* Stage A properties (TCPM/connector/VBUS/DWC3/QMP) are byte-identical;
* UFS `limit-hs-gear=<3>` and Bluetooth nodes remain byte-identical;
* no phandle renumbering;
* the boot image keeps vmlinuz/initramfs/cmdline byte-identical;
* the candidate's SHA-256 is recorded before any approval request.

## 3. Rollback assets (current state)

| Asset | SHA-256 | Use |
|---|---|---|
| Stage A image (running) | `3b55051b…9586c` | current validated state |
| Production BT/G3 image on device | `8efce55f…3a3b` | restore if a Stage B test fails |
| Android-era rollback image | `470b3301…3e1d` | untouched |

Only `boot_a` is written. **Slot B is protected:** `boot_b`, `dtbo_b`,
`vbmeta_b`, `system_b`, `vendor_b`, every other `_b` partition and the shared
`userdata` are never written, read-modified or used as a staging/rollback
target, and no slot switch or slot-metadata change is performed (owner decision
2026-11-21). Rollback for a slot-A experiment = authorized re-flash of a
`boot_a` image, never a slot switch. Policy and verified slot-B hashes:
`docs/slot-b-preservation.md`.

## 4. Risk notes for Stage B

| Risk | Mitigation |
|---|---|
| MDSS enable removes the simple-framebuffer from the internal panel | expected; the phone is headless; SSH is independent |
| i2c4/FSA4480 probe failure (GENI FIFO/DMA) | the 7.0 reference board uses the same i2c4 with DMA properties kept; if it fails, the hotdog recipe (drop `dmas`/`dma-names`) is the documented contingency |
| DP alt mode not entering (`active` stays `no`) | collect the TCPM log and the alt-mode sysfs; do not rebuild blindly |
| AUX/EDID absent despite alt mode | FSA4480 orientation/mux state and QMP AUX bridge evidence decide the next step |
| Link training/mode issue | EDID and `modetest` enumeration come first; a lower mode is the fallback |
| Two failed hardware experiments | anti-loop policy: stop and review; no automatic third image |
