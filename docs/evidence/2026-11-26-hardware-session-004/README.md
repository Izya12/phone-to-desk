# GM1901 hardware session 004 — M2-based subsystem candidate (RAM boot)

A second RAM-boot of the M2-based subsystem candidate, this time with the
rootfs fixes from the working-snapshot session (no automatic
`~/.autostart-disabled`, session watchdog, power-key daemon, `logind` power-key
ignore). Nothing was flashed: `fastboot boot` only, slot A's M2 image stayed
intact.

## Image under test

| Item | Value |
| --- | --- |
| Kernel | `7.0.0-sm8150-subsys-m2` |
| DTB | `e161f6c719847b48…` (M2 SXMO DTB base + subsystem nodes) |
| Boot image | `build/bringup-kernel-m2/boot-subsystems-m2.img`, sha256 `6e99ee94…` |
| Boot method | `fastboot boot` (no partition writes) |
| Rootfs | working M2 rootfs with `/lib/modules/7.0.0-sm8150-subsys-m2` and the panel module for this kernel |

## Results

| Area | Result | Evidence |
| --- | --- | --- |
| Boot | **OBSERVED** | `7.0.0-sm8150-subsys-m2`, SSH up after 18 s |
| Panel/display | **OBSERVED** | `panel_oneplus_guacamoleb` loaded, `card0-DSI-1 connected/enabled`, backlight 1023, `fb0/blank` 0 |
| SXMO session | **OBSERVED** | `sway` + `sxmobar` running; lock screen and status bar visible (`screen-final.png`) |
| Touch / buttons | **OBSERVED (owner-confirmed earlier)** | Synaptics S3706B + `gpio-keys`; power wake daemon and `logind` ignore active |
| Camera | **OBSERVED** | `cam -l` lists the IMX586; 4000×3000 SRGGB10 frame captured (15 024 000 B); the **Camera (raw)** helper app saves a JPEG and opens it (owner-confirmed) |
| Audio | **OBSERVED (path)** | card `O7 [OnePlus 7]`, 8 `QUAT_MI2S_RX Audio Mixer` controls, 1 kHz tone played via `hw:0,0` without error |
| Modem | **OBSERVED** | ModemManager started manually, lists `[QUALCOMM INCORPORATED] 0`; SLPI/ADSP/modem remoteprocs running |
| Sensors / ALS | **FAILED** | QRTR service 400 up, `sns_reg_ctrl` added, but `hexagonrpcd-sdsp` still segfaults; a 3-minute gdb run did not reproduce the crash; see below |

## Session-side bugs found and repaired during this boot

The candidate kernel itself was fine; the earlier "desktop falls to console,
bar missing, buttons dead" reports were three separate SXMO/rootfs issues:

1. **Stale sway holding DRM.** Restarting `tinydm` while the old sway still
   owned `/dev/dri/card0` made the new sway fail with
   `Failed to open device: '/dev/dri/card0': Resource busy`, then
   `~/.profile` dropped to a console. Fixed by killing the old session before
   restarting, and by removing the automatic `~/.autostart-disabled` latch from
   `~/.profile` (it is now a manual escape hatch only).
2. **Dead status bar.** `sxmobar` dies shortly after session start and swaybar
   shows `[error reading from status command]`. `guacamoleb-session-fix` now
   reloads sway whenever `sxmobar` is missing (20 s cooldown), which respawns
   the bar; `screen-final.png` shows a healthy bar.
3. **Buttons dead / empty SXMO stage.** `/run/user/10000/sxmo.state` can end up
   empty; SXMO then transitions to an empty stage and power/volume hooks never
   run. The watchdog now restores `unlock` when the state file stays empty
   (log: `repaired empty sxmo.state -> unlock`).

## Camera helper (owner-confirmed app)

There is no usable camera application for this device in postmarketOS: the
mainline CAMSS + libcamera pipeline here exposes only a RAW stream, so Megapixels
falls back to UVC. A small helper was added and installed during this session:

* `tools/camera/raw10topnm.c` — unpack RAW10 (4000×3000, 5008-byte stride) and
  write a half-resolution RGGB-demosaiced PPM.
* `tools/camera/guacamoleb-camera` — capture one frame with `cam`, convert to
  PPM, encode JPEG with `cjpeg`, save under `~/Pictures/`, open with `imv`.
* `tools/camera/guacamoleb-camera.desktop` — SXMO menu entry **Camera (raw)**.

The owner opened the app from the SXMO menu and confirmed it works. Output is
RAW-derived (no ISP, no auto-exposure/white balance) and currently looks
dark/green; image quality is a follow-up task. Sample:
`artifacts/camera-test-photo.jpg`.

## Sensors (open blocker)

`hexagonrpcd 0.4.0-r17` (nura patch set) still dies while the DSP processes the
registry. During this session the missing per-unit metadata file
`sns_reg_ctrl` was added to the served tree and to
`/var/lib/guacamoleb/sensors/`, but it did not change the failure:
`Could not read file: Is a directory` and missing `/proc/oppoVersion/modemType`
messages still appear, then `Segmentation fault`. A 3-minute `gdb` run did not
reproduce the crash, so the failure depends on the DSP interaction timing.
The earlier 0005 namespace patch idea was dropped: the nura 0001 patch already
maps `/persist/sensors/registry` to the writable served `sensors/` directory.

Next: run `gdb` with the registry/DSP interaction and compare against the nura
file-service reference; `tools/bringup/debug-hexagonrpcd-backtrace.sh` and gdb
are already on the device.

## Files

`boot-state.txt`, `final-state.txt`, `hexagonrpcd-gdb.txt`, screenshots
`screen.png` (bar error), `screen-after-reload.png`, `screen-unlock.png`,
`screen-final.png`.
