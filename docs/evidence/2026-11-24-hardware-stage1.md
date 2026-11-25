# GM1901 hardware roadmap — stage 1 baseline, 2026-11-24

Scope: the stage 1 baseline in the [hardware roadmap](../hardware-support-roadmap.md)
and host-side touchscreen identification for stage 2. The snapshots below
cover failed hotplug discovery and recovery after a dock-attached reboot.
The rotation test and powered-dock comparison are pending. Gate E acceptance
is part of the final integrated test.

## Live control, 02:56–02:58 UTC

**OBSERVED** via bounded SSH queries with strict host-key pinning. Wi-Fi and
USB NCM both returned the same serial, boot ID and running kernel. The checks
read `/proc/cmdline` (selected serial/slot fields), `uname`, `/etc/os-release`,
DRM connector, input, power-supply and Type-C sysfs attributes. The saved display
configuration was queried with `xfconf-query -c displays -l -v` on the running
XFCE session bus. The session bus address and raw profile identifiers are
omitted here.

| Check | Result |
|---|---|
| Identity | GM1901 serial `37d5a1f7`, slot `_a`, boot ID `7517d151-5032-4a28-9856-b84087e925c5` |
| Running stack | Nura edge, Linux `7.0.0-sm8150-panel #5`, Xorg and XFCE running |
| Local M2 reference | `build/m2-dp2p/boot-m2-dp2p.img` SHA-256 `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95`; digest measured on the host file |
| Type-C | data role device, power role sink, reverse orientation, partner PD flag `no`; host USB NCM reachable |
| Actual DRM state | DSI connected/enabled, DPMS On, mode `1080x2340`; DP disconnected/disabled, EDID zero bytes |
| Saved XFCE dock profile | DP primary at `(0,0)`, `2560x1080`, configured `75.055974` Hz. DSI secondary at `(2560,0)`, `1080x2340`, configured `59.999806` Hz. These are saved values. Measure the mode actually used with the dock attached. |
| Battery | 92%, 4.247059 V, 24.0 °C, reported Charging. Charger online. Battery `current_now` readings 0 and −25390 µA from two snapshots. |
| Input | Power key and Bluetooth HID events enumerated. No touchscreen event device listed. |
| Layout tooling | `xfconf-query` available. `xrandr` unavailable in the running image. |

The live snapshots establish the PC-connected control and management paths.
They contain no visual confirmation of a changing test pattern. No display
setting, device configuration, boot image or partition was changed.

## Live dock snapshot, 02:59 UTC

**OBSERVED** after the USB-C connection changed. The same boot ID remained
reachable over Wi-Fi. USB enumerated the Digital AV Adapter `343c:0000`,
GenesysLogic hubs `05e3:0626` and `05e3:0610`, and hub `1a86:8091`.

| Check | Result |
|---|---|
| USB and power roles | The phone is USB data host and power source. The partner advertises PD support. TCPM's source supply reports offline and no available voltage/current. |
| DRM | DSI and DP both connected and enabled with DPMS On. DP EDID is zero bytes and the mode list contains fallback timings up to 1024×768. Actual physical picture and selected mode await confirmation. |
| Power at 02:59:19, 02:59:27 and 02:59:35 UTC | 91%, Discharging, charger offline in all three captures. Battery current −688476, −567870 and −633788 µA. Battery temperature 24.0 °C. |

These samples capture a phone-sourced dock session. Whether a supply was
attached to the dock's PD input and whether it was the owner's slow-charging
configuration remain to be confirmed.

## Second dock, 03:01–03:02 UTC

**OBSERVED.** The owner reported the same missing resolution and refresh
choices with a second dock. The same GM1901 boot and Wi-Fi SSH remained
available. Eight polls over 35 seconds identified the second dock by USB hub
`1a86:809d` and Ethernet `1a86:5394`. DP stayed connected and was enabled
from the second poll onward. EDID was zero bytes in all eight polls. The mode
list contained `640x480`, `1024x768`, `800x600` and `848x480`.

The hotplug kernel log contains two
`[drm:msm_dp_bridge_get_modes] *ERROR* failed to get DP sink modes, rc=0`
entries at uptime 44949.329 s and 44949.348 s. The phone remained a USB host
and power source, with charger offline and battery at 90%, Discharging.
The same dock USB IDs were recorded with a 5 V / 3 A sink contract during the
earlier [Stage A test](../displayport/validation-plan.md#2-stage-a-acceptance--verified).

**INFERRED.** The repeat across two dock models leaves the shared monitor,
HDMI cable/input and phone-side DP discovery path in scope. The log
identifies where native mode discovery failed. The specific failing
transaction or component remains open. Pause the rotation trial until a usable
external baseline is established. First isolate the monitor/cable by testing
them on a known-good HDMI source. The archived [LG EDID](../../artifacts/displayport/20261122-dp/edid.bin)
has 256 bytes, two valid checksums and a base 2560×1080 @ ~60 Hz timing.
This is available for a separately coordinated runtime override after the
monitor identity is confirmed. No override or reprobe was applied in this trial.

## Cross-project comparison, 03:06 UTC

**OBSERVED (owner report):** this is the same LG monitor that previously
provided its modes to this phone. The monitor works normally when connected to
the PC.

| Check | Result |
|---|---|
| Running system | Nura edge, M2 `7.0.0-sm8150-panel #5`, slot A, root on `/dev/loop0p2`. Boot started 2026-11-23 14:33:10 UTC with boot ID `7517d151…`. The current cmdline has no Debian wrapper arguments or EDID firmware override. DP was still connected with empty EDID. |
| Live DP configuration | Hashes of all 130 reference properties under the FSA4480, QMP USB/DP PHY, DWC3, DP controller and PM8150B Type-C/connector subtrees match the original DP-2p DTB. All 40 additional sysfs files are synthesized `name` entries. Raw FDT and `boot_a` are unreadable through the existing unprivileged SSH account. |
| Local boot artifacts | The pmOS M2 image and the Debian XFCE `g2ufswait` RAM image have byte-identical `Image.gz + DTB` sections, SHA-256 `b6a1059aa53256ecb63b3ec20c307cc349e3ca5461a0595684ca71b472b039a5`. Their complete boot-image hashes differ. |
| Timeline | The 2026-11-22 pmOS journal has both a successful 256-byte native read and a reduced mode-list session. The Debian 2026-11-23 freeze analysis records the same `failed to get DP sink modes` error before the DSI-rotation freeze. Its earlier validation restored the full list using a runtime debugfs override. |

**INFERRED:** the evidence favors intermittent native discovery in the common
DP-to-HDMI path. The documented Debian boot trials ran in RAM and the display
workaround was runtime-only. The current pmOS boot started later and its live
DP configuration still matches M2. A fresh byte-level readback of the installed
`boot_a` and a full pmOS file audit are outside this observed comparison.

The documented test history is in the pmOS
[bring-up journal](../bringup-journal.md) and in the sibling Debian checkout
`docs/debian-migration/xfce-display-freeze-20261123.md`,
`xfce-display-wifi-validation-20261123.md` and
`workspace-transfer-20261123.md`.

## Owner reboot with dock attached, 03:10–03:11 UTC

**OBSERVED.** The owner rebooted with the dock attached. Wi-Fi SSH was
temporarily unavailable. The phone returned on slot A with M2 kernel
`7.0.0-sm8150-panel` and a new boot ID
`b56a3630-e6f0-4afe-afd1-aa3f2c93adff`. The first successful poll saw both
DSI and DP connected/enabled and 256 EDID bytes. Four consecutive polls and a
later check at 03:11:24 UTC retained the EDID. That later check counted 37
entries in the DRM mode list, including `2560x1080`.

The current EDID has valid checksums for both blocks and identifies
`GSM:7749` / `LG HDR WFHD`. The preferred detailed timing is
`2560x1080 @ 59.978 Hz`. Its SHA-256
`4187fbdf7b356dc3cd9ae12f06b11ab23715477be23f4815035884c245872670`
differs from the archived EDID, while manufacturer/product ID, monitor name
and both base detailed timings match. Xorg's startup log selects
`DSI-1 1080x2340 +0+0` and `DP-1 2560x1080 +1080+0`; XFCE is running.
**OBSERVED (owner confirmation):** the desktop is visible on the LG and
resolution and refresh-rate choices are available again in XFCE. The active
refresh rate was not measured independently. No EDID override was applied by
this test.

**INFERRED.** One successful dock-attached boot after two zero-EDID hotplug
observations supports an intermittent or sequencing-sensitive discovery
problem. Repeatability and the specific cause remain open.

## Historical dock evidence

**OBSERVED (archived).** In the [M2 heartbeat log](../../artifacts/m2-validation/m2-boot1-heartbeat.log),
boot `919c2b43…` has 414 samples with DSI DPMS On, DP connected and Wi-Fi up.
The longest contiguous matching series is 209 samples from
2026-11-22 11:06:39 to 11:25:16 UTC (18 min 37 s, sample-gap limit 12 s).
The battery gauge fell from 91% to 84% and reported Discharging throughout
that series. The [Gate D capture](../../artifacts/m2-validation/gate-d-xfce-20261122.txt)
and [owner follow-up](../bringup-journal.md#2026-11-24--owner-follow-up-on-xfce-rotation-and-dock-charging)
cover different observations. The original heartbeat contains several boot IDs
and management gaps. Connector and DPMS values establish electrical/software
state; physical image updates during the series were not sampled.

## Touchscreen identity from the local OEM DT

**OBSERVED (offline).** Decoded DTBO entry 1 and resolved its fixups against the
stock base FDT #4 using the project FDT reader. The [board topology report](../displayport/gm1901-hardware-topology.md#1-sources-used)
records selection of these artifacts on GM1901.

| Item | OEM description |
|---|---|
| Controller | `synaptics_18857@20`, compatible `synaptics-s3706` |
| Bus | `qupv3_se17_i2c` at `0xc80000`, device address `0x20` |
| Interrupt and reset | TLMM GPIO122 IRQ, OEM interrupt cells `<122 0x2008>`; TLMM GPIO54 reset |
| Supplies | OEM `vdd_2v8-supply` points to `pm8150_l17`, with a 3,008,000 µV vendor setting. The 1.8 V enable is TLMM GPIO119. |
| Geometry | OEM DT lists 1079 and 2339 as the display and panel coordinate maxima, with up to ten contacts. |
| M2 config | `CONFIG_RMI4_CORE` is unset in `build/m2-dp2p/config-m2-dp2p.aarch64`. |

Artifact SHA-256 values: base FDT
`d50ab42d01544bc8b5631c8e2f25c051871e2f6562d5705887e3d19e6259eff9`,
DTBO entry
`88372529dfdb24a374f9e8a2173679fe4c4821d117b97c063781208c248a45e6`.

**INFERRED.** Linux RMI4-over-I²C is a driver candidate. Compare the OEM
S3706 register/function accesses and power/reset sequencing against the
candidate's transport and input support before creating a trial image.
Translate the OEM interrupt flags and supply sequencing to the appropriate
mainline bindings. [Linux RMI4 I²C driver](https://github.com/torvalds/linux/blob/master/drivers/input/rmi4/rmi_i2c.c)

**Related offline lead.** OEM fragment 98 describes an Awinic AW8697 at
`0x5a` on `qupv3_se7_i2c` (`0x89c000`) with GPIO116 reset and GPIO24 IRQ.
That node is marked disabled in entry 1. Board population and actuator
operation remain unverified.

## Next physical check

Confirm visible images on both displays and whether the reported charger is
connected to the dock's PD input. Retake the Type-C, DRM and power snapshot
over Wi-Fi after confirming the powered configuration. Record
charger/dock/cable identity for direct versus dock power comparison.
With a verified recovery route, take a snapshot of the active XFCE layout and
run one separately coordinated manual DSI rotation in XFCE. Record the chosen
angle, responsiveness of both displays, input, SSH and whether the layout
returns to its original state. A freeze closes the trial as failed and triggers
evidence collection before scheduling another attempt.
