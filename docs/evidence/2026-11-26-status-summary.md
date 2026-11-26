# Status summary — 2026-11-26

This page is the concise "what is done / what failed / what is next" view of the
GM1901 native-Linux bring-up as of 2026-11-26. It complements the
[working snapshot](2026-11-26-working-snapshot/README.md) and the
[hardware session 004](2026-11-26-hardware-session-004/README.md) evidence.

## Done and observed on this unit

| Area | What was observed | Evidence |
| --- | --- | --- |
| Boot | Native Linux boots from slot A (`7.0.0-sm8150-panel`); the `-subsys-m2` candidate RAM-boots with `fastboot boot` only | `docs/evidence/2026-11-26-working-snapshot/`, `.../hardware-session-004/` |
| Display | DSI-1 1080×2340 panel, backlight, GPU (Freedreno FD640), SXMO/sway phone session with a live status bar and lock screen | `.../hardware-session-004/screen-final.png` |
| Input | Synaptics S3706B touchscreen, volume keys as SXMO menu navigation, power key wake via `guacamoleb-powerkey`, `logind` power key ignored | `docs/evidence/2026-11-25-touchscreen-s3706-result.md` |
| Camera (main) | IMX586 captures 4000×3000 RAW10; a **Camera (raw)** SXMO entry (`guacamoleb-camera` → `raw10topnm` → `cjpeg`) saves a JPEG to `~/Pictures/` and opens it; the owner confirmed the app works | `tools/camera/`, `artifacts/camera-test-photo.jpg` |
| Audio | Card `O7 [OnePlus 7]`, 8 `QUAT_MI2S_RX Audio Mixer` controls; a 1 kHz tone plays through `hw:0,0` without error | `.../hardware-session-004/final-state.txt` |
| Modem | SLPI/ADSP/modem remoteprocs running; ModemManager lists `[QUALCOMM INCORPORATED] 0` | `.../hardware-session-004/final-state.txt` |
| Baseline backup | Boot image + rootfs config snapshot + package list saved; status tagged `working-2026-11-26-m2` | `artifacts/backups/2026-11-26-working-m2/README.md` |
| Session robustness | Watchdog unblanks the panel, reloads sway when `sxmobar` dies (bar self-heal) and repairs an empty `sxmo.state`; `~/.profile` no longer latches `~/.autostart-disabled` | `packaging/device-oneplus-guacamoleb/guacamoleb-session-fix*`, `tools/hardware/wayland/profile` |

## Failed / open

| Area | Failure | Current state |
| --- | --- | --- |
| Sensors (ALS, accel, gyro, magnetometer) | SSC PD and QRTR service 400 are up, but `hexagonrpcd` segfaults while processing the registry; `libssc` never enumerates a sensor. Adding the `sns_reg_ctrl` metadata file did not fix it. A 3-minute gdb run did not reproduce the crash — likely an interaction/timing issue. | **FAILED**; blocked auto-brightness and auto-rotate |
| Front camera IMX471 | Probe fails with `-EIO` (power sequence / chip-ID); 5 MP depth camera unmodelled | **FAILED / deferred** |
| Camera quality | The mainline pipeline exposes RAW only: no ISP, no preview, no AE/AWB. The helper app's half-resolution demosaic looks dark/green | **Open** (ISP/AE/AWB work) |
| Long-run stability | The M2 baseline snapshot was tested ~30 minutes only; no hours-long run or suspend/resume matrix | **UNTESTED** |
| Panel packaging | The panel driver is still an out-of-tree module for the `-subsys` kernel, not a regular kernel patch in `patches/kernel/` | **Open** |
| Permanent image | Candidate is RAM-booted only; slot A still carries the backed-up M2 image. Any permanent flash needs a separate owner authorization, a fastboot test and a rollback image | **Blocked on owner decision** |

## Next steps

1. **Sensors:** reproduce the `hexagonrpcd` fault under gdb with the SSC registry
   interaction (compare file-service behaviour against the nura reference), then
   re-test `libssc`/iio-sensor-proxy.
2. **Front camera:** fix the IMX471 power sequence (regulator/clock/reset order)
   and re-test chip-ID; model the depth camera later.
3. **Camera quality:** add ISP/AE/AWB steps (libcamera soft ISP tuning for
   IMX586 is the next lever).
4. **Panel driver:** convert the out-of-tree module into a kernel patch and ship
   the Adreno firmware in the device package.
5. **Stability:** long SXMO run, then decide on a permanent slot-A image with
   the owner (rollback = the backed-up M2 image; never a slot switch).
