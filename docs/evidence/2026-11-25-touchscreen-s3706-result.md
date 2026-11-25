# GM1901 Synaptics S3706B touchscreen — hardware validation, 2026-11-25

Verdict: **PASS**. The panel is an RMI4 device and works through the mainline
`rmi4_i2c` stack: it enumerates, creates an input device, and reports
multi-touch coordinates across the whole 1080×2340 area.

All observations are OBSERVED on serial `37d5a1f7`, slot A, from a RAM-only
temporary boot.

## Vehicle

| Item | Value |
| --- | --- |
| Image | `build/hardware-gm1901/boot-m2-combo2.img`, 25 853 952 B |
| Image SHA-256 | `8141ea03df97c391b7cc7c3f85d17afa436d03a19ea81cb5ce7822f0b814294f` |
| Kernel | combined build, release `7.0.0-sm8150-panel`, RMI4 built in (`RMI4_CORE/I2C/F11/F12=y`) plus the reset-GPIO patch |
| DTB | `b8d066b6…` — `i2c@c80000` and `dma-controller@c00000` `okay`, `touchscreen@20` `syna,rmi4-i2c` |
| Boot | `Sending 'boot.img' (25248 KB) OKAY [0.628s]`, `Booting OKAY [0.080s]` |

## The blocker that had to be fixed first

The first combined boot enumerated **no** I2C bus for the panel and printed no
RMI4 line at all. dmesg explained why:

```
platform c80000.i2c: deferred probe pending: geni_i2c: Failed to get tx DMA ch
gcc-sm8150 100000.clock-controller: sync_state() pending due to c80000.i2c
```

`drivers/i2c/busses/i2c-qcom-geni.c` requests a TX DMA channel unconditionally
(`dev_err_probe`, `goto err_tx`), and the M2 base device tree carried
`/soc@0/dma-controller@c00000` (`qcom,sm8150-gpi-dma`) as `status = "disabled"`.
Without the DMA controller the bus never registered, so the `touchscreen@20`
child was never instantiated. Enabling that one node fixed it — the touch
hardware itself was never the problem.

## Enumeration

```
[0.776163] rmi4_i2c 1-0020: registering I2C-connected sensor
[0.910230] rmi4_f01 rmi4-00.fn01: found RMI device, manufacturer: Synaptics, product: S3706B, fw id: 2941235
[0.954300] input: Synaptics S3706B as /devices/platform/soc@0/cc0000.geniqup/c80000.i2c/i2c-1/1-0020/rmi4-00/input/input1
```

RMI4 functions discovered on `rmi4-00`: `fn01`, **`fn12`**, `fn34`, `fn51`,
`fn54`, `fn55`. There is no `fn11`; the touch reporting comes from **F12**
(2D multi-touch), which is exactly what the device tree declared.

Input device:

```
N: Name="Synaptics S3706B"
P: Phys=rmi4-00/input0
H: Handlers=event1
B: PROP=2          (INPUT_PROP_DIRECT)
B: EV=b            (SYN | KEY | ABS)
B: ABS=6f3800001000003
```

## Captured touch traffic

One interactive `sudo` capture of `/dev/input/event1` for 45 s while the owner
swept the four corners and did a two-finger pinch; decoded on the host by
`tools/hardware/decode_touch.py`.

| Metric | Value |
| --- | --- |
| Raw bytes | 160 608 |
| Records | 6692 × 24-byte `input_event` |
| `BTN_TOUCH` presses | 36 |
| Contacts started (`ABS_MT_TRACKING_ID`) | 117 |
| Multi-touch slots used | 0, 1, 2, 3, 4 |
| **X range** | **0 … 1079** |
| **Y range** | **22 … 2339** |
| Axes reported | `ABS_MT_POSITION_X/Y`, `ABS_MT_PRESSURE`, `ABS_MT_TOUCH_MAJOR/MINOR`, `ABS_MT_SLOT`, `ABS_MT_TRACKING_ID`, plus legacy `ABS_X/Y/PRESSURE` |

The coordinate range matches the 1080×2340 panel exactly, and five slots show
the controller supports at least five simultaneous contacts. This is the
physical acceptance the earlier analysis could only hypothesise.

## Environment notes

* The screen is 1080×2340 (`card0-DSI-1`, connected/enabled, backlight 1023).
* A Bluetooth mouse was also connected and picked up by Xorg
  (`BT5.2 Mouse`, `event2` / `event3`), so the input stack works for both
  external HID and the internal panel.
* On this same boot the Adreno driver produced repeated translation faults and
  two hangcheck recoveries, and the panel went black afterwards. That is a GPU
  problem, not a touchscreen problem — the touch node keeps reporting.

## Residual unknowns

* Touch was validated as an evdev source; libinput/xfce pointer integration on
  the panel (cursor follows the finger) was not separately asserted.
* The right-hand/left-hand orientation and the exact `syna,sensor-type` mapping
  were not tuned; the raw range already covers the full panel.

## Artifacts

`artifacts/hardware-gm1901/touch-20261125T115527Z/`

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `evdev-event1.raw` | 160 608 | `5b67e086f8238242920580e02ac75c0c8d74f96b90273234ebbf5a4d147a0f1a` |
| `evdev-event1.err` | 11 | `b4a6c06672677cf0e25ec72bec83beae33305cee4b8087f168962014373b02bb` |

Supporting state: `artifacts/hardware-gm1901/combo-20261125T114834Z/`
(`dmesg-full.txt`, `dmesg-after-touch.txt`, `rmi4-state.txt`,
`input-devices.txt`, `Xorg.0.log`).
