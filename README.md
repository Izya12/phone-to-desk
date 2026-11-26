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
| Kernel | `7.0.0-sm8150-panel #5` |
| Rootfs | postmarketOS edge, OpenRC, writable UFS rootfs |
| Internal display | DSI-1, 1080×2340, connected/enabled |
| External display | DP-1, 2560×1080, connected/enabled through USB-C dock |
| GPU | Adreno 640, Freedreno `FD640`, GMU v2.0.261 from the initramfs |
| Touchscreen | Synaptics S3706B over RMI4 (F12 multi-touch), libinput `type: touch` |
| Desktop | Sxmo on sway (phone mode) / labwc with Xwayland (desktop mode); Xorg and XFCE removed |
| Network | USB NCM `172.16.42.1`; Wi-Fi `wlan0`, DHCP and SSH verified |
| Rollback | Authorized slot-A image only; never switch slots |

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
| Subsystem cameras | CAMSS probes after removing two remote-endless endpoints; main IMX586 binds and captures 4000×3000 RAW at ~30 fps; front IMX471 fails chip-ID (`-EIO`), 5 MP depth camera unmodelled | [`docs/evidence/2026-11-26-hardware-session-002/README.md`](docs/evidence/2026-11-26-hardware-session-002/README.md) | **PARTIAL** (main OBSERVED, front FAILED) |
| Subsystem audio | Card `O7 [OnePlus 7]`, UCM2 HiFi verb, TFA9874 x2 unmuted and quiet playback without error after a `snd_soc_sm8150` reload; boot-time probe order still wrong, audibility not yet owner-confirmed | [`docs/evidence/2026-11-26-hardware-session-002/README.md`](docs/evidence/2026-11-26-hardware-session-002/README.md) | **PARTIAL** |
| Subsystem sensors | SSC firmware/PD and hexagonrpcd registry write work, but libssc never enumerates a sensor (`Unknown`); auto-brightness and auto-rotate blocked | [`docs/evidence/2026-11-26-hardware-session-002/README.md`](docs/evidence/2026-11-26-hardware-session-002/README.md), [`docs/sensors/recon.md`](docs/sensors/recon.md) | **FAILED** |
| Working baseline snapshot | M2 SXMO image on slot A with a live SXMO/sway session, working touch/buttons/power-wake/status bar; **short test only (~30 min), no long-run stability claim**; boot image and rootfs config snapshot backed up | [`docs/evidence/2026-11-26-working-snapshot/README.md`](docs/evidence/2026-11-26-working-snapshot/README.md) | **OBSERVED (short)** |
| Subsystem modem | ModemManager detects the modem over QRTR, IPA driver loaded; `failed: sim-missing` (no SIM), so cellular is untestable this session | [`docs/evidence/2026-11-26-hardware-session-002/README.md`](docs/evidence/2026-11-26-hardware-session-002/README.md) | **PARTIAL** |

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
| Audio | 🛠️ WIP | SLIMbus WCD9340 + 2× NXP TFA9874 on QUATERNARY MI2S + QDSP6 ADSP | Offline implementation complete: DT fragment, two kernel patches (TFA9874 codec, SLIMbus multi-link map) and a packaged UCM2 profile; the ADSP firmware (`ADSP.HT.5.0.1-00196`, UNTESTED boot) is in the firmware APK. No ALSA card can appear until that package is installed on the device; speaker and microphone playback remain **UNTESTED**. [Audio recon](docs/audio/recon.md) |
| Brightness Sensor (ambient light) | 🛠️ WIP | SLPI SSC ALS = **STK2232** (OBSERVED from the per-unit persist registry; see sensor recon §8) → hexagonrpcd/libssc → iio-sensor-proxy; backlight `/sys/class/backlight/ae94000.dsi.0` | Offline implementation: DT/table/patch for the SLPI path plus a session auto-brightness daemon package. No mainline IIO driver exists for the part; no ALS sample or auto-brightness behaviour observed on this unit — **UNTESTED**. [Brightness section](docs/sensors/recon.md) |
| Cameras | 🛠️ WIP | SM8150 CAMSS + 2× CCI + C-PHY, Sony IMX586 (main), Sony IMX471 (front), LC898217XC AF | Offline implementation: 17 ported kernel patches and a 3-slot DT fragment. The 5 MP depth camera model is unknown and has no driver (slot disabled). No native Linux capture evidence — **UNTESTED**. [Camera recon](docs/cameras/recon.md) |
| Modem / cellular data | 🛠️ WIP | MPSS PAS + QRTR + IPA v4.1 (`rmnet_ipa0`) | MPSS/GLINK already run for Wi-Fi; added IPA DT enable (TrustZone GSI loader), bounded `gsi_trans_commit_wait` and the IPA v4.1 AP_MODEM_TX mapping fix, plus QRTR/ModemManager packaging. `ipa_fws.mbn` has now been extracted from the vendor image and hashed into the firmware bundle; SIM/registration/data remain **UNTESTED**. [Modem recon](docs/modem/recon.md) |
| Sensors / auto-rotate | 🛠️ WIP | SLPI sensor DSP (SSC) + FastRPC; LSM6DSM accelerometer/gyro, MMC5603x magnetometer, STK2232 ALS (per-unit persist registry OBSERVED) | Offline implementation: one FastRPC kernel patch, SLPI DT fragment (reserved pool, `qcom,vmids`), and the hexagonrpcd + libssc + iio-sensor-proxy userspace chain with a guacamoleb mount matrix. `slpi.mdt` + bNN and the firmware/device packages are installed; exact part list OBSERVED from the per-unit `persist` registry (STK2232, LSM6DSM, MMC5603x). No native Linux physical validation — **UNTESTED**. [Sensors recon](docs/sensors/recon.md) |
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
