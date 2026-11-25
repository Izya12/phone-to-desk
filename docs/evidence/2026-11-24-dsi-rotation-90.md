# GM1901 DSI rotation — instrumented 90° failure, 2026-11-24

**FAILED (physical + logs):** applying 90° rotation to the built-in display
in the owner's XFCE settings made both displays black. Host-side capture
recorded display SMMU translation faults and subsequent Wi-Fi SSH loss.

## Setup

- M2 `7.0.0-sm8150-panel #5`, Nura/pmOS, slot A. Boot ID
  `67d1b5e2-5cf0-4b2b-b52c-b06cd978e380`.
- Dock attached, DP connected with a 256-byte EDID. Both connectors enabled.
  Pre-test battery 84% and 24.0 °C.
- Verified read-only capture over pinned Wi-Fi SSH: kernel
  `dmesg --follow-new --time-format=raw`, XFCE `xfconf-query -c displays -m -v`
  on the live session bus, and heartbeat every five seconds. Capture started
  about 03:21:05 UTC and streamed directly to the host.
- `/sys/module/drm/parameters/debug` is root-only. Noninteractive sudo
  was unavailable. The owner received the bounded KMS+ATOMIC mask command.
  Its application was not independently confirmed in this capture.

## Timeline and scope

| UTC (host receive time) | Observation |
|---|---|
| 03:22:40.412 | Last heartbeat, both connectors enabled, uptime 390.79 s. |
| 03:22:44.257 | XFCE writes `/Temp/DSI-1/Rotation (90)`. A comparison against the prior Default profile found a difference in this one property out of 24 DSI/DP properties. DP stayed at 2560×1080 @ 59.978424 Hz in the requested profile. |
| 03:22:44.325 | XFCE writes `/Schemes/Apply (Temp)`. |
| 03:22:44.670 | ~0.345 s after the Apply event arrived, the kernel stream shows `arm_smmu_context_fault: 5391 callbacks suppressed`, then ten visible translation-fault records at uptime 395.055677–395.056592 s. First visible IOVA `0x00fb6d00`, last `0x01128800`, FSR `0x402`, context bank 9, stream IDs `0x800` and `0xc20`. The suppression counter's accumulation window is unknown. |
| 03:22:52–53 | All three SSH streams time out. A fresh bounded connection also times out. Owner reports both screens are black. |

The captured interval contains no DPU encoder wait or vblank timeout
signature. The bundled SM8150 device tree assigns the display subsystem
`iommus = <&apps_smmu 0x800 0x420>`, which covers both recorded IDs. See
[SM8150 DTSI](../../artifacts/src/kernel-7.0.0-sm8150/arch/arm64/boot/dts/qcom/sm8150.dtsi).
The fault addresses differ from the boot-time fault burst around the
`0x9c000000` handoff framebuffer recorded in the [prior journal](../bringup-journal.md).

**INFERRED:** the rotation commit is associated with invalid display-DMA
translations. The capture does not identify the framebuffer, plane, mapping
lifetime or faulting register programming. Inspect the MSM/DPU scanout
buffer preparation, address programming and old framebuffer cleanup across
the modeset before proposing a fix. The Xorg RandR rotation value alone
does not establish that the hardware inline rotation path was used.

## Evidence

| Host log | SHA-256 |
|---|---|
| [kernel.log](../../artifacts/m2-validation/rotation-20261124T0320Z/kernel.log) | `e206ef45dc3034320fa176ee8b40da60d7505e7c652a6b4336dfd6e7b6182589` |
| [xfce.log](../../artifacts/m2-validation/rotation-20261124T0320Z/xfce.log) | `37df88fd8a1652356ef5ae04c5558835875701aaffb2c5cde7af2f8663c5887f` |
| [heartbeat.log](../../artifacts/m2-validation/rotation-20261124T0320Z/heartbeat.log) | `6c92db0fcea6d7996d2de7fff778a11de6df697f549c8e5cf9186fcc76fe3f58` |

## Recovery

**OBSERVED:** the owner rebooted to recover the phone. A read-only snapshot
at 03:25:58 UTC reached M2 on slot A with new boot ID
`bec73d54-63be-44b8-b67c-368a68627e63`. Both DRM outputs were
connected/enabled, DP EDID was 256 bytes, XFCE was up and battery was 74%.
Xorg selected 1080×2340 on DSI and 2560×1080 on DP at startup. The active
XFCE profile reports DSI rotation 0°. The restricted read-only pstore helper
returned zero records and zero bytes. The export passed host verification.
[Pstore export](../../artifacts/m2-validation/rotation-20261124T0320Z/recovery-pstore.txt)

Pause further hardware rotation attempts. The local kernel source provides
`dpu_plane_set_scanout` for the programmed layout and
`dpu_plane_prepare_fb` / `dpu_plane_cleanup_fb` for the framebuffer
transition. Review how these can be correlated with MSM GEM mapping and
unmapping events before designing another instrumented trial.
