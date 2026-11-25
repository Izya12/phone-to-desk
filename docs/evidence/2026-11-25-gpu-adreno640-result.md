# GM1901 Adreno 640 — hardware validation, 2026-11-25

Verdict: **acceleration works, stability is not yet solved.** The Adreno 640
initializes from the RAM-only candidate, loads its firmware from the initramfs,
and Xorg runs glamor on Freedreno `FD640` (OpenGL 4.6). One GPU translation
fault then triggered a hangcheck recovery and ended the Xorg session after
about 3.5 minutes of desktop use.

All observations below are OBSERVED on serial `37d5a1f7`, slot A, unless a line
says otherwise.

## Vehicles

| Item | Value |
| --- | --- |
| Image | `build/hardware-gm1901/boot-m2-gpu-fw.img`, 25 829 376 B |
| Image SHA-256 | `d103aaa1c9e7baaf476e4f5622d997063d09e1f835ff12edd5ada16bb5e4b54e` |
| Kind | temporary boot (`fastboot boot`), RAM only, **no partition write** |
| Kernel | `7.0.0-sm8150-panel` (pinned M2 kernel, unchanged) |
| GPU DTB | `9ae8cd5b…` — M2 base with `gpu@2c00000` and `gmu@2c6a000` set to `okay` and `zap-shader` `firmware-name` set |
| Initramfs | Stage A cpio plus a second cpio archive holding the six Adreno files |
| Boot transcript | `Sending 'boot.img' (25224 KB) OKAY [0.626s]`, `Booting OKAY [0.080s]`, exit 0, `2026-11-25T11:14:23Z` |
| Access | Wi-Fi SSH `10.187.1.109` 31 s after the command |

## Attempt 1 failure and its root cause (my defect, fixed)

The first build (`3fa2903b…`) delivered the firmware at `lib/firmware/...`.
The distribution initramfs stores everything under `/usr` and makes `/lib` a
**symlink** to `usr/lib`; emitting a `lib` directory entry replaced that
symlink. Userspace inside the initramfs could then no longer resolve
`/lib/ld-musl-aarch64.so.1`, init never started, and the phone showed a black
screen with **no USB device at all** — no fastboot, no ADB, no NCM.

Recovery was a physical power cycle; no partition had been written. The
corrected build adds the files at their real `usr/lib/firmware/...` paths and
refuses to emit any path that already exists in the distribution archive. The
tool now fails closed on a shadow attempt.

## Firmware loading from the initramfs

`CONFIG_DRM_MSM=y` probes before userspace, so `request_firmware` can only be
satisfied from the initramfs. It worked:

```
[drm:adreno_request_fw] loaded qcom/a630_sqe.fw from new location
[drm:adreno_request_fw] loaded qcom/a640_gmu.bin from new location
[drm] Loaded GMU firmware v2.0.261
```

The files were visible through the `/lib -> usr/lib` symlink exactly as the
loader expects, with no write to the installed rootfs.

## Driver binding and power state

* `adreno 2c00000.gpu: supply vdd not found, using dummy regulator`
* `adreno 2c00000.gpu: supply vddcx not found, using dummy regulator`
* `msm_dpu ae01000.display-controller: bound 2c00000.gpu (ops a3xx_ops)`
* `/sys/bus/platform/devices/2c00000.gpu/driver -> .../drivers/adreno`
* `/sys/class/devfreq/2c00000.gpu` present, governor `simple_ondemand`,
  frequencies `257 / 345 / 427 / 499.2 / 585 MHz`, 61 transitions recorded
* `gpu-irq` (GICv3 332) counted 262 interrupts shortly after boot
* `/dev/dri/renderD128` and `card0` present; `card0-DSI-1` connected/enabled at
  1080×2340, backlight 1023/1023

Two gaps in the device tree deserve recording: the GPU node has **no**
`vdd`/`vddcx` supplies (hence dummy regulators) and `gcc-sm8150` /
`sm8150-gpucc` report `sync_state() pending due to 2c6a000.gmu`, because the GMU
platform device never binds a driver of its own.

## Acceleration in the running session

Xorg started on the internal panel and configured hardware acceleration:

```
modeset(0): glamor: Using OpenGL 4.6 context.
modeset(0): glamor X acceleration enabled on FD640
modeset(0): [DRI2]   DRI driver: msm
AIGLX: Loaded and initialized msm
GLX: Initialized DRI2 GL provider for screen 0
```

`FD640` is the Freedreno Adreno 640. The owner observed a working image and a
mouse cursor that moved without stutter before the fault below.

## The GPU fault

```
[212.851362] *** gpu fault: ttbr0=000000010f7cb000 iova=0000000102e20000 dir=READ type=TRANSLATION source=CCU (0,0,0,1)
[212.931802] adreno 2c00000.gpu: [drm:a6xx_irq] *ERROR* gpu fault ring 0 fence 12 status 00800005 rb 01af/01af
[212.932111] msm_dpu ...: [drm:recover_worker] *ERROR* 6.4.0.1: hangcheck recover!
[212.932168] msm_dpu ...: *ERROR* 6.4.0.1: offending task: Xorg
```

The GPU read an address that was not mapped in its page tables; the driver
performed a hangcheck recovery, the GPU returned to 257 MHz / `suspended`, and
Xorg exited. No partition was touched and the rest of the system stayed up.

Cause is **not** attributed. Leading candidates, in order:

1. **Incomplete GPU power/clock model** — dummy `vdd`/`vddcx` regulators and
   `sync_state() pending due to 2c6a000.gmu`. The GPU runs at its OPP
   frequencies without supply votes and without the clock-controller handover
   completing.
2. **Missing interconnect (bandwidth) votes** in this DTB/kernel path, so GPU
   memory traffic may race an unvoted path.
3. A genuine Mesa/Freedreno or command-stream issue.

The ten `arm-smmu 15000000.iommu` translation faults at t≈0.945 s belong to DPU
initialisation and are the previously known display faults; the count did not
grow when the dock was attached later.

## External display

With the dock attached the phone switched to USB host mode and enumerated the
dock (USB 2.0 hub, WCH `cdc_ether` LAN at `eth0`). DisplayPort came up:

* `card0-DP-1: connected, enabled`
* `/sys/class/drm/card0-DP-1/edid` = **0 bytes**
* `[drm:msm_dp_bridge_get_modes] *ERROR* failed to get DP sink modes, rc=0`
* only fallback modes offered: `640x480 1024x768 800x600 800x600 848x480`

This is the known empty-EDID issue with this dock ([2026-11-24 stage-1
evidence](2026-11-24-hardware-stage1.md)); the recorded workaround is a reboot
with the dock already attached, after which the native EDID is read. It could
not be exercised in this RAM session.

## Acceptance status

| Criterion | Status |
| --- | --- |
| DRM render node and Adreno 640 reported | PASS — `renderD128`, glamor on `FD640` |
| Visible bounded GL workload | PARTIAL — desktop ran accelerated, then one GPU fault |
| ZAP authentication in dmesg | Not printed by this kernel; GMU firmware loaded and GMU ran |
| No new IOMMU faults | PASS for the dock attach; GPU itself produced one translation fault |
| DisplayPort / Vulkan | NOT TESTED — DP EDID empty, Vulkan tools absent |

## Residual unknowns

* Whether the fault reproduces at the same workload and whether it is
  supply/clock related.
* Whether ZAP authentication actually succeeded (no kernel message; GMU
  firmware load implies the GPU proceeded past it).
* DP EDID recovery in a dock-attached boot.

## Artifacts

`artifacts/hardware-gm1901/gpu-20261125T111423Z/`

| File | Bytes |
| --- | --- |
| `dmesg-full.txt` | 55 529 |
| `Xorg.0.log` | 15 031 |
| `gpu-state.txt` | 644 |
| `driver-binding.txt` | 307 |
| `drm-nodes.txt` | 515 |
| `userspace.txt` | 456 |
| `uname.txt` | 1508 |

Boot transcripts:

* success: `artifacts/hardware-gm1901/gpu/fastboot-boot-attempt2-20261125T111423Z.log`
* failed attempt 1: `artifacts/hardware-gm1901/gpu/fastboot-boot-20261125T110819Z.log`
* preflight: `artifacts/hardware-gm1901/gpu/preflight-20261125T110800Z.txt`
