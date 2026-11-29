# Native Linux on the OnePlus 7 GM1901

Installation plan for device `37d5a1f7`, 20 November 2026. The goal is a phone that boots Linux independently and runs a local desktop on the existing HDMI monitor with a keyboard and mouse.

The candidate is the postmarketOS port for `guacamoleb`. Its author reports a working headless system on a GM1903. Boot and external DisplayPort output under native Linux still need testing on this GM1901. The first milestone is a visible test pattern on the physical monitor. Xfce and permanent installation follow that test. [Port author’s report](https://github.com/regueiroangel/oneplus7-postmarketos/blob/ca85c2a02549be25db542186e1cb4ee3bd7a12d7/README.md)

**2026-11-26: Phosh desktop installed and active.** 1274 packages (from 843),
session `~/.session-mode=phosh` via tinydm autologin, internal DSI panel renders
the 1080×2340 Phosh lock screen, SXMO on sway kept as the fallback session. No
boot partition was written; `boot_a` fingerprint unchanged before/after the
install. Plan, result, deviations and rollback:
[docs/phosh-install-plan.md](docs/phosh-install-plan.md); journal entry:
[docs/bringup-journal.md](docs/bringup-journal.md).

**Latest state (2026-11-22 16:05 local) → [docs/SESSION_HANDOFF.md](docs/SESSION_HANDOFF.md).**
M2 has been **flashed to `boot_a` and booted successfully**: GATE A executed once
(fastboot exit 0, `f92c067e…`), the owner rebooted manually and the running
kernel is **`7.0.0-sm8150-panel #5`**; **GATE C PASS** (825 matched modules, USB
recovery, Wi-Fi, Bluetooth, DSI, no new fault signature). GATE D (dock/HDMI +
desktop) needs owner action and authorization; no further flash/reboot without
explicit approval. The dock + HDMI monitor are attached and the **XFCE autostart is ACTIVE and
confirmed working by the owner** (GATE D PASS):
tty1 does agetty autologin and starts XFCE automatically (DSI 1080x2340 +
external DP **2560x1080**, no stopped processes, seat0/tty1). See
[docs/desktop-autostart.md](docs/desktop-autostart.md). The dock does not pass
PD charging, so the phone runs on battery while docked (87 % at check). GATE E
(stability/warm-run observation) is in progress; no further flash/reboot without
explicit approval.
[docs/m2-deployment-runbook.md](docs/m2-deployment-runbook.md) defines the
GATE A–E sequence. The owner revised the minimum battery capacity for controlled
hardware operations from 80 % to **≥ 60 %** (fresh check immediately before
flashing, stable voltage, safe temperature, charging preferred). The restricted
passwordless pstore helper was installed by the owner on 2026-11-22 15:41
(design: [docs/sudo-diagnostics-policy.md](docs/sudo-diagnostics-policy.md)); a
first authorized pstore capture returned 0 records, so the freeze has no
persistent record. The revised read-only preflight passed **17/17** (battery
89 %, direct PC USB cable, slot A, serial `37d5a1f7`, `boot_a` 100 663 296 B,
14/14 protected hashes match, module tree byte-identical to the M2 archive), and
host-side dmesg/heartbeat capture is self-tested. GATE A pre-check in fastboot
verified slot A, `partition-size:boot_a: 0x6000000`, `product: msmnile`,
image SHA-256 `f92c067e…` and DP-2p rollback `45055780…`; exactly one write
succeeded (`Sending OKAY`, `Writing OKAY`, exit 0) and the phone is still in
fastboot with slot A unchanged. **GATE B (reboot + validation) needs separate
explicit authorization.** Rollback is unchanged: DP-2p `45055780…` (primary) →
Candidate B `1fa6dabb…` → Stage A `3b55051b…`, each a single authorized
`flash boot_a`, never a slot switch. The display-freeze incident remains
unexplained (its DPU error just recurred on a healthy boot without a freeze) and
**M2 does not fix it**. The M2 DP-2p pre-deployment safety review is complete
([docs/m2-preflight-review.md](docs/m2-preflight-review.md)): the reused Stage A
initramfs is compatible (no boot-path dependency on `7.0.0-sm8150`), the rootfs
`7.0.0-sm8150-panel` module tree is complete and byte-identical to the M2
archive, and the M2 boot image is the validated DP-2p DTB + bootargs + initramfs
with only the matched kernel changed. No other partition was touched.
Previous state (09:16): verified on the device — Candidate B boot image in
`boot_a` (internal AMOLED display, Wi-Fi `10.187.1.109`, Bluetooth
keyboard/mouse, local login — all working); boot-deploy protection present and
verified; Xorg/XFCE packages installed; Gate 4 (minimal Xorg on the internal
screen) owner-authorized; matched `7.0.0-sm8150-panel` kernel+module build
running offline. Next: Gate 4 execution, then XFCE, then matched-kernel deploy
(separate approvals).

**Current status (2026-11-22).** Priority: built-in 1080×2340 DSI screen first,
then external DisplayPort (DP work/evidence preserved). The authorised
Xorg/fbdev test was executed on 2026-11-21 19:48 UTC: Xorg/fbdev ran correctly
and wrote to `/dev/fb0`, but the panel shows a **frozen bootloader frame** and
does not update — DRM-less fbdev **cannot** produce visible output. Internal
**DRM/DSI enablement (kernel rebuild + DT panel/MDSS nodes) is required** for
XFCE on the internal screen; it also shares the MDSS/DPU plumbing needed for DP.
Full analysis and the offline build plan:
[docs/internal-display-fbdev.md](docs/internal-display-fbdev.md). No boot
partition was written; `boot_a` remains `3b55051b…`, slot A, safety gate intact.
Packages installed: Xorg/fbdev/xterm (20 packages, 629 total); no display
manager/autostart.

**Update 2026-11-22 (MILESTONE: internal display + BT input working).** Owner confirmed Bluetooth keyboard/mouse connected, entered login/password and is logged in on the internal AMOLED display (`seat0 tty1`); Wi-Fi `10.187.1.109`, 52 modules, DSI-1 connected/enabled. Candidate B is a validated temporary recovery; matched kernel+modules build remains the durable follow-up. **Previous status:** Candidate B booted; `/proc/modules`=52, Wi-Fi `wlan0` connected at `10.187.1.109`, Bluetooth keyboard/mouse connected as HID inputs, DSI-1 connected/enabled. Only the expected one-time BTF warning; no fatal module/symbol/version errors. Owner visual/keyboard confirmation pending. Next durable step: matched kernel+modules build under a distinct release. **Previous status:** Candidate B was flashed once to `boot_a` with fastboot success (`Sending/Writing boot_a OKAY`); device left in fastboot, no reboot yet. Functional validation (modules/keyboard/Wi-Fi/display) still pending separate authorization. **Previous audit:** The compatibility audit is complete: the module failures are split-BTF-only, with no ABI incompatibility found (exact vermagic, no MODVERSIONS/CRCs, all sampled imports resolve, loader fails only at the BTF notifier). Candidate B (`boot-panel-btf.img` `1fa6dabb…7263`, one-line config delta: `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y`) is recommended for one controlled recovery test; the durable solution is a matched kernel+module build under `7.0.0-sm8150-panel`. No hardware action yet. See `docs/internal-display-module-audit.md`. **Previous status:** the display is live; keyboard/Wi-Fi were blocked by the rejected modules. The internal DSI panel now shows the pmOS boot animation and login prompt; `/dev/dri/card0` and `card0-DSI-1` are connected/enabled. Keyboard/Wi-Fi are currently dead because the new kernel rejects the rootfs modules on BTF mismatch (`/proc/modules` empty); a candidate kernel with `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y` is prepared (`boot-panel-btf.img` `1fa6dabb…7263`) and needs separate owner authorization to flash/reboot. Gate 1 flash had passed. The internal-panel candidate was flashed to `boot_a` with fastboot success (`Sending/Writing boot_a OKAY`); device is in fastboot, not booted. Gate 2 (reboot/OS boot) needs separate owner authorization. The offline DRM/DSI candidate is built and verified
(not flashed, not booted): panel driver generated from the vendor DTBO and
built into a new `7.0.0-sm8150` kernel, plus a libfdt panel/MDSS/DSI DTB.
Candidate boot image `2139e506…4ebc` (27 590 656 B), `Image.gz` `c753eead…80e2`,
DTB `cddb43da…eba1`; rollback remains Stage A `3b55051b…9586c`.
Built-in driver avoids the late-module probe race; module fallback also built.
The next step is a **separately authorised** `boot_a` flash and boot test.
Details: [docs/internal-display-drm-panel.md](docs/internal-display-drm-panel.md),
test plan: [docs/internal-display-test-plan.md](docs/internal-display-test-plan.md).

**Previous status.** Phase 4 — external DisplayPort over the USB-C dock. The
baseline is confirmed by the latest bring-up journal and by hardware evidence:
native Linux boots standalone from `boot_a`, the rootfs is mounted read-write on
UFS with `limit-hs-gear = 3`, Wi-Fi (`wlan0`, 10.187.1.109) and the Bluetooth
keyboard and mouse are operational, and rollback images are staged on the device.
The preserved production DTB (`bt-fix1.dtb`, `cca0e95e…`, 98 509 B, carrying the
UFS HS-G3 and Bluetooth GPIO46/UART13 fixes) is untouched; the installed DTB is
the verified Stage A one (`e23b31e0…`, 99 165 B). Type-C/USB-host bring-up is
validated (Stage A): PD 3.0 contract, DR_SWAP to host, USB 2.0 hub and Ethernet
enumerated, dock charging. A fresh **read-only** re-check on 21 November 2026
15:40 UTC confirms the dock enumerates and advertises DP Alt Mode
(`svid=ff01`, `vdo=0x00000c05`) with **`active=no`** because the connector-side
alt-mode node is absent from the installed DTB, while `mdss`/`mdss_dp` are still
disabled and no DRM device exists. Both are DT-only gaps. Stage B candidates
(Type-C-only, display-only and full) are prepared and verified offline only; the
all-in-one Stage B image hung the device once on 21 November and was recovered to
Stage A via fastboot. **No further write, flash, slot change, USB-role/regulator
change, driver rebind or DRM modeset is authorized**; the next hardware step
requires a new explicit owner approval.
[Bring-up journal](docs/bringup-journal.md) ·
[current dock state](docs/displayport/current-dock-state.md) ·
[FDT semantic comparison](docs/displayport/fdt-semantic-comparison.md) ·
[SSH key rotation plan](docs/security/ssh-key-rotation.md).
Historical Phase 3 details remain in the journal.

## Device baseline

| Item | Observation on this GM1901 |
|---|---|
| Hardware | OnePlus 7, ARM64. Its LineageOS target is `guacamoleb`, including the final **b**. |
| Software | LineageOS 22.2, Android 15, build `20250504-NIGHTLY-guacamoleb`, security patch dated 5 April 2025. The vendor fingerprint refers to Android 12. |
| Resources | Kernel 4.14.356, approximately 7.3 GiB of RAM visible to Android, 216 GiB free on the data partition. |
| Boot state | Last observed slot `b`. Verified Boot reported `orange`, indicating an unlocked bootloader. Fastboot confirmation is pending. |
| Display with the PC attached | The driver exposed `card0-DP-1` and `card0-DSI-1`. Only the internal 1080 × 2340 display was active. |
| Physical dock test | LineageOS detected an external HDMI display at 2560 × 1080 and 60 Hz and reported it as `ON`. The owner confirmed a visible picture. |
| Input and dock power | Keyboard and mouse operation and sustained charging through the dock under load remain unverified. |

Use the **OnePlus 7 / GM1901 / guacamoleb** identifier when selecting recovery images and build inputs. The OnePlus 7 Pro uses `guacamole` and the 7T uses `hotdogb`. [LineageOS device page](https://wiki.lineageos.org/devices/guacamoleb/) · [Android Verified Boot states](https://source.android.com/docs/security/features/verifiedboot/boot-flow)

## Slot A/B preservation policy (owner decision, 2026-11-21)

Slot B is the **original Android recovery/boot environment** and is protected.
Linux development continues on **slot A only**.

| Rule | Detail |
|---|---|
| Linux location | slot A only (`boot_a` holds the pmOS Android-boot image) |
| Slot B | never flashed, erased, formatted, repurposed or used as a test/rollback/staging target (`boot_b`, `dtbo_b`, `vbmeta_b`, `system_b`, `vendor_b`, `modem_b`, `dsp_b`, `bluetooth_b`, all other `_b`) |
| Slot switching | `set_active b` / `--set-active=b` / bootctl slot switch: prohibited without a separate explicit owner request; no slot-metadata, retry-counter, AVB or partition-layout changes |
| Shared firmware | `persist`, `fsg`, `modemst1`, `modemst2` and other shared partitions preserved |
| Android bootability | **unverified** — shared `userdata` already holds the pmOS GPT image; do not claim Android is operational; never boot Android against `/data` |
| Slot-A baseline | validated image with UFS HS-G3, Bluetooth GPIO46 and Wi-Fi; every new `boot_a` image needs explicit owner authorization |
| Rollback | re-flash an authorized `boot_a` image (never a slot switch) |

Verified slot-B material (OBSERVED): `boot_b.img` 100 663 296 B
`09f1d4fe…2c612d`, `dtbo_b.img` 25 165 824 B `9ddc90cf…5b4f8e75`,
`vbmeta_b.img` 65 536 B `b2b06153…987adb8bbe`, stored at
`artifacts/device/2026-11-20-slot-b/`; a read-only device re-check on
2026-11-21 16:41 UTC read back the same hashes. Full policy, inventory,
distinctions and rollback assets: [docs/slot-b-preservation.md](docs/slot-b-preservation.md).

## Phase 0 — Baseline and recovery

1. Charge the phone. It reported 2% when last reconnected to the PC. Use a known-good cable and a direct connection for bootloader operations.
2. Copy photos, documents, downloads and any application data worth keeping. Use application-specific exports for password managers, two-factor authentication and Termux where applicable. Open several files from the backup on the PC.
3. Download a matching LineageOS build, the images required by that build’s installation guide, and a copy of the guide for **GM1901 / guacamoleb**. Record the vendor firmware requirement. Restoring the exact current nightly requires its matching files. Verify downloads against the publisher’s checksums. [LineageOS downloads](https://download.lineageos.org/devices/guacamoleb/builds) · [Installation and recovery guide](https://wiki.lineageos.org/devices/guacamoleb/install/)
4. List each partition that a later installation would change and identify its recovery image. Plan how to restore personal data separately. Both slots share `userdata`.

Run these read-only queries in PowerShell. If ADB lacks permission to list partition names, record the limitation and verify the layout through recovery or the bootloader before writing.

```powershell
$pt = "$env:LOCALAPPDATA\Android\Sdk\platform-tools"
$adb = Join-Path $pt 'adb.exe'
$fb = Join-Path $pt 'fastboot.exe'
$id = '37d5a1f7'

& $adb -s $id shell getprop ro.product.model
& $adb -s $id shell getprop ro.lineage.version
& $adb -s $id shell getprop ro.boot.slot_suffix
& $adb -s $id shell getprop ro.boot.verifiedbootstate
& $adb -s $id shell ls -l /dev/block/by-name
```

Proceed when the backup can be read on the PC and the recovery files belong to the intended build.

### Owner-operated bootloader rehearsal

During a maintenance window, run the first block. Rebooting to the bootloader interrupts Android. Confirm that Windows lists this phone. If its fastboot serial differs from its ADB serial, verify the device and assign the confirmed fastboot serial to `$id` before the second block. If the list is empty, check the cable and the Windows Android Bootloader Interface driver.

```powershell
& $adb -s $id reboot bootloader
& $fb devices
```

With the fastboot serial verified, query the slot layout and bootloader state, then reboot.

```powershell
& $fb -s $id getvar current-slot
& $fb -s $id getvar has-slot:boot
& $fb -s $id getvar has-slot:dtbo
& $fb -s $id oem device-info
& $fb -s $id reboot
```

Record the actual responses, including unsupported queries. Confirm that LineageOS starts again. The observed `orange` state calls for verifying the existing unlock state. This step requires no unlock operation.


**Gate 0.** Record backup verification, recovery build and firmware versions, trusted digests, accessible bootloader/recovery and a successful return to Android. For each affected partition record slot, original image source, verified digest, restoration interface and how to identify success. Rehearse access and inspect the package offline. A destructive restore drill requires its own authorization. Stop if the original boot/DTBO pair or a documented compatible replacement cannot be identified.

## Phase 1 — Sources and reproducible build

Use a Linux PC or VM. The phone can stay on its charger while the build runs. Check out the port at the revision used for this plan.

```sh
git clone https://github.com/regueiroangel/oneplus7-postmarketos.git
cd oneplus7-postmarketos
git checkout --detach ca85c2a02549be25db542186e1cb4ee3bd7a12d7
git rev-parse HEAD
```

1. Install pmbootstrap. Select a compatible pmaports revision containing `linux-postmarketos-qcom-sm8150` for the 7.0 kernel series used by the author. Record both tool revisions. The author does not pin the complete build environment, so verify that both patches apply. [pmbootstrap documentation](https://docs.postmarketos.org/pmbootstrap/main/usage.html)
2. Add `patches/device-oneplus-guacamoleb` to the pmaports checkout. Include `0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch` and `0006-power-supply-qcom-smbx-smb5-limits-and-aicl.patch` in the kernel package recipe, then update the affected package checksums. The patches describe the board and configure the charger. [Port patches](https://github.com/regueiroangel/oneplus7-postmarketos/tree/ca85c2a02549be25db542186e1cb4ee3bd7a12d7/patches)
3. Prepare Wi-Fi firmware from local copies of compatible vendor images. The author used `modem.mdt` and `modem.bNN` segments from OxygenOS 11, `wlanmdsp.mbn` from OxygenOS 12 and a `board-2.bin` generated from OnePlus `bdwlan.bin`. Package the files in the Linux image. This preparation takes place entirely on the PC. [Wi-Fi firmware details](https://github.com/regueiroangel/oneplus7-postmarketos/blob/ca85c2a02549be25db542186e1cb4ee3bd7a12d7/README.md)
4. Configure `pmbootstrap init` with the modified pmaports checkout, device `oneplus-guacamoleb`, architecture `aarch64` and a minimal user environment. Create a user, enable an SSH server, add the PC’s public key, and include USB networking and Wi-Fi configuration tools. Include `lsusb`, `modetest` and `libinput` for dock diagnostics.
5. Run the build using this configuration. Inspect the log to confirm the patched kernel was built. Here, `pmbootstrap install` creates the image on the host.

```sh
pmbootstrap status
pmbootstrap build --force linux-postmarketos-qcom-sm8150
pmbootstrap build device-oneplus-guacamoleb
pmbootstrap install
pmbootstrap export
```

Inspect the exported boot image for the `qcom/sm8150-oneplus-guacamoleb` device tree. Check the root filesystem for matching kernel modules, Wi-Fi firmware and SSH. Save the log and the SHA-256 digest of each image. [Device packaging parameters](https://github.com/regueiroangel/oneplus7-postmarketos/blob/ca85c2a02549be25db542186e1cb4ee3bd7a12d7/patches/device-oneplus-guacamoleb/deviceinfo)


**Gate 1.** Fill [the build manifest](manifests/sources.lock) with host/toolchain, package repository snapshot, kernel config, patch order, firmware digests and image packaging parameters. Build twice from clean directories and compare hashes. Resolve or document and verify any expected non-determinism before claiming reproducibility. Run the pinned pmbootstrap version’s `bootimg_analyze`, `kconfig check`, `initfs extract` and `export` on the host, using its help for arguments. Save the reports, exported image hashes and extracted initramfs inventory.

## Phase 2 — Develop and test a diagnostic boot image

**The published GM1903 procedure erases Android user data.** It writes `boot_a`, erases `dtbo_a` and places the root filesystem in the shared `userdata` partition. This GM1901 last reported slot `b`. Switching slots cannot restore overwritten user data. [Author’s installation outline](https://github.com/regueiroangel/oneplus7-postmarketos/blob/ca85c2a02549be25db542186e1cb4ee3bd7a12d7/README.md)

For the first experiment, build a separate boot image with a self-contained initramfs, USB networking drivers, a shell and SSH. Configure it to leave internal partitions unmounted or read-only. Include Wi-Fi firmware and tools to support a dock test in the same session, or prepare a second diagnostic image with those components. Verify bootloader size limits and the packaging parameters in `deviceinfo`.

The command below is a **conditional example** for that purpose-built RAM image. The filename is a proposed local name. The regular boot image from Phase 1 expects a separate root filesystem. Booting the GM1901 with its original device-tree overlay (DTBO) remains unverified. The author reports having to erase the overlay on the GM1903.

```powershell
& $fb -s $id boot .\oneplus7-gm1901-test-ram.img
```

If the bootloader rejects the image or the phone restarts, save the fastboot output, check the boot image layout and size, verify the device tree and overlay compatibility, and return to LineageOS. If another attempt requires a partition write, identify the exact target, recovery image and data-loss implications, then obtain the owner’s decision before proceeding.


**Gate 2.** Inspect init and every startup hook offline for automount, fsck, swap, partition writes and firmware updates. Test init, SSH and the logger in an isolated VM where possible. Start a bounded, timestamped kernel/USB/DRM event collector at init, writing to tmpfs across SSH disconnects. Test USB detach, network loss and collection after reconnection. Export logs to the PC before reboot. RAM logs are lost on reset. If early boot hangs, retain the host fastboot transcript and use an independently verified read-only crash-log facility if available. Record the boot image digest, original DTBO digest, partition checks where readable, mount table and return-to-Android result. A temporary boot with the intact overlay remains UNTESTED until observed.

## Phase 3 — Native Linux bring-up

After a successful test boot, keep the direct cable connected and wait for the USB network interface. Connect over SSH as the user created during the build. The author used `172.16.42.1`; use the address configured in the diagnostic image. [Port networking report](https://github.com/regueiroangel/oneplus7-postmarketos/blob/ca85c2a02549be25db542186e1cb4ee3bd7a12d7/README.md)

```sh
uname -a
cat /etc/os-release
cat /proc/cmdline
ip -br address
ls /sys/class/drm
ls /sys/class/power_supply
```

Confirm the running kernel matches the build. Check read-only access to storage, temperature readings and battery status. Configure Wi-Fi, then open a **second SSH session to the phone’s Wi-Fi address**. Disconnect the USB cable and run another command in that session. The dock can now use USB-C while the PC retains diagnostic access, even with a blank monitor.


**Gate 3.** Capture CPU and memory enumeration, UFS discovery and read access, both SSH paths, USB attach/detach, battery state, temperature trend and an approved reboot with return to a known system. Record duration and anomalies. Stop on unstable power, storage errors or loss of both diagnostics paths.

## Phase 4 — Develop USB-C DisplayPort and DRM/KMS support

First trace the GM1901 board wiring in the stock DTB and active overlay. Compare it with the fully expanded mainline tree, including `sm8150-oneplus-common.dtsi`. The guacamoleb patch declares `simple-framebuffer` and board IDs. Its comment calls for an erased overlay. Compare `qcom,msm-id = <339 0x20000>` and `qcom,board-id = <0 0>` with local stock artifacts, unpack the overlay table, apply the selected entry to a copy offline and inspect fixups and graph endpoints. A successful offline merge leaves actual ABL selection untested.

For the display path, trace the Type-C controller, host/device role switch, orientation/mode mux, SuperSpeed/DP combo PHY, regulators, clocks, MDSS DP and connector endpoints. The 7T Pro patch 0049 links the PHY and MDSS DP paths and configures orientation switching. Compare binding versions and board wiring before adapting individual changes. Run DT schema checks and rebuild one change at a time. Check probe errors, negotiated USB role, Alt Mode, HPD, EDID and finally a physical KMS pattern. [7T Pro reference patch](https://github.com/Sr-0w/hotdog-linux-bringup/blob/47087509c4289c2580c54f5433e55366b2e00445/aports/device/testing/linux-oneplus-hotdog-mainline616/0049-arm64-dts-hotdog-enable-superspeed-and-displayport.patch)

From the native Linux SSH session, capture this output before attaching the dock and again with the same dock, monitor, keyboard and mouse attached. DRM connector names may differ from those in LineageOS.

```sh
for status in /sys/class/drm/card*-*/status; do
    [ -r "$status" ] || continue
    connector=${status%/status}
    echo "$connector"
    cat "$status" "$connector/modes"
done
lsusb
modetest -c
libinput list-devices
```

Use an administrative shell in the test environment if device permissions require it. Capture kernel messages when connecting and disconnecting the dock. Start with a mode reported by the monitor, then try 2560 × 1080 at 60 Hz if advertised. Use the connector ID and mode reported by `modetest` during this boot.

| Observation | Next check |
|---|---|
| An external connector reports `connected` and lists modes | Display a DRM/KMS test pattern. Confirm a visible picture on the physical monitor before starting the desktop. |
| The connector stays `disconnected` or lists no modes | Inspect Type-C events, DisplayPort Alt Mode negotiation, hot-plug detection and the monitor’s EDID. |
| Only the bootloader framebuffer appears | Compare the kernel configuration, drivers and device tree with working LineageOS. Inspect the display controller, USB/DP PHY and Type-C routing. |
| Video works but input does not | Look for the USB hub and HID devices in `lsusb`, then inspect `libinput` and the graphical session’s input assignments. |
| Video and input work while the battery drains | Compare operation with and without the dock’s external supply. Track power source, current and charge over time. The GM1903 author reports a 1 A charging limit. |


**Gate 4.** Capture an external DRM connector, EDID, advertised timing, successful modeset and owner-confirmed test pattern on the physical HDMI monitor. Record hotplug and unplug behavior. Keep the phase open for an internal framebuffer alone.

## Phase 5 — Desktop and peripherals

Use **Phosh** for the full session (owner decision 2026-11-26; Xfce was the
earlier candidate and is superseded). Phosh is the phone-native GNOME shell and
matches the 1080×2340 touch panel and on-screen keyboard. The prepared install
(package set, solver fix, session wiring, rollback) is
[docs/phosh-install-plan.md](docs/phosh-install-plan.md); SXMO on sway remains
the validated fallback session. Once DRM/KMS produces a picture, add the Phosh
profile to the verified system. Configure a regular user, graphical login,
keyboard layouts and networking. Keep Wi-Fi SSH available. If the graphical build exceeds the RAM boot limit, save the minimal test results and develop a volatile or external-root desktop test that keeps the dock available. Keep Phase 6 pending until the desktop gate passes.

On the monitor, open a terminal and editor, type and save text in Russian and English, and check mouse movement and scrolling. Run normal networked applications for an hour while recording battery charge and temperature. Disconnect and reconnect the dock. If HDMI audio is required, play a test file through the selected HDMI output.


**Gate 5.** Save the measured video mode, keyboard and pointer results, USB hub enumeration, hotplug recovery, one-hour battery and thermal trends, and Xfce session outcome. Require a usable local desktop with the PC disconnected.

## Phase 6 — Permanent installation

Before the first write, record the **image filename, SHA-256, target partition, slot and recovery image** for each change on this GM1901. Recheck the bootloader state against Phase 0 and confirm the owner accepts erasure of shared user data. The published GM1903 procedure is a reference. A GM1901 flashing sequence with verified HDMI remains to be established.

Once the partition map is verified and the owner has authorized the writes, install the root filesystem and boot components on their confirmed targets. Select the intended slot and perform the first boot with a direct PC connection. Verify SSH and Wi-Fi, then reboot with only the dock attached. Success means the phone independently boots the Linux desktop on the physical monitor and accepts keyboard and mouse input. Record the video mode, charge change over one hour and reboot result.

If a temporary boot fails before any write, return to the bootloader and reboot into the existing LineageOS installation. If partitions have changed, use the matching recovery kit to restore the affected boot and system partitions, then restore personal files from the PC backup. Recheck the original HDMI mode using the same dock. [LineageOS recovery and installation guide](https://wiki.lineageos.org/devices/guacamoleb/install/)

**Gate 6.** Record an approved partition-by-partition installation, cold boot and reboot to the local desktop, working dock input and recovery access. Preserve the restoration procedure and distinguish a verified recovery path from a destructive restore actually exercised.

