# GM1901 hardware session 002 — 2026-11-26

Slot-A bring-up session on the RAM/flashed candidate kernel with the subsystem
DTB (audio, sensors, modem, cameras) plus the guacamoleb panel driver module.
The session started as a `fastboot boot` validation and ended with the tested
image written to `boot_a`; slot B was never touched.

## Image under test

| Item | Value |
| --- | --- |
| Kernel | `7.0.0-sm8150-subsys` (Image.gz sha256 `95c3c041b420fb74…`) |
| DTB | `sm8150-oneplus-guacamoleb-subsystems.dtb` sha256 `0806721b3c36881e…`, 110 218 B |
| Boot image | `boot-subsystems.img` sha256 `f9860bb40a5a3f94…`, 27 598 848 B |
| Slot | `androidboot.slot_suffix=_a`, `current-slot: a` |
| Battery at flash | 4343 mV (~84 %) |
| Backup | `boot_a` before this session: `artifacts/rollback/boot_a-current-2026-11-26.img`, sha256 `413e2d99…`, 28 311 552 B |

## Results

Legend: **OBSERVED** = seen on this unit, **FAILED** = attempted and failed,
**PARTIAL** = path proven but the physical outcome still needs the owner to
confirm (sound) or a further fix (sensors).

| Subsystem | Result | Evidence |
| --- | --- | --- |
| Internal display | **OBSERVED** | `card0-DSI-1 connected`, `enabled`, backlight `1023/1023`; owner confirmed the boot log is visible on the phone screen |
| Panel driver | **OBSERVED** | `panel-oneplus-guacamoleb.ko` loaded from `/lib/modules/7.0.0-sm8150-subsys/extra/`, `msm_dpu … bound ae94000.dsi`, `fb0: msmdrmfb` |
| Audio card | **OBSERVED** | `card 0: O7 [OnePlus 7]`, driver `sm8150`, PCM 0–5 |
| UCM profile | **OBSERVED** | `alsaucm -c "OnePlus 7" list _verbs` → HiFi; the file must be `conf.d/sm8150/OnePlus 7.conf` (`snd-sm8150.conf` fails) |
| Speaker path | **PARTIAL** | after `modprobe -r snd_soc_sm8150 && modprobe snd_soc_sm8150`: `QUAT_MI2S_RX Audio Mixer MultiMedia1` exists, TFA9874 "OxygenOS speaker profile prepared"/"unmuted", quiet 440 Hz WAV plays without error; **audibility not yet confirmed by the owner** |
| Main camera | **OBSERVED** | `imx586 4-001a` binds, libcamera lists `Internal back camera`, `cam --stream role=raw --capture=2` → 2 frames 4000×3000 SRGGB10 (\~30 fps) |
| CAMSS probe | **OBSERVED** (fixed) | two endpoint nodes without a remote endpoint made `v4l2_async_nf_add_fwnode_remote()` return `-ENOTCONN` and failed the whole probe; removing them (ports 0 and 3) fixed it |
| Front camera IMX471 | **FAILED** | `imx471 3-0010: failed to find sensor: -5` (I2C NACK on chip-ID read); the port/node are removed from the DT until the power sequence is proven |
| 5 MP depth camera | **UNTESTED** | no mainline driver; node removed (port 0) |
| SSC sensor core | **OBSERVED** | SLPI remoteproc running, `/dev/fastrpc-sdsp`, QRTR service 400 "Snapdragon Sensor Core service", registry written (`sns_reg_config`, 7 255 B) |
| Sensor enumeration | **FAILED** | `ssccli`/`iio-sensor-proxy`: `Unable to initialize <sensor> sensor: UNKNOWN`; `HasAccelerometer=false`, `HasAmbientLight=false`; hexagonrpcd r17 (writable files + fremove + listener limit + frename, nura set) stays alive and serves the registry, but libssc never gets a usable sensor. r13 (hotdog set) dies with `Unsupported handle: 4294967295`; r14/r15/r16 variants hit `Unexpected buffer count: 1f030000` and/or `Could not read file: Is a directory` |
| Auto-brightness / auto-rotate | **BLOCKED** | both depend on the ambient-light/accelerometer path above |
| Modem | **OBSERVED** (partial) | ModemManager sees `QUALCOMM INCORPORATED` modem over QRTR; state `failed: sim-missing`, no SIM fitted; `rmnet_ipa0` present but DOWN; IPA driver loaded |
| Flash LEDs | **OBSERVED** | `/sys/class/leds/white:flash-0`, `white:flash-1` |

## Incidents

1. **ABL fell back to slot-B Android recovery.** Several normal reboots without
   an Android `boot_success` mark exhausted the slot-A retry counter and the
   bootloader booted the slot-B recovery. Recovered with
   `fastboot set_active a` followed by `fastboot flash boot_a` of the tested
   image; slot B was only booted, never written. Expect the counter to run down
   again after several unboot-successful cycles: re-run `fastboot set_active a`
   when the phone lands in slot-B recovery.
2. **Black screen after the first subsystem boot.** The `-subsys` kernel config
   did not include the guacamoleb panel driver at all (the matched `-panel`
   config has a local Kconfig symbol our kernel tree does not define). Fixed by
   building `build/panel-module/panel-oneplus-guacamoleb.c` as an out-of-tree
   module for `7.0.0-sm8150-subsys` and installing it to
   `/lib/modules/7.0.0-sm8150-subsys/extra/`; `/etc/modules` lists it so it
   loads at boot. The kernel build should eventually carry it as a proper
   patch instead of a rootfs module.
3. **Audio card probed before the TFA9874 codecs**, so the speaker DAI link was
   missing at boot (`QUAT_MI2S_RX Audio Mixer MultiMedia*` absent). Reloading
   `snd_soc_sm8150` after boot registers the link and playback works. A
   deferred-probe fix or a boot-time reload service is still needed.

## Reproduce the camera fix

The two failures came from endpoints with no `remote-endpoint`
(`v4l2_async_nf_add_fwnode_remote()` → `-ENOTCONN` → whole CAMSS probe fails).
In `dts/guacamoleb/camera.dtsi` the CAMSS `ports` node now only defines port 1
(main IMX586); the front IMX471 port and the unused port 3 were removed, and
the depth camera node was removed with them.

## Evidence files

`state.txt` — identity, DRM/backlight, modules, audio controls, sensor
service, modem, camera list and media graph. `dmesg.txt` — full dmesg of the
session. Raw camera test frames were deleted from the phone (30 MB) after the
capture; the command output is quoted above.
