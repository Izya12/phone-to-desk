# GM1901 DSI rotation — source review and OnePlus 7 Pro comparison

Reviewed 2026-11-24 after the [instrumented 90° rotation failure](../evidence/2026-11-24-dsi-rotation-90.md).
The capture shows a DSI-only XFCE profile change, display SMMU translation
faults and loss of both displays and SSH. The first visible SMMU messages
follow Apply on the host by about 345 ms. The failing plane and buffer are
still unknown. This review used source and host artifacts.

## What the OnePlus 7 Pro port demonstrates

**UPSTREAM (guacamole / SM8150):** the reference port reports auto-rotation on
a Samsung 1440×3120 command-mode DSC panel in Phosh/Phoc. It verified the
result after a clean boot, with Adreno 640 rendering available. Its sensor path
is LSM6DSM → SLPI/SSC → FastRPC and `hexagonrpcd` → `iio-sensor-proxy` →
`net.hadess.SensorProxy` → Phosh. The porting plan records its DP Alt Mode
path as pending. [Reference README](https://github.com/TheDankMan94/oneplus7pro-postmarketos/blob/621a307d16a7a20987b31bf2e70273df23019635/README.md#hardware-support-status) ·
[Sensor bring-up](https://github.com/TheDankMan94/oneplus7pro-postmarketos/blob/621a307d16a7a20987b31bf2e70273df23019635/docs/PLAN.md#sensors) ·
[Display and USB scope](https://github.com/TheDankMan94/oneplus7pro-postmarketos/blob/621a307d16a7a20987b31bf2e70273df23019635/docs/PLAN.md#ufs-storage-rootfs--usb-gadget-networking)

| Reference | Comparison with GM1901 |
|---|---|
| Package at `621a307d…`: `6.17.0-r27`, base tag `v6.17.0-sm8150`. | M2 is `7.0.0-sm8150-panel #5`, source base `8e126dbc…`. The inspected 6.17 and M2 code uses the same main sequence in `msm_atomic_commit_tail`, framebuffer prepare/cleanup and DPU wait-for-flush. A downgrade has no demonstrated fix from those functions. |
| `0004` adds the guacamole DTS/panel and two-slice DSC packet handling in the DSI host. | The files changed by this patch omit DPU plane, GEM VM and SMMU code. Its panel parameters describe the Pro panel. |
| `0017` directs sensor-domain FastRPC messages into a reserved pool. The userspace patch delays SensorProxy's D-Bus publication until sensors are open. | These are leads for sensor bring-up. The M2 DTB contains SLPI `remoteproc@2400000` with `status=disabled`. An SDSP FastRPC child is described without the reference port's shared pool or VMID wiring. M2 has FastRPC and Q6V5 PAS as modules. |
| Mount-matrix rule aligns the Pro IMU with its screen. | Verify the GM1901 IMU identity, board firmware/config, reserved-memory extents and orientation axis mapping before using any Pro setting. |

[Kernel recipe](https://github.com/TheDankMan94/oneplus7pro-postmarketos/blob/621a307d16a7a20987b31bf2e70273df23019635/device/testing/linux-postmarketos-qcom-sm8150/APKBUILD) ·
[Panel patch 0004](https://github.com/TheDankMan94/oneplus7pro-postmarketos/blob/621a307d16a7a20987b31bf2e70273df23019635/device/testing/linux-postmarketos-qcom-sm8150/0004-drm-msm-enable-native-guacamole-dsc-panel.patch) ·
[FastRPC patch 0017](https://github.com/TheDankMan94/oneplus7pro-postmarketos/blob/621a307d16a7a20987b31bf2e70273df23019635/device/testing/linux-postmarketos-qcom-sm8150/0017-misc-fastrpc-allocate-sensors-messages-from-the-reserved-pool.patch) ·
[Mount matrix](https://github.com/TheDankMan94/oneplus7pro-postmarketos/blob/621a307d16a7a20987b31bf2e70273df23019635/device/testing/device-oneplus-guacamole/61-guacamole-accel-mount-matrix.rules) ·
[6.17 commit path](https://gitlab.com/sm8150-mainline/linux/-/blob/v6.17.0-sm8150/drivers/gpu/drm/msm/msm_atomic.c) ·
[6.17 framebuffer lifetime](https://gitlab.com/sm8150-mainline/linux/-/blob/v6.17.0-sm8150/drivers/gpu/drm/msm/msm_fb.c) ·
[6.17 DPU wait](https://gitlab.com/sm8150-mainline/linux/-/blob/v6.17.0-sm8150/drivers/gpu/drm/msm/disp/dpu1/dpu_kms.c)

## M2 scanout and lifetime

**OBSERVED (source).** The local MSM atomic, framebuffer, GEM, IOMMU and
DPU files examined match the relevant Git blobs from base
`8e126dbc4044ef2cec3ebe5754ddb05faa554af6`. The M2 `System.map` has the
tracepoints listed below. X.Org 21.1.26 source was inspected from its release
archive, with the archive SHA-256 matching the release announcement. This is
source-level analysis. No live framebuffer or plane trace survived the fault.
[X.Org release source](https://xorg.freedesktop.org/archive/individual/xserver/xorg-server-21.1.26.tar.xz) ·
[Release checksum](https://www.mail-archive.com/xorg-announce@lists.x.org/msg01969.html)

1. Xorg modesetting calls `xf86CrtcRotate`. Its rotation shadow path
   allocates a separate BO and registers `rotate_fb_id`. The CRTC code
   selects that framebuffer when present. Shadow destruction removes its
   FB ID and destroys the BO. See the release's `drmmode_display.c` at
   lines 649, 1577 and 1934–2046. The M2 SM8150 catalogue's SSPP features
   omit `DPU_SSPP_INLINE_ROTATION`, making the Xorg shadow-buffer path the
   relevant candidate for 90°.
2. [DPU plane prepare](../../build/kernel-src/drivers/gpu/drm/msm/disp/dpu1/dpu_plane.c)
   pins the new framebuffer through
   [`msm_framebuffer_prepare`](../../build/kernel-src/drivers/gpu/drm/msm/msm_fb.c).
   The display uses the `mdp_kms` VM. GEM maps BO backing pages into it.
   For a linear framebuffer, `dpu_format_populate_addrs` uses the cached
   IOVA plus framebuffer offset before `setup_sourceaddress` programs
   the SSPP. The scanout tracepoint reports the SSPP and layout ranges.
3. The synchronous [MSM commit tail](../../build/kernel-src/drivers/gpu/drm/msm/msm_atomic.c)
   flushes and waits before cleaning old planes. Connector changes and
   modesets take the synchronous path. The command-mode wait can select
   CTL_START or transfer completion. A skipped wait or an error
   logged by [DPU wait-for-flush](../../build/kernel-src/drivers/gpu/drm/msm/disp/dpu1/dpu_kms.c)
   has no return value to stop the caller's cleanup. The captured logs
   lack the required commit/IRQ trace to establish that this happened.
4. On final framebuffer cleanup the cached IOVAs are cleared, then
   `msm_gem_unpin_iova` and `msm_gem_vma_put` run. For the KMS VM,
   unpin changes the pin count. Actual teardown can follow the last
   VMA reference, eviction or object teardown. A cleanup or unpin event
   therefore needs an observed unmap before it can explain the SMMU fault.
   [GEM lifetime](../../build/kernel-src/drivers/gpu/drm/msm/msm_gem.c) ·
   [VM map/unmap](../../build/kernel-src/drivers/gpu/drm/msm/msm_gem_vma.c)

## Evidence needed to choose a fix

| Candidate | Evidence that would distinguish it |
|---|---|
| Stale scanout after old BO unmap | The affected SSPP or old scanout range covers the fault IOVA. An unmap for that range precedes the fault while the old scanout is still in use or before the expected completion. |
| New shadow BO address or geometry | Newly programmed scanout disagrees with the verified map interval, offset, pitch or geometry. The fault can be associated with that new plane. |
| Mapping exists through the fault | A complete trace shows the correct display VM mapping still present. Check the actual context bank and translation state, and whether hardware latched the intended address. |

Use a short dedicated trace instance and a host stream aligned with kernel
uptime. Verify event names and fields against the running build before
activating anything. Use only named events, and first validate the capture
during unchanged display operation.

| Evidence | M2 instrumentation verified offline |
|---|---|
| Commit order | `drm_msm_atomic:msm_atomic_commit_tail_start`, `msm_atomic_flush_commit`, `msm_atomic_wait_flush_start`, `msm_atomic_wait_flush_finish`, `msm_atomic_commit_tail_finish` |
| Display pipe and latch | `dpu:dpu_plane_set_scanout`, `dpu_plane_disable`, `dpu_enc_irq_wait_success`, `dpu_enc_wait_event_timeout` |
| IOVA interval and faults | `iommu:map` and `iommu:unmap` plus ordinary kernel messages for SMMU faults. The generic map/unmap events carry no domain field. Correlate ranges with the DPU layout, and treat ambiguous interval overlaps or missing trace history as unresolved. |

Keep `iommu:io_page_fault` out of the event set. The local ARM SMMU path
passes a null device to the generic reporting callback, while the event
formatters expect a device. A blanket IOMMU enable would change the
failure under study. [SMMU handler](../../build/kernel-src/drivers/iommu/arm/arm-smmu/arm-smmu.c) ·
[IOMMU trace definitions](../../build/kernel-src/include/trace/events/iommu.h)

The previous Wi-Fi capture stopped when the fault took down the session,
and pstore was empty after the reset. A later experiment needs a verified
new capture path and separate owner authorization. Treat an unobserved
unmap during an incomplete trace as missing evidence.

The Pro result provides a second software path to evaluate on GM1901.
Test a manual output transform in a separate Wayland session on the same
kernel and dock, with userspace as the only experimental change, once the
capture and recovery path are ready. Sensor discovery and mount-matrix
verification are a separate bench task. A working sensor stream alone
cannot close the DSI rotation fault.
[Wayland trial and instrumentation preflight](wayland-rotation-trial.md)

## Unrotated XFCE Extend failure

**FAILED (GM1901, 11:37Z):** applying Extend in XFCE made both panels
flicker. The same M2 boot remained reachable over Wi-Fi. Xorg still
reported both CRTCs active at rotation 0, with the LG at 2560×1080
74.991 Hz and the phone at 1080×2340 60 Hz. The kernel recorded display
SMMU translation faults on both of the same stream IDs, followed by DSI
command-mode encoder frame-completion timeouts.
[Journal and kernel evidence](../bringup-journal.md#2026-11-24-1637-local-1137z--xfce-extend-caused-flicker-on-both-displays)

**INFERRED:** the signature can occur during an XFCE layout modeset with
normal rotation. Investigate the shared MSM/DPU commit, scanout and mapping
lifetime path alongside the shadow-buffer path for the original case.
The second capture lacks pre/post atomic state and IOVA lifecycle events,
so the exact failing plane and mapping remain open. Establish a stable
single-panel control, then validate the trace on a normal frame update
before any separately authorized dual-output comparison.
