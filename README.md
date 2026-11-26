# Native Linux on OnePlus 7 GM1901 (`guacamoleb`)

Native Linux / postmarketOS bring-up for the OnePlus 7 GM1901, with a **Sxmo
phone session on sway** on the internal AMOLED and a **labwc desktop session**
with an HDMI monitor through a USB-C dock.

> Hardware claims in this README are tied to the physical GM1901 unit
> (`37d5a1f7`). Results from GM1903, OnePlus 7 Pro (`guacamole`) and OnePlus
> 7T Pro (`hotdog`) are comparison material only. An offline build, a driver
> probe, or a prepared image is not hardware support until the function is
> observed on the device.

## Current status

**Milestone reached:** standalone native Linux boots from slot A into a Sxmo
(sway/wlroots) phone session with GPU acceleration, a working Synaptics S3706B
touchscreen and working volume keys, all on the internal 1080×2340 DSI panel,
plus a labwc desktop session on both the internal panel and a 2560×1080 HDMI
monitor through the dock.

**Current phase:** Gate E — stability / warm-run observation, now on Wayland.
GPU acceleration is live (Freedreno `FD640`, GMU v2.0.261 loaded from the
initramfs) and the current Sxmo boot shows zero GPU/IOMMU faults, but earlier
Xorg sessions produced the SMMU translation-fault family that still needs a
long-run verdict. The command-mode DSI panel also requires wlroots' legacy DRM
path. [Hardware support roadmap](docs/hardware-support-roadmap.md) ·
[Display failure evidence](docs/displayport/dsi-rotation-source-review.md#unrotated-xfce-extend-failure)

| Item | Current value |
|---|---|
| Device | OnePlus 7 GM1901, `guacamoleb`, Snapdragon 855 / SM8150 |
| Device serial | `37d5a1f7` |
| Linux location | Slot A only; slot B is protected |
| Kernel | Slot A baseline `7.0.0-sm8150-panel #6` (backed up, see `artifacts/backups/2026-11-26-working-m2/`); subsystem candidate `7.0.0-sm8150-subsys-m2` RAM-booted with `fastboot boot` only |
| Rootfs | postmarketOS edge, OpenRC, writable UFS rootfs |
| Internal display | DSI-1, 1080×2340, connected/enabled |
| External display | DP-1, 2560×1080, connected/enabled through USB-C dock |
| GPU | Adreno 640, Freedreno `FD640`, GMU v2.0.261 from the initramfs |
| Touchscreen | Synaptics S3706B over RMI4 (F12 multi-touch), libinput `type: touch` |
| Desktop | Sxmo on sway (phone mode) / labwc with Xwayland (desktop mode); Xorg and XFCE removed |
| Network | USB NCM `172.16.42.1`; Wi-Fi `wlan0`, DHCP and SSH verified |
| Rollback | Authorized slot-A image only; never switch slots |

### Work state on 2026-11-26

Full detail: [status summary](docs/evidence/2026-11-26-status-summary.md).

**Done and observed on this unit**

- M2 SXMO baseline works and is backed up: boot image, rootfs config snapshot
  and package list in `artifacts/backups/2026-11-26-working-m2/` (short test,
  see caveat below).
- Subsystem candidate (`-subsys-m2` kernel, M2 DTB base) RAM boots with a
  **working SXMO session on the internal panel**: panel module, backlight,
  touch, volume keys, power wake and a live status bar.
- **Camera:** IMX586 captures 4000×3000 RAW10; a small helper app
  (**Camera (raw)** in the SXMO menu, `guacamoleb-camera`) saves a JPEG to
  `~/Pictures/` and opens it. Owner confirmed the app works.
- **Audio:** card `O7 [OnePlus 7]`, 8 `QUAT_MI2S_RX Audio Mixer` controls,
  1 kHz tone played through `hw:0,0` without error.
- **Modem:** SLPI/ADSP/modem remoteprocs run; ModemManager lists
  `[QUALCOMM INCORPORATED] 0` (no SIM inserted, so cellular is untested).
- **Session robustness:** `guacamoleb-session-fix` now unblanks the panel,
  reloads sway when `sxmobar` dies (status bar self-heals) and repairs an empty
  `sxmo.state`; `~/.profile` no longer latches `~/.autostart-disabled` after a
  transient failure. Power key is owned by `guacamoleb-powerkey` and
  `logind` ignores it.

**Open / failed**

- **Sensors (ALS, accelerometer, gyro, magnetometer): FAILED.** QRTR service
  400 and the SSC PD are up, but `hexagonrpcd` segfaults while processing the
  registry; `libssc` never enumerates a sensor, so auto-brightness and
  auto-rotate are blocked. The `sns_reg_ctrl` metadata file was added on the
  device, and a gdb run did not reproduce the crash within 3 minutes — the
  failure is still unexplained. [Sensors recon](docs/sensors/recon.md)
- **Front camera IMX471:** chip-ID probe fails with `-EIO`; 5 MP depth camera
  is unmodelled.
- **Camera quality:** the mainline pipeline exposes RAW only — no ISP, no
  preview, no auto-exposure/white balance yet; the helper app output is a
  half-resolution demosaic and looks dark/green on this unit.
- **Long-run stability:** the M2 baseline snapshot was tested ~30 minutes
  only; no hours-long or suspend/resume run has been recorded.
- **Panel driver** is still packaged as an out-of-tree module for the
  `-subsys` kernel; it is not yet a regular kernel patch.

**Next**

1. Debug the `hexagonrpcd` fault (gdb with the SSC registry interaction,
   compare against the nura reference file-service behaviour).
2. Fix the IMX471 power sequence; model the depth camera later.
3. Move the panel driver into `patches/kernel/` and ship the Adreno firmware
   in the device package.
4. Long-run SXMO stability run, then a permanent image decision (needs owner
   authorization and a fastboot test before any flash).


## Completed work

| Area | Completed task | Evidence / result | Status |
|---|---|---|---|
| Identity and safety | Verified GM1901 / `guacamoleb`, serial, slot A and fastboot identity | `docs/SESSION_HANDOFF.md`, M2 preflight | **OBSERVED** |
| Slot policy | Protected Android slot B and shared calibration partitions; recorded hashes | [`docs/slot-b-preservation.md`](docs/slot-b-preservation.md) | **OBSERVED** |
| Sources | Audited the `guacamoleb` port, kernel patches, DTB/DTBO and firmware inputs | [`docs/phase1-gate1-report.md`](docs/phase1-gate1-report.md), [`manifests/sources.lock`](manifests/sources.lock) | **OBSERVED** |
| Boot analysis | Proved supplied-image `fastboot boot` execution and Android cmdline propagation with a control image | [`docs/phase2-control-a-result.md`](docs/phase2-control-a-result.md) | **OBSERVED** |
| Native boot | Booted native Linux from `boot_a` with UFS rootfs | [`docs/phase3-boot-path-verification.md`](docs/phase3-boot-path-verification.md) | **OBSERVED** |
| UFS | Stabilized storage at HS-G3 (`limit-hs-gear=3`) and validated read/write rootfs use | [`docs/phase3-ufs-validation.md`](docs/phase3-ufs-validation.md) | **OBSERVED** |
| Wi-Fi | Integrated MPSS → WLFW → `ath10k_snoc` → NetworkManager → DHCP | [`docs/wifi/current-state.md`](docs/wifi/current-state.md) | **OBSERVED** |
| Bluetooth | Enabled QCA Bluetooth on UART13; paired HID keyboard and mouse | [`docs/SESSION_HANDOFF.md`](docs/SESSION_HANDOFF.md) | **OBSERVED** |
| USB-C host | Validated PD/role swap, USB 2 hub and Ethernet enumeration | [`docs/displayport/current-dock-state.md`](docs/displayport/current-dock-state.md) | **OBSERVED** |
| Internal display | Added DRM/DSI panel support and reached visible boot, console and login | [`docs/internal-display-drm-panel.md`](docs/internal-display-drm-panel.md) | **OBSERVED** |
| Kernel/modules | Replaced the BTF workaround with matched `7.0.0-sm8150-panel` kernel/modules | [`docs/matched-kernel-deploy.md`](docs/matched-kernel-deploy.md) | **OBSERVED** |
| Xorg | Validated DRM modesetting on the internal panel; fbdev-only path rejected | [`docs/internal-display-fbdev.md`](docs/internal-display-fbdev.md) | **OBSERVED** |
| XFCE | Started XFCE with working Bluetooth keyboard/mouse and clean logout | [`docs/SESSION_HANDOFF.md`](docs/SESSION_HANDOFF.md) | **OBSERVED** |
| DisplayPort/HDMI | Achieved native Linux DP-1 output with EDID and owner-confirmed picture | [`docs/displayport/`](docs/displayport/) | **OBSERVED** |
| Desktop autostart | Reversible tty1 session selector (`~/.session-mode`: Sxmo / labwc / sway / shell) with escape hatches | [`docs/evidence/2026-11-25-sxmo-phone-session-result.md`](docs/evidence/2026-11-25-sxmo-phone-session-result.md) | **OBSERVED** |
| M2 deployment | Flashed one authorized image to `boot_a`; Gate C and Gate D passed | [`docs/m2-deployment-runbook.md`](docs/m2-deployment-runbook.md) | **OBSERVED** |
| Crash diagnostics | Installed restricted read-only pstore helper; capture returned zero records | [`docs/sudo-diagnostics-policy.md`](docs/sudo-diagnostics-policy.md) | **OBSERVED** |
| Volume keys | Added `gpio-keys` to the combined DTB; VOLUMEUP/VOLUMEDOWN exposed and used as Sxmo menu navigation | [`docs/evidence/2026-11-25-sxmo-phone-session-result.md`](docs/evidence/2026-11-25-sxmo-phone-session-result.md) | **OBSERVED** |
| Touchscreen | Synaptics S3706B binds through RMI4 F12; 45 s capture gives 36 presses, 117 contacts, 5 slots, X 0–1079 / Y 22–2339 | [`docs/evidence/2026-11-25-touchscreen-s3706-result.md`](docs/evidence/2026-11-25-touchscreen-s3706-result.md) | **OBSERVED** |
| GPU acceleration | Adreno 640 + GMU v2.0.261 delivered through the initramfs; glamor `FD640` under Xorg, wlroots GLES2 under sway | [`docs/evidence/2026-11-25-gpu-adreno640-result.md`](docs/evidence/2026-11-25-gpu-adreno640-result.md) | **OBSERVED** |
| Wayland phone session | Sxmo on sway on the internal panel: legacy DRM, software cursor, deviceprofile without root, volume-key navigation | [`docs/evidence/2026-11-25-sxmo-phone-session-result.md`](docs/evidence/2026-11-25-sxmo-phone-session-result.md) | **OBSERVED** |
| Desktop session | labwc with Xwayland driving both DSI-1 and the docked DP-1 output | [`docs/bringup-journal.md`](docs/bringup-journal.md) | **OBSERVED** |
| Subsystem display | `-subsys` kernel + DTB: DSI panel driver module loaded, `card0-DSI-1 connected/enabled`, backlight works, owner confirmed the boot log on screen | [`docs/evidence/2026-11-26-hardware-session-002/README.md`](docs/evidence/2026-11-26-hardware-session-002/README.md) | **OBSERVED** |
| Subsystem cameras | CAMSS probes; main IMX586 binds and captures 4000×3000 RAW10 (simple-pipeline capture, ~15 MB/frame); a **Camera (raw)** helper app converts a frame to JPEG and opens it; front IMX471 fails chip-ID (`-EIO`), 5 MP depth camera unmodelled; no ISP/AE/AWB yet | [`docs/evidence/2026-11-26-hardware-session-004/README.md`](docs/evidence/2026-11-26-hardware-session-004/README.md), `tools/camera/` | **PARTIAL** (main OBSERVED, front FAILED) |
| Camera helper app | `guacamoleb-camera` + `raw10topnm` + `cjpeg`, SXMO menu entry **Camera (raw)**; owner confirmed it opens and saves a JPEG | `tools/camera/guacamoleb-camera`, `artifacts/camera-test-photo.jpg` | **OBSERVED** |
| Subsystem audio | Card `O7 [OnePlus 7]`, UCM2 HiFi verb, 8 `QUAT_MI2S_RX Audio Mixer` controls, TFA9874 x2; 1 kHz tone played via `hw:0,0` without error on the candidate boot; owner heard audio earlier | [`docs/evidence/2026-11-26-hardware-session-004/README.md`](docs/evidence/2026-11-26-hardware-session-004/README.md) | **PARTIAL** |
| Subsystem sensors | SSC firmware/PD and QRTR service 400 up; `sns_reg_ctrl` metadata added; `hexagonrpcd` still segfaults during registry processing and `libssc` never enumerates a sensor (`Unknown`); a 3-minute gdb run did not reproduce the crash | [`docs/evidence/2026-11-26-hardware-session-004/README.md`](docs/evidence/2026-11-26-hardware-session-004/README.md), [`docs/sensors/recon.md`](docs/sensors/recon.md) | **FAILED** |
| SXMO session robustness | Session watchdog unblanks the panel, reloads sway when `sxmobar` dies (bar self-heal) and repairs an empty `sxmo.state`; `~/.profile` no longer latches `~/.autostart-disabled`; stale sway holding `/dev/dri/card0` documented as the restart trap | `packaging/device-oneplus-guacamoleb/guacamoleb-session-fix*`, `tools/hardware/wayland/profile` | **OBSERVED** |
| Working baseline snapshot | M2 SXMO image on slot A with a live SXMO/sway session, working touch/buttons/power-wake/status bar; **short test only (~30 min), no long-run stability claim**; boot image and rootfs config snapshot backed up | [`docs/evidence/2026-11-26-working-snapshot/README.md`](docs/evidence/2026-11-26-working-snapshot/README.md) | **OBSERVED (short)** |
| Subsystem modem | ModemManager detects the modem over QRTR (`[QUALCOMM INCORPORATED] 0`), IPA driver loaded, SLPI/ADSP/modem remoteprocs running; no SIM, so registration/data are untestable | [`docs/evidence/2026-11-26-hardware-session-004/README.md`](docs/evidence/2026-11-26-hardware-session-004/README.md) | **PARTIAL** |

## Offline subsystem implementation (2026-11-25)

Audio, sensors/auto-rotate, the ambient-light (brightness) sensor, modem/cellular
data and cameras — previously all "Not tested" — now have complete **offline**
implementations: kernel patches ported to the `7.0.0-sm8150` line, device-tree
fragments compiled on top of the verified working DTB, userspace/firmware
packaging, and a reproducible offline build. **None of this is a hardware
result.** Each row stays WIP/UNTESTED until it is observed on this GM1901 in a
separately authorized session, and every hardware step still needs its own
owner approval.

| Item | Result |
|---|---|
| Reference review | Four reference ports reviewed; reused the Nura audio/IPA/FastRPC/CAMSS work, verified what 7.0 already has, dropped the rest with evidence |
| Device tree | `dts/guacamoleb/` compiles to a candidate DTB that differs from the installed working DTB only inside the declared allowlist (`added=104, removed=0, unexpected=0`) |
| Kernel patches | 23 patches (audio 2, sensors 1, modem 2, cameras 18) apply cleanly in order to the pristine 7.0.0 tree |
| Kernel build | `Image.gz` `95c3c041…` + 832 modules built offline; 28/28 required config symbols and 15/15 required drivers verified (`qcom-camss`, `imx586`, `ipa`, `fastrpc`, `snd-soc-tfa9874`, …) |
| Candidate boot image | `e7f528a9…` (27 599 870 B) assembled from the installed DP-2p baseline, header/cmdline/initramfs preserved — **not flashed** |
| Userspace / firmware | Firmware bundle generated offline from the local LineageOS OTA: `adsp`/`slpi`/`cdsp` split+PIL, `ipa_fws.mbn`, 5 PD `.jsn`, verified Wi-Fi/modem merged (92 files, `197ac65c…`); sensor tree extracted (65 JSON configs + sdsp). Both pmOS packages **built offline**: firmware `30820824…` (48.33 MiB) and device `0c57ea3a…` (3.42 MiB) |
| Device install | **OBSERVED 2026-11-26**: firmware package, 832-module `-subsys` tree and device package installed over Wi-Fi; persist sensor registry dumped read-only (STK2232/LSM6DSM/MMC5603x). Candidate boot image prepared `4a497653…` — not yet booted (USB not attached) |

Evidence hub with hashes, patch matrix and reproduction commands:
[Offline subsystem implementation](docs/bringup/offline-subsystems-2026-11-25.md) ·
[Audio](docs/audio/recon.md) · [Sensors/Brightness](docs/sensors/recon.md) ·
[Modem](docs/modem/recon.md) · [Cameras](docs/cameras/recon.md).

## Hardware Support Status

Status vocabulary: **Working** means physically validated on this GM1901;
**Partial** means one path works but stability, coverage or persistence remains
open; **WIP** means implementation or validation is incomplete; **Not tested**
means no claim is made.

| Subsystem | Status | Driver / implementation | GM1901 evidence and limits |
|---|---|---|---|
| Bootloader / ABL | ✅ Working | Qualcomm ABL, Android header-v2 boot image | Direct native Linux boot on slot A; slot B remains protected |
| Linux rootfs | ✅ Working | UFS rootfs, OpenRC | Writable rootfs and normal services observed |
| UFS storage | ✅ Working | `ufshcd-qcom`, HS-G3 cap | HS-G4 deliberately disabled because of prior link/write risk |
| RAM / CPU | ✅ Working | SM8150 platform support | 8 cores and about 7.4 GiB RAM observed |
| Internal display | ✅ Working | MSM DPU/DRM/DSI + panel DT support | DSI-1 1080×2340, boot animation, console, Xorg and XFCE observed |
| External DisplayPort / HDMI | ✅ Working | Type-C/FSA4480, DP AUX, MDSS DP | DP-1 2560×1080@60, EDID read and owner-confirmed monitor image |
| GPU acceleration | ✅ Working | `msm`/`adreno` + Freedreno `FD640`, GMU v2.0.261 | Accelerated rendering observed under Xorg glamor and under sway/wlroots; firmware comes from the initramfs. Long-run stability still under observation: earlier Xorg sessions produced GPU translation faults and hangcheck recoveries. |
| Touchscreen | ✅ Working | `rmi4_i2c` + Synaptics S3706B (F12 multi-touch) | RMI4 binds at I²C address `0x20`; `event` device reports `INPUT_PROP_DIRECT` multi-touch, 117 contacts and the full 1080×2340 coordinate range; libinput reports `type: touch` and taps drive the Sxmo menu. |
| Volume keys | ✅ Working | PMIC GPIO `gpio-keys` | `KEY_VOLUMEUP` (115) and `KEY_VOLUMEDOWN` (114) exposed as the `1:1:gpio-keys` input device; Sxmo uses them for menu navigation (owner-confirmed). |
| USB gadget / SSH | ✅ Working | DWC3 USB NCM | `usb0` and SSH at `172.16.42.1` observed |
| USB host / dock hub | ✅ Working | DWC3 role switch, Type-C, USB hub | Hub and dock peripherals enumerate; Ethernet was validated in Stage A |
| Keyboard / mouse | ✅ Working | BlueZ HID; Xorg/libinput | Bluetooth keyboard and mouse operate in XFCE |
| Wi-Fi | ✅ Working | WCN3990, `ath10k_snoc`, MPSS/WLFW | 2.4/5 GHz association, DHCP and Wi-Fi SSH observed |
| Bluetooth | ✅ Working | QCA controller, UART13, BlueZ | HID keyboard/mouse paired and connected; broader audio profiles not claimed |
| Battery gauge | ✅ Working | PM8150B fuel gauge | Percentage, voltage, temperature and charge state observed |
| Charging through dock | ⚠️ Partial | PM8150B / dock power path | Owner observed slow charging through the dock. Charge rate and behavior under sustained load still need measurement. |
| Audio | 🛠️ WIP | SLIMbus WCD9340 + 2× NXP TFA9874 on QUATERNARY MI2S + QDSP6 ADSP | **OBSERVED on the `-subsys-m2` candidate:** card `O7 [OnePlus 7]` with 8 `QUAT_MI2S_RX Audio Mixer` controls; a 1 kHz tone played through `hw:0,0` without error and the owner heard audio in an earlier session. UCM2 profile and TFA9874 bring-up are in the device package; route switching across speaker/earpiece/mic and call audio remain **UNTESTED**. [Audio recon](docs/audio/recon.md) |
| Brightness Sensor (ambient light) | ❌ Not working | SLPI SSC ALS = **STK2232** (OBSERVED from the per-unit persist registry; see sensor recon §8) → hexagonrpcd/libssc → iio-sensor-proxy; backlight `/sys/class/backlight/ae94000.dsi.0` | SSC PD and QRTR service 400 are up, but `hexagonrpcd` segfaults and `libssc` never enumerates a sensor, so no ALS sample or auto-brightness behaviour is possible yet — **FAILED**. [Brightness section](docs/sensors/recon.md) |
| Cameras | 🛠️ WIP | SM8150 CAMSS + 2× CCI + C-PHY, Sony IMX586 (main), Sony IMX471 (front), LC898217XC AF | **OBSERVED:** main IMX586 captures 4000×3000 RAW10; the **Camera (raw)** helper app saves a JPEG to `~/Pictures/` and opens it (owner-confirmed). Front IMX471 fails chip-ID (`-EIO`), the 5 MP depth camera is unmodelled and its port disabled. No ISP/AE/AWB/preview yet. [Camera recon](docs/cameras/recon.md) |
| Modem / cellular data | 🛠️ WIP | MPSS PAS + QRTR + IPA v4.1 (`rmnet_ipa0`) | **OBSERVED:** SLPI/ADSP/modem remoteprocs running, IPA driver loaded, ModemManager lists `[QUALCOMM INCORPORATED] 0`. No SIM is inserted, so registration and data remain **UNTESTED**. [Modem recon](docs/modem/recon.md) |
| Sensors / auto-rotate | ❌ Not working | SLPI sensor DSP (SSC) + FastRPC; LSM6DSM accelerometer/gyro, MMC5603x magnetometer, STK2232 ALS (per-unit persist registry OBSERVED) | SSC PD is up and the serviced registry is writable, `sns_reg_ctrl` metadata added, but `hexagonrpcd` segfaults while processing the registry; `libssc`/iio-sensor-proxy enumerate nothing, so auto-rotate and auto-brightness are blocked — **FAILED**. Needs a working `hexagonrpcd` run under gdb/registry tracing. [Sensors recon](docs/sensors/recon.md) |
| Vibration / haptics | ⏳ Not tested | AW8697 candidate path | No native Linux actuator test recorded |
| NFC | ⏳ Not tested | NXP NCI candidate path | No tag-read evidence |
| Permanent installation | ⚠️ Partial | Authorized `boot_a` deployment only | Native Linux is deployed on slot A; final long-run and recovery claims remain open |

## Known limitations and open work

- Gate E still needs a stability verdict. The current Sxmo boot shows zero GPU
  faults, but earlier Xorg sessions produced the SMMU translation-fault family
  and hangcheck recoveries; establish a long-run baseline before claiming
  stability. [Wayland result](docs/evidence/2026-11-25-wayland-sway-result.md)
- The internal command-mode DSI panel only renders on wlroots' **legacy DRM
  path** (`WLR_DRM_NO_ATOMIC=1`) and needs `WLR_NO_HARDWARE_CURSORS=1` because
  the DPU cursor plane draws a stripe artifact. After an idle blank the legacy
  path does not resume scanning by itself; Sxmo idle/suspend is disabled for
  now. [Sxmo result](docs/evidence/2026-11-25-sxmo-phone-session-result.md)
- Xorg and XFCE were removed on 2026-11-25; the previous `boot_a` image is kept
  as a verified rollback (`build/hardware-gm1901/rollback/boot_a-backup-stock.img`).
- The owner attributes slow charging to the dock's power consumption. Earlier
  journal captures show discharge during specific adapter sessions. The charger,
  dock and load need to be recorded together when comparing those results.
  [Owner follow-up](docs/bringup-journal.md#2026-11-24--owner-follow-up-on-xfce-rotation-and-dock-charging)
- The DP connector currently exposes a reduced mode list in some dock states;
  link-rate and mode-pruning follow-up remains open even though 2560×1080 works.
  Attaching the dock at boot yields a full EDID.
- Audio, cameras, modem, sensors, haptics and NFC are not claimed until
  independently tested on this unit. The audio, camera, modem, sensor and
  ambient-light subsystems now have complete offline implementations (kernel
  patches, device tree, userspace packaging and offline build evidence) but
  every one of them is still **UNTESTED** on hardware and needs firmware plus a
  separately authorized boot session. [Offline subsystem implementation](docs/bringup/offline-subsystems-2026-11-25.md)
- The exposed SSH key still requires owner-authorized rotation; see
  [`docs/security/ssh-key-rotation.md`](docs/security/ssh-key-rotation.md).

## Safety rules

- Linux development is **slot A only**. Never touch any `_b` partition, switch
  slots, or modify shared `persist`/modem calibration partitions.
- Every new slot-A image needs explicit owner authorization before flashing;
  every reboot/temporary boot is separately authorized.
- Keep image hashes, target partition, rollback image and fresh battery checks
  in the evidence record before hardware operations.
- After two failed experiments for one root cause, stop hardware work and do an
  evidence review. USB disappearance is not proof of kernel boot.

## Project documentation

- [Installation plan and phases](ONEPLUS7-LINUX-PLAN.md)
- [Offline subsystem implementation (audio, sensors, modem, cameras)](docs/bringup/offline-subsystems-2026-11-25.md)
- [Audio recon](docs/audio/recon.md) · [Sensors + brightness recon](docs/sensors/recon.md) · [Modem recon](docs/modem/recon.md) · [Camera recon](docs/cameras/recon.md)
- [Device tree source of record](dts/guacamoleb/sm8150-oneplus-guacamoleb.dts) · [kernel patch series](patches/kernel/series)
- [Current session handoff](docs/SESSION_HANDOFF.md)
- [Bring-up journal](docs/bringup-journal.md)
- [M2 deployment runbook](docs/m2-deployment-runbook.md)
- [Slot-B preservation policy](docs/slot-b-preservation.md)
- [Wi-Fi current state](docs/wifi/current-state.md)
- [DisplayPort evidence](docs/displayport/)
- [Desktop autostart](docs/desktop-autostart.md)

## Reference projects

These repositories supplied the README structure and comparison material:

- [OnePlus 7 Pro / Nura](https://github.com/emilyastranova/guacamole_nura)
- [OnePlus 7 Pro extended bring-up](https://github.com/TheDankMan94/oneplus7pro-postmarketos)
- [OnePlus 7T Pro mainline bring-up](https://github.com/yuweiyuan8/hotdog-linux-bringup)
- [OnePlus 7 GM1903 postmarketOS port](https://github.com/regueiroangel/oneplus7-postmarketos)

The reference repositories document other boards and therefore do not change
the evidence status of this GM1901 project.
