# GM1901 hardware session 003 — M2-based subsystem candidate (RAM boot)

Goal: check whether the subsystem kernel/DTB can be rebased onto the
**validated M2 SXMO baseline** so that display, touchscreen, volume keys,
Bluetooth and HDMI stay functional while the audio/camera/modem/sensor stack is
carried on top. Nothing was flashed: the candidate was started with
`fastboot boot`, `boot_a` still holds the working M2 SXMO image.

## Image under test

| Item | Value |
| --- | --- |
| Baseline | `build/hardware-gm1901/boot-m2-sxmo-vol.img` sha256 `fe0896ec…` (M2 SXMO, verified working) |
| Kernel | `7.0.0-sm8150-subsys-m2`, Image.gz sha256 `e109f8de…` (M2 config `config-combined.aarch64` + subsystem fragment + 24 patches incl. RMI4 I²C reset) |
| DTB | sha256 `e161f6c719847b48…`, 113 639 B — M2 SXMO DTB source as the base + subsystem nodes (audio, sensors, modem, cameras, IMX586 IMX471 gates) |
| Boot image | `build/bringup-kernel-m2/boot-subsystems-m2.img` sha256 `6e99ee94…`, 25 862 144 B |
| Boot method | `fastboot boot` only (no partition writes) |
| Modules | installed ahead of time at `/lib/modules/7.0.0-sm8150-subsys-m2` (832 objects) + panel driver in `extra/` |

## Results

| Area | Result | Evidence |
| --- | --- | --- |
| Boot | **OBSERVED** | `uname -r` = `7.0.0-sm8150-subsys-m2`; SSH over Wi-Fi after ~20 s |
| Internal display | **OBSERVED** | `card0-DSI-1 connected/enabled`, backlight 1023/1023, `sway`/`swaybg`/`sxmobar` running (SXMO session) |
| Touchscreen | **OBSERVED (device present)** | `Synaptics S3706B` and `gpio-keys` input devices; owner navigates the SXMO menu by touch |
| Status bar | **OBSERVED after `swaymsg reload`** | at session start `swaybar` showed `[error reading from status command]` and the `sxmobar` status child was a zombie; `swaymsg reload` respawned `swaybar` + `sxmobar -w -o pango` and the bar now shows workspace, battery, Wi-Fi and the clock (screenshots `screen-bar-error.png`, `screen-bar-ok.png`) |
| Bluetooth | **OBSERVED** | `hci0` UP RUNNING, paired keyboard/mouse listed |
| HDMI/DP | **OBSERVED (connector)** | `card0-DP-1` exists, `disconnected` (dock not attached) |
| Main camera | **OBSERVED** | libcamera lists `Internal back camera`; `cam … --stream role=raw --capture=1` → one 4000×3000 SRGGB10 frame (15 024 000 B) |
| Modem | **OBSERVED** | IPA driver setup, modem remoteproc up, ModemManager lists the Qualcomm modem (`sim-missing`) |
| Audio | **OBSERVED (audible)** | card `O7 [OnePlus 7]`, `QUAT_MI2S_RX Audio Mixer MultiMedia1` on, a 20 s 1 kHz tone at 14 000/32 767 amplitude played through `hw:0,0`; owner confirmed the tone is audible. Earlier 600-amplitude 440 Hz trials were simply too quiet |
| Sensors / ALS | **FAILED** | QRTR service 400 present but `hexagonrpcd-sdsp` stops and libssc reports no sensors (`HasAccelerometer`/`HasAmbientLight` absent) — same open blocker as session 002 |
| GPU | **OBSERVED after firmware install** | first session start failed with EGL `DRI2: failed to create screen` and `a630_sqe.fw` not found; installing `a630_sqe.fw`, `a640_gmu.bin` and `a640_zap.*` from `build/hardware-gm1901/firmware` into `/lib/firmware/qcom/` made the renderer work and sway start |

## Incident notes

1. Panel module was rebuilt for `7.0.0-sm8150-subsys-m2` and placed in
   `/lib/modules/7.0.0-sm8150-subsys-m2/extra/`; it must also be listed in
   `/etc/modules`. Without it the kernel brings up only `simple-framebuffer`
   and sway cannot start.
2. The M2 SXMO baseline carries its Adreno firmware inside the image's
   environment, not on the rootfs; the subsystem kernel needs
   `/lib/firmware/qcom/a630_sqe.fw` + `a640_gmu.bin` + `a640_zap.*` explicitly.
   These should be shipped by the device package.
3. The panel driver is still an out-of-tree module; it should become a normal
   kernel patch (`patches/kernel/panel/`) so the module comes from the kernel
   build and the image is self-contained.
4. Sensors remain the only failed subsystem: hexagonrpcd must stay alive and
   libssc must enumerate the SSC registry; see
   [sensors recon](../../sensors/recon.md).

## Files

`state.txt` (identity, DRM/backlight, session, inputs, BT, subsystems, sensors)
and `dmesg.txt` (full boot log, 78 KB) in this directory. Candidate image and
modules live under `build/bringup-kernel-m2/`.

## Sensors: hexagonrpcd crash narrowed down

The sensor path is reachable (SSC service 400, `/dev/fastrpc-sdsp`, writable
tree at `/var/lib/guacamoleb/sensors` with `registry/`, `sns_reg_version`,
`file1`, `file2`, `project_info`, and the served root
`/usr/share/qcom/sm8150/oneplus/guacamoleb` symlinked into it), but
`hexagonrpcd 0.4.0-r17` (nura writable/fremove/listener/frename patches) does
not survive the DSP's boot-time file protocol:

- run with the **service root** (`-R /usr/share/qcom/sm8150/oneplus/guacamoleb`):
  `Starting hexagonrpcd (INIT_ATTACH_SNS)`, then
  `Unsupported handle: 4294967295` and a `Segmentation fault`;
- run with the **writable tree** as root (`-R /var/lib/guacamoleb/sensors`):
  the server stays alive, but the DSP logs `Could not open
  /vendor/etc/sensors/sns_reg_config`, `/mnt/vendor/persist/sensors/registry/…`,
  `/persist/sensors/registry/…` and `/sys/devices/soc0/*`, i.e. the served
  namespace does not match the paths the DSP expects;
- the `hexagonrpcd-sdsp` OpenRC service therefore ends up `stopped` and
  `iio-sensor-proxy` reports `HasAccelerometer=false`, `HasAmbientLight=false`.

Next probe: reproduce the crash against the reference nura build on a clean SSC
boot (the reference service file and registry layout are identical, so the
difference is in the patch application or in the served-root mapping), then fix
`fremove`/handle accounting or map the `/vendor` + `/persist` namespaces
explicitly. Until then, brightness auto-adjust and auto-rotate remain blocked.

