# Hardware support roadmap — OnePlus 7 GM1901

Scope reviewed on 2026-11-24 against the postmarketOS [Hardware Support Status](../README.md#hardware-support-status). Cover all 22 README rows on the tested GM1901 (`guacamoleb`). The README currently lists 12 as Working, two as Partial and eight as Not tested. The acceptance target is a bootable slot-A build with the tested functions available together. Record Debian results against their own kernel, DTB, firmware and userspace.

## Baseline and order of work

The postmarketOS journal records an owner-confirmed M2 XFCE session on the internal 1080×2340 panel and external 2560×1080 monitor. M2 gates A–D passed. Gate E has a start record and still needs a completion record. The owner identified the action that triggered the earlier freeze as a manual rotation of the internal display in XFCE Display settings. The failure mechanism remains open. The owner also observed slow charging through the dock and attributes it to dock power consumption. Stage A measured charging with a powered dock, and the M2 journal recorded discharge during specific AV-adapter sessions. The dock, charger and load for the latest report have yet to be matched to those captures. The M2 preflight verifies a legacy **v0** boot header. Correct the README's v2 description when recording the acceptance results. [Owner follow-up](bringup-journal.md#2026-11-24--owner-follow-up-on-xfce-rotation-and-dock-charging) · [Handoff](SESSION_HANDOFF.md) · [M2 preflight](m2-preflight-review.md) · [Stage A power evidence](displayport/validation-plan.md)

| Order | Work | Exit evidence |
|---|---|---|
| 1 | Review existing M2 Gate E captures and establish the exact test build. Check the baseline and investigate manual DSI rotation in XFCE with recovery access available. | Timestamped baseline, display and power traces, and rotation result. |
| 2 | Qualify a powered dock under simultaneous video and USB host load. Identify the touchscreen and validate local input. The host-side work for touch can run during dock qualification. | Known-good dock and charger combination, visible local touch and repeatable reconnects. |
| 3 | Bring up Adreno acceleration in an isolated candidate. In parallel, identify the haptic actuator and NFC controller from GM1901 board evidence. | Accelerated XFCE on both outputs and individual proof of rumble and tag reading. |
| 4 | Bring up audio and sensors one firmware, configuration or DT change at a time. Investigate cellular data with an independent USB recovery path and the working Wi-Fi baseline frozen. | Listening and recording samples, observed sensor-driven behavior and a successful cellular data session. |
| 5 | Bring up cameras one sensor at a time. Start with main rear, then front and any additional sensor identified on this unit. | Captured samples from each supported physical camera and repeatable application-level use. |
| 6 | Combine validated changes and check the permanent installation on slot A. | Cold boot, warm reboot, repeat of the acceptance tests and verified recovery access. |
| 7 | Run the [final stability test](#final-60-minute-stability-test) on the integrated build with the PC disconnected. | Gate E verdict, sustained dock charging result and final installation verdict. |

Offline work for later phases can start during the baseline checks. Display and power are first because they are needed to distinguish a component failure from a system freeze or battery-related reset. Audio, sensors and cellular may use common Qualcomm service infrastructure. Identify the actual dependencies on this board before changing them.

## Test and evidence contract

1. **Before each trial** record the feature, hypothesis, single changed variable, expected result and failure signature. Identify the kernel, DTB, firmware and package revisions. Record image SHA-256, rootfs identity and a verified slot-A recovery asset. Compare the candidate against the working build offline, including the kernel/module pair and DT bindings when applicable.
2. **Use the existing start and stop rules.** For hardware operations verify device identity, slot A, direct recovery access, fresh battery at or above 60%, stable voltage and safe temperature. The owner performs each disruptive command with separate authorization. Preserve slot B, shared firmware/calibration/NV partitions and partition layout. Test eligible candidates with separately authorized temporary boot. If an experiment needs a partition write, present the exact target and rollback for the owner's decision first. [Device rules](../AGENTS.md) · [Slot-B policy](slot-b-preservation.md) · [M2 runbook](m2-deployment-runbook.md)
3. **During the trial** collect the test output and relevant kernel/userspace logs. Record the physical result where applicable. Save boot ID, power state and a baseline smoke-test verdict. Stop after two failed experiments on the same unresolved cause and review the evidence before further hardware work.
4. **Promote a row to Working** after its end-to-end criteria pass on GM1901, the result is reproduced after the relevant restart or reconnect, and the final integrated build retains the function. Attach an evidence link, tested configuration and explicit coverage to the row. Use OBSERVED for the device run, UPSTREAM for a reference board or source, INFERRED for a diagnosis, UNTESTED for a pending test and FAILED for an actual failed attempt. For multi-function rows record each subfeature separately and use Partial while any part of the declared scope remains open.

## Baseline display and rotation checks

1. Review the recorded heartbeat, kernel stream and physical observations. Confirm which boot ID, dock, monitor, USB roles and display modes each capture covers.
2. Record a short direct-cable control, then check the docked session with Wi-Fi SSH as an independent channel. Record boot ID and reachability, battery voltage/current/temperature and charge trend, DRM connector state, mode and EDID, and a visibly changing test pattern on both displays. Watch for resets, UFS errors, new SMMU faults, DPU/IRQ errors and vblank timeouts. Use the established stop criteria, including the 60% battery floor.
3. After a stable control, isolate transitions one by one. Check dock attach/detach, both supported plug orientations, panel blank/unblank and XFCE logout/login. On DP failures capture HPD, orientation, mux state, link training, AUX/EDID length and advertised modes before changing the configuration. Validate the physical 2560×1080 mode on the known monitor and record the negotiated timing. Keep fixture-specific overrides visible in the evidence.
4. Keep further XFCE layout and rotation attempts paused after the two display failures. Restore the single-panel control and verify the live DRM trace. Start the instrumented dual-output Sway comparison with both transforms normal and LG at 2560×1080 near 59.98 Hz. Assess rotation separately once both Sway outputs and input are stable. Record pre/post layout, scanout and mapping events, and visible changes on both panels. Pass when the internal display rotates and returns to normal, the external display retains its mode and orientation, and both screens and input remain responsive. [Wayland trial](displayport/wayland-rotation-trial.md)
5. If an image freezes, note whether the other display, local input and Wi-Fi SSH still respond. Correlate the last visible frame, heartbeat and kernel messages by time. After an authorized recovery collect pstore and record whether the boot ID changed. An empty pstore leaves the failure mechanism unresolved. Compare a recurring DPU IRQ warning against the healthy M2 observation before attributing the freeze to it.

[Desktop autostart](desktop-autostart.md) · [DP topology](displayport/gm1901-hardware-topology.md)

## Open hardware rows

> **2026-11-25 — offline implementations exist.** Audio, sensors/auto-rotate,
> the ambient-light (brightness) sensor, modem/cellular data and cameras now
> have kernel patches, device-tree fragments, userspace/firmware packaging and
> offline build evidence in this repository
> ([evidence hub](bringup/offline-subsystems-2026-11-25.md)). All of them remain
> UNTESTED on hardware. The work below is still the required path to promote a
> row to Working; firmware extraction and a separately authorized boot session
> come first.

The checks below define the proposed scope for each row. For a driver candidate start from the OEM device tree and firmware inventory for the unit, then compare with the corresponding Linux bindings and related boards. Chip and wiring matches are hypotheses until confirmed for GM1901.

| README row | Start and dependencies | Steps and acceptance for Working |
|---|---|---|
| Charging through dock | Partial. The owner observed slow charging through the dock and attributes it to the dock's power draw. Sustained charging and the power budget still need measurement. | Use the owner-reported dock and charger first. Compare direct charging against charging through that dock at comparable battery levels and display/USB loads. Capture phone sink/host roles, negotiated power, battery current direction and capacity at idle and during desktop use. Record the exact dock, cable, charger, negotiated profile and measured rate. Confirm sustained charging in the [final stability test](#final-60-minute-stability-test). If charge falls under load, record the workload and qualify a higher-power configuration separately. |
| Touchscreen | M2 inventory has no bound touchscreen. Available modules alone leave the controller identity open. [M2 input inventory](debian-migration/_established-facts.md) | Recover controller, bus address, IRQ/reset, rails and pinctrl from GM1901 OEM artifacts. Match a driver and check the proposed DT binding. Confirm input events with `evtest`, then test the whole panel in XFCE with tap, drag, edge targets and two simultaneous contacts. Pass with accurate mapping on the internal panel while DP is attached and with input returning after screen blank/unblank and reboot. |
| GPU acceleration | M2 runs XFCE through DRM modesetting. The renderer still needs hardware validation. | Compare Adreno/GMU nodes, IOMMU, power domains, clocks and firmware with the active SM8150 tree. Boot one GPU candidate and check the DRM render node. Use `glxinfo -B` or the EGL renderer string to verify Adreno 640 and run a visible OpenGL workload, then run accelerated XFCE on DSI and DP. Pass after a bounded workload and a hotplug test with consistent rendering and no GPU/GMU resets or new IOMMU faults. Verify Turnip/Vulkan separately if advertised. [Mesa Freedreno](https://docs.mesa3d.org/drivers/freedreno.html) |
| Vibration / haptics | Identify the actual actuator, controller and driver from OEM evidence. | Validate regulators and the supported force-feedback interface. Use a bounded low-strength test effect and verify physical vibration, effect stop and repeatability, then trigger it from a normal userspace feedback client. Pass after reboot with a responsive actuator of the verified type and no stuck vibration. |
| NFC | Identify controller, bus, IRQ, enable lines and Linux interface. | Bring up transport and use a known test tag with synthetic contents. Pass when the reader detects, activates and reads the recorded payload, recovers after tag removal and repeats after reboot. Tag writing or card emulation needs its own verdict if advertised. |
| Audio | Recover board-specific codec, amplifier, speaker and microphone routing. | Validate ADSP/audio firmware and ALSA card topology, then add UCM profiles for verified routes. Test left/right playback on internal speakers at low volume with board-appropriate settings and record/play back speech from the built-in microphone. Pass when desktop applications select and use both routes after reboot. Record HDMI, Bluetooth and call audio separately if tested. Test HDMI by listening at the monitor after hotplug. [Linux ASoC](https://docs.kernel.org/sound/soc/index.html) |
| Sensors / auto-rotate | Identify the sensors and their OEM DSP/bus paths. Determine whether the orientation sensor requires SLPI/FastRPC and which other sensors share that path. Verify manual rotation before enabling automatic rotation in XFCE. | Retrieve real samples, establish the axis mapping and verify changes against known physical orientations. Integrate the events with the XFCE session and coordinate touch mapping with DSI rotation. Pass when the internal desktop rotates correctly in each supported orientation and touch agrees, with the external screen retaining its configured orientation. Validate light/proximity and other identified sensors individually with physical stimuli before counting them in this row. |
| Modem / cellular data | The MPSS path used by Wi-Fi provides an existing baseline. Mobile registration and packet data have separate acceptance criteria. [Qualcomm services](debian-migration/qualcomm-services.md) | Check MPSS, QRTR/QMI services and the applicable data interface, then confirm ModemManager sees the modem and an owner-provided test SIM. Validate operator registration, APN session, assigned route and DNS/HTTPS over cellular specifically, using an interface-bound check or controlled Wi-Fi disconnection with USB recovery. Repeat the data connection after logout/restart as applicable and after reboot. Confirm Wi-Fi reconnects and no MPSS crash occurred. Keep shared NV partitions protected and track calls/SMS separately. |
| Cameras | Identify the exact front/rear sensor set, regulators, clocks, CCI addresses, CSI lane maps and actuator wiring. | Start with one verified sensor. Build the media graph in CAMSS/V4L2, capture a short raw sequence, then obtain a viewable image and video through libcamera or an equivalent native application. Verify stable capture and repeat after reopening the application and reboot. Apply the same checks to each physically present sensor within scope. Test autofocus with near/far targets where hardware provides it. One working camera qualifies that sensor and leaves the aggregate row Partial until the remaining sensors pass. [libcamera](https://libcamera.org/) |
| Permanent installation | M2 already booted from slot A and passed gates A–D. Final cold/warm boot, recovery and stability checks remain. | After the chosen integrated build passes its temporary trial, verify matched modules, persistent rootfs and the disabled automatic boot-image update policy. Have the owner validate the separately authorized installation, cold boot and warm reboot with the intended dock setup. Require XFCE autostart, both displays, input, networking and recovery link. Record reachable fastboot and verified rollback image/steps for `boot_a`. Record any separately authorized rollback drill as a distinct event. Close installation acceptance after the [final stability test](#final-60-minute-stability-test). [Installation Gate 6](../ONEPLUS7-LINUX-PLAN.md#phase-6--permanent-installation) · [Boot deployment policy](boot-deployment-policy.md) |

## Regression checks for rows already marked Working

Run the core checks on every candidate that touches kernel, DTB, firmware or boot userspace. Repeat the rest after changes to their dependencies and on the final integrated build.

| README row | Check |
|---|---|
| Bootloader / ABL | Core. Direct boot into the intended kernel in slot A, confirmed by boot ID and release. Verify owner-accessible fastboot during the final recovery check. |
| Linux rootfs | Core. Expected partition layout and read/write mount, verified init and services. Use a small disposable file to check persistence on the integrated build. |
| UFS storage | Core. HS-G3 cap, mounted rootfs and no new UFS timeout or filesystem errors. Test a bounded file write, read and checksum. |
| RAM / CPU | Confirm expected usable RAM and eight cores under a bounded workload and monitor temperature and stability. |
| Internal display | Core. Observe live 1080×2340 scanout and usable XFCE. Recheck display recovery after blank/unblank and warm reboot. |
| External DisplayPort / HDMI | Confirm real image, agreed 2560×1080 mode, EDID and hotplug recovery on the recorded monitor and dock. |
| USB gadget / SSH | Core. With direct PC cable, verify USB NCM and SSH and recovery after reconnection. |
| USB host / dock hub | Recheck hub enumeration and actual peripheral I/O. For an Ethernet-equipped dock verify traffic as well as enumeration before claiming Ethernet on that fixture. |
| Keyboard / mouse | Type in XFCE, click and scroll on both outputs. Record whether tested input is Bluetooth or wired USB. |
| Wi-Fi | Core. Test association, address assignment and SSH with the direct cable detached. Repeat on each advertised band at final acceptance. |
| Bluetooth | Verify pairing and reconnect of the known HID devices, including after reboot. |
| Battery gauge | Core. Record percentage, voltage, temperature and charge/discharge state with and without external power. Check that trends track the power source. |

For the joint display test, use XFCE on both screens through dock reconnect with an independent Wi-Fi log and physical observation.

## Final 60-minute stability test

1. After the integrated build passes the cold boot, warm reboot, recovery access and regression checks, disconnect the PC cable. Use the intended dock and charger at a battery level where charging is permitted.
2. Run a normal XFCE workload for 60 minutes with both displays and input in use. Log boot ID, Wi-Fi SSH reachability, display state, battery current, voltage, capacity and temperature alongside kernel events. Apply the Gate E stop criteria.
3. Require uninterrupted display and input, no freeze or reset, and an upward battery charge trend under the tested load. Record the configuration, logs and verdicts for Gate E, dock charging and permanent installation. [Gate E procedure](m2-deployment-runbook.md#6-gate-e--bounded-monitoring-60-min)

## Related ports

- The GM1903 `guacamoleb` port is the closest board comparison for boot, storage, Wi-Fi and charging. [GM1903 port](https://github.com/regueiroangel/oneplus7-postmarketos)
- The OnePlus 7 Pro port supplies examples for GPU, audio, sensors and camera validation. The extended port also covers haptics and NFC. [guacamole_nura](https://github.com/emilyastranova/guacamole_nura) · [Extended OnePlus 7 Pro bring-up](https://github.com/TheDankMan94/oneplus7pro-postmarketos)
- The OnePlus 7T Pro port supplies examples of simultaneous USB host, PD and DP tests and separate evidence for individual phone functions. [Hotdog bring-up](https://github.com/yuweiyuan8/hotdog-linux-bringup)
