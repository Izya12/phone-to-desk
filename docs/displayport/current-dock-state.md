# Current dock / USB-C / power / DRM state — GM1901

Updated after the owner-approved **Stage A** boot (2026-11-21, boot ID
`ee8bbd5f-068c-47e1-ae10-e387d59aacc1`) and re-checked read-only on
2026-11-21 15:40 UTC (boot ID `1f230acd-…`). Read-only observations over Wi-Fi
SSH with a pinned ED25519 host key. No display/modeset, no role or regulator
writes, no further reboot.

Labels: **OBSERVED** = measured on this unit; **INFERRED** = conclusion with its
basis; **UNVERIFIED** = no measurement; **FAILED** = attempted and did not work.

## 1. Stage A result — USB-C ownership and USB host (ACCEPTED)

| Criterion | Observation | Verdict |
|---|---|---|
| A1 boot + management | new boot ID `ee8bbd5f…`, kernel `7.0.0-sm8150` unchanged, `wlan0 10.187.1.109/24`, SSH works | **PASS** |
| A2 Type-C port owned by software | `/sys/class/typec/port0` and `port0-partner` exist; `data_role = [host]`; `power_role = source [sink]` (current role **sink**); `orientation = reverse`; `vconn_source = yes`; PD revision 3.0; `power_operation_mode = usb_power_delivery` | **PASS** |
| A3 VBUS / power role | the phone is a PD **sink** and the dock is the **source**: PD contract 5 V / 3 A (TCPM log "Requesting PDO 0: 5000 mV, 3000 mA"); charger `online=1`, `voltage_now≈4.54 V`; `regulator.usb_vbus = disabled` (the phone does **not** source VBUS) | **PASS** |
| A4 USB host enumeration | `xhci-hcd.0.auto` registered; USB 2.0 hub `1a86:809d` (6 ports); Ethernet `1a86:5394` → `cdc_ether` `eth0`; bus 2 (USB 3.1) root hub only (dock's hub is USB 2.0) | **PASS** |
| A5 regressions | `mdss`/`mdss_dp` still `disabled`; UFS `okay`, `limit-hs-gear=3`; Wi-Fi associated; Bluetooth keyboard+mouse auto-reconnected; ext4 rw; load 0.02 | **PASS** |
| A6 charging (separate condition) | `qcom-battery` **Charging at ≈+0.49…0.55 A**, capacity 61 % → 64 % during observation; charger `usb_type` DCP, input limit 1 A | **PASS (bonus)** |

Full evidence: `stageA-observation-1…9.txt`, `stageA-typec-detail.txt`,
`stageA-tcpm-log.txt`, `stageA-dmesg.txt`, `stageA-result-snapshot.txt`,
`stageA-typec-detail.txt` in
[`artifacts/displayport/20261121-1640/`](../../artifacts/displayport/20261121-1640/README.md).

### 1.1 What TCPM actually did (OBSERVED, full log saved)

```text
Start toggling                         (DRP port: SRC_UNATTACHED -> TOGGLING)
CC2: 4 -> 4                            (partner advertises Rp 1.5 A)
TOGGLING -> SNK_ATTACH_WAIT -> SNK_DEBOUNCED -> SNK_ATTACHED -> SNK_STARTUP
SNK_DISCOVERY: Setting voltage/current limit 5000 mV 1500 mA
PD RX: PDO 0: 5000 mV, 3000 mA        -> SNK_NEGOTIATE_CAPABILITIES
PD contract 5 V / 3 A                  -> SNK_READY
PD RX: VCONN_SWAP                    -> VCONN_SWAP_ACCEPT/TURN_ON_VCONN (vconn=1)
DR_SWAP                              -> data role becomes host
DISCOVER_IDENTITY                    -> Identity 35a3:0000.0306
DISCOVER_SVIDS                       -> SVID 1: 0xff01
DISCOVER_MODES                       -> Alternate mode 0: SVID 0xff01, VDO 0x00000c05
```

The dock is therefore a **powered USB-C dock that acts as a PD source and then
performs a data-role swap** so the phone becomes the USB host. This is why the
phone never needed to source VBUS on its own; the Stage A VBUS-regulator
description is present but unused (`state=disabled`).

### 1.2 Dock identity (OBSERVED)

| Item | Value |
|---|---|
| PD identity | VID `0x35a3`, PID `0x0000`, `bcdDevice` `0x0306` |
| Product type (`partner.type`) | `ama` = **Alternate Mode Adapter** (USB PD product type, `IDH_PTYPE_AMA`) — not an audio accessory (`accessory_mode = none`) |
| PD revision | 3.0 (port), partner's PD object revision field shows `0.0` |
| DP Alternate Mode | **SVID `0xff01`, mode 1, VDO `0x00000c05`, `active = no`** |
| USB devices | hub `1a86:809d` (USB 2.0, 6 ports), Ethernet `1a86:5394` (`cdc_ether`) |
| Ethernet link | `eth0` present, **NO-CARRIER** (no Ethernet cable attached) |

VDO `0x00000c05` decodes (kernel `include/linux/usb/typec_dp.h`): capability
`UFP_D` (sink), DP signalling supported, receptacle bit 0 (plug), USB bit 0,
pin assignments **C and D**. Pin C = DP-only (4 lanes), pin D = DP + USB
(2-lane DP + USB 3). Both are compatible with a 2-lane DP configuration; the
dock decides which one through its DP Status Update
(`DP_STATUS_PREFER_MULTI_FUNC`).

`active = no` has a precise cause: the DisplayPort alternate-mode driver
(`typec_displayport`, autoloaded via `typec:idFF01`) can only bind and enter the
mode when the **connector** side has an alt-mode object. The Stage A DTB does
not describe `altmodes/displayport`, so there is no port alt-mode device, the
driver stays unbound, and no Enter-Mode VDM is sent. That is exactly the Stage B
dependency.

## 2. Display state (UNCHANGED — Stage B not attempted)

| Item | State | Label |
|---|---|---|
| `/dev/dri` | absent | OBSERVED |
| `/sys/class/drm` | only `version` | OBSERVED |
| `mdss`, `mdss_dp` | `status = "disabled"` (Stage A did not touch them) | OBSERVED |
| Internal panel | only the bootloader's simple-framebuffer (1080×2340) | OBSERVED |
| HDMI monitor | no signal (no DRM device exists) | OBSERVED |

## 3. Installed Device Tree after Stage A

| Artefact | Size | SHA-256 |
|---|---|---|
| Running boot image (`boot_a`, written by the owner) | 27 570 176 B | `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` |
| Installed DTB inside it (= Stage A candidate) | 99 165 B | `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` |
| `/sys/firmware/fdt` of this boot | 101 342 B | `808e2946cebde4619102113192a9c9c649d76f471be71b4c32e016cd37515f79` |
| Difference between the two | exactly the 6 kernel boot fixups (`/chosen` bootargs/kaslr/initrd, `/memory` reg + `ddr_device_type`) | proof in `installed/README.md` §2 and `installed/stageA-runtime-vs-dtb-diff.txt` |

## 4. Rollback assets

| Asset | SHA-256 |
|---|---|
| previous production image (BT/UFS-G3), on device as `/home/pmos/ufs-production-bt4.img` | `8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b` |
| Android-era `/home/pmos/boot_a-rollback.img` (untouched) | `470b330172236b3dcf872886cbc3d9139e91609fead706990bb8b585152a3e1d` |
| current Stage A image | `3b55051b…9586c` |

## 5. Remaining unknowns for Stage B

* DP pin assignment the dock will actually request (C or D) — it decides via its
  DP Status Update; either way the planned 2-lane configuration is valid.
* Whether the dock's HDMI output is driven by native DP Alt Mode into a
  DP-to-HDMI converter (strongly indicated by the DP SVID) — will be proven by
  the DRM connector + EDID in Stage B.
* DP AUX/SBU routing through the FSA4480 on this board — described by the stock
  DT, not yet exercised.
* Monitor's supported modes (unknown until EDID is read).

## 6. Phase 4 read-only re-check (2026-11-21 15:40 UTC, boot `1f230acd-…`)

Raw evidence: [`phase4-readonly-snapshot-20261121T1540Z.txt`](../../artifacts/displayport/20261121-1640/phase4-readonly-snapshot-20261121T1540Z.txt).
No hardware action was taken for this snapshot.

| Subsystem | Observation | Label |
|---|---|---|
| USB role | `data_role = [host]`, DWC3 xHCI registered as host; dock hub `1a86:809d` (6 ports) and Ethernet `1a86:5394` enumerated, `cdc_ether` `eth0` registered | OBSERVED |
| Type-C / PD | Type-C port0 owned by TCPM; partner type `ama`; `supports_usb_power_delivery=yes`; TCPM log shows `DISCOVER_IDENTITY 35a3:0000.0306`, `DISCOVER_SVIDS 0xff01`, `DISCOVER_MODES 0x00000c05` | OBSERVED |
| DP alt mode object | partner alt mode `port0-partner.0`: `svid=ff01`, `mode=1`, `vdo=0x00000c05`, **`active=no`** | OBSERVED |
| Connector-side alt mode | `/proc/device-tree/.../connector/altmodes` = **absent** in the installed Stage A DTB (the node is only in the offline candidates) | OBSERVED |
| Charging / power | at this instant `charger online=0`, battery **Discharging** 72 % (−0.50 A): the phone is currently the **source** (`power_role = [source]`), i.e. it is powering the dock | OBSERVED |
| DRM / KMS | `/dev/dri` empty; `/sys/class/drm` only `version`; no `msm` DRM module | OBSERVED |
| MDSS / DP DT | `mdss = disabled`, `displayport-controller = disabled` | OBSERVED |
| Kernel errors | none for typec/usb beyond expected dock re-enumeration | OBSERVED |

### 6.1 Earliest confirmed DisplayPort blockers (evidence-based)

1. **Port-side DP alt mode is missing from the Device Tree.** The dock advertises
   DP SVID `ff01` and mode VDO `0x00000c05` (`active=no`), but the connector node
   has no `altmodes/displayport` child, so the kernel registers no port alt mode
   and `typec_displayport` cannot enter the mode. This is a DT-only gap
   (`qcom_pmic_typec` already creates the HPD bridge) — OBSERVED.
2. **MDSS/DP are disabled in the installed DTB.** There is no DRM device at all
   (`/dev/dri` empty), hence no DP connector, no AUX transaction, no link
   training and no EDID. This is a DT-only gap as well — OBSERVED.
3. Secondary/transient: the dock sometimes re-enumerates and drops its data path
   (observed 2026-11-21, `USB disconnect` after ~5 s, PD hard resets). This is a
   dock/hardware state issue, not a kernel blocker; a clean replug restores
   enumeration — OBSERVED.

Both software blockers are addressed only by the offline Stage B images described
in `proposed-fix.md` / `fdt-semantic-comparison.md`; none is installed. The
all-in-one Stage B image hung the device once (2026-11-21) and was recovered to
Stage A via fastboot. **No further write, flash, slot change or reboot is
authorized.**
## 7. Reconnection attempt 2 (owner replugged the dock, 2026-11-21 16:01–16:04 UTC)

Raw evidence: [`phase4-readonly-snapshot-20261121T1601Z.txt`](../../artifacts/displayport/20261121-1640/phase4-readonly-snapshot-20261121T1601Z.txt),
[`phase4-dock-poll-20261121T1603Z.txt`](../../artifacts/displayport/20261121-1640/phase4-dock-poll-20261121T1603Z.txt),
[`phase4-usb-role-state-20261121T1604Z.txt`](../../artifacts/displayport/20261121-1640/phase4-usb-role-state-20261121T1604Z.txt).

Sequence observed (all read-only):

1. `t≈2432 s` — dock attaches: USB 2.0 hub `1a86:809d` (6 ports) and Ethernet
   `1a86:5394` enumerate; `cdc_ether eth0` registers.
2. `t≈2436 s` (~3.7 s later) — the whole USB tree disconnects (`xhci-hcd.1.auto`
   removed, buses deregistered).
3. `t≈2446 s` — TCPM attaches again but immediately logs
   `PD RX, header 0x1181`, **`Data role mismatch, initiating error recovery`**,
   `ERROR_RECOVERY -> PORT_RESET -> SRC_UNATTACHED`, then toggles again.
   Kernel meaning (source `tcpm.c`): the PD header's data-role bit equals the
   local data-role state, i.e. both ends report the same data role — TCPM treats
   that as an invalid handshake and resets the port.
4. Settled state at 16:02–16:04 UTC: dock still supplies VBUS (charger
   `online=1`, 4.54 V, battery **Charging** +0.64 A at 68 %), but:
   * partner sees no PD identity (`id_header=0`, `type=not_dfp`,
     `supports_usb_power_delivery=no`), no alt-mode object, `vconn_source=no`;
   * `a600000.usb-role-switch: role=device`, `usb0` gadget DOWN, configfs gadget
     `g1` present — the phone is a **USB device**, not the host;
   * no xHCI host, no USB enumeration;
   * no DRM/KMS (mdss/DP still disabled as before).

Interpretation (**OBSERVED/INFERRED**): the USB-C cable, hub and Ethernet path
are electrically fine (they worked for ~3.7 s), but the dock's PD controller does
not complete a handshake after this replug and spins in the TCPM error-recovery
loop. That is a dock-state problem, not a Device-Tree or DRM problem, and it
blocks exercising DP Alt Mode regardless of any image.

Actions taken: none (read-only). No USB role change, no reset, no reboot.
## 8. Second dock (owner swapped docks, 2026-11-21 16:17–16:19 UTC) — stable, DP-capable adapter

Raw evidence: [`phase4-readonly-snapshot-second-dock-20261121T1617Z.txt`](../../artifacts/displayport/20261121-1640/phase4-readonly-snapshot-second-dock-20261121T1617Z.txt),
[`phase4-second-dock-detail-20261121T1618Z.txt`](../../artifacts/displayport/20261121-1640/phase4-second-dock-detail-20261121T1618Z.txt).

A second, bus-powered USB-C "Digital AV Adapter" was attached. Read-only
observations over 60 s were stable (10 USB devices, one xHCI host, no drops):

| Item | Observation | Label |
|---|---|---|
| PD role / contract | phone is **source**: TCPM `SRC_SEND_CAPABILITIES → SRC_NEGOTIATE_CAPABILITIES → SRC_READY`, "Requested 5000 mV, 1500 mA"; `usb_vbus` regulator **enabled**, 3 A limit, 1 user | OBSERVED |
| Charging | `charger online=0`, battery **Discharging** ≈ −0.45 A (adapter is powered from the phone) | OBSERVED |
| PD identity | partner `type=ama`, `id_header=0x6c00057e` → `Identity: 057e:2003.0001`, PD 3.0 | OBSERVED |
| DP alt mode (partner) | `port0-partner.0`: `svid=ff01`, `mode=1`, `vdo=0x00000c05`, **`active=no`** | OBSERVED |
| Alt-mode driver | typec bus driver `typec_displayport` is registered, but `port0-partner.0` has **`driver=none`** — it cannot bind without a connector-side alt-mode | OBSERVED |
| USB tree | USB3.1 hub `05e3:0626` @ 5000 Mb/s, USB2.1 hub `05e3:0610`, second hub `1a86:8091`, adapter control function `343c:0000` "USB Type-C Digital AV Adapter" @ 1.5 Mb/s; xHCI root hub advertises 10 Gb/s | OBSERVED |
| USB role | `a600000.usb-role-switch: host`; `data_role=[host]`; `usb0` gadget DOWN | OBSERVED |
| DRM/KMS | `/dev/dri` empty, `/sys/class/drm` only `version`; `mdss`/`mdss_dp` still `disabled`; connector `altmodes` node absent | OBSERVED |

**DP capability decode (INFERRED, basis: VDO fields):** partner VDO `0x00000c05`
is an AMA plug (`capability` bits) with UFP_D pin assignments `0x0c` = pins **C
and D**. The planned connector VDO `0x00001c46` (receptacle) declares DFP_D pins
**C, D, E**. Intersection = **C, D**, so the 2-lane DP configuration
(`data-lanes = <0 1>`) is compatible; pin D would keep USB 3 alongside DP, which
matches the currently enumerated USB 3.1 hub.

**Conclusion:** the second dock gives a stable Type-C/PD/USB3 platform and a real
DP Alt Mode adapter, but the kernel still cannot enter DP mode because the
installed DTB lacks the connector-side alt-mode node; MDSS/DP are still disabled,
so no DRM/DP connector exists. Both remain DT-only blockers.

**No hardware action** was taken for this capture (read-only SSH only). The
offline Stage B candidates remain uninstalled and are now **slot-A-only** assets
(slot B is protected by the Android-preservation policy,
`docs/slot-b-preservation.md`).