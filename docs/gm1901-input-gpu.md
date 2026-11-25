# GM1901 volume keys, touchscreen and Adreno 640

The candidates start from the postmarketOS M2 boot image used on the
GM1901. Each changes one subsystem. Hardware results are pending.

| Candidate | Implementation | Offline result |
| --- | --- | --- |
| Volume keys | PM8150 GPIO6 and GPIO7, active low, 15 ms debounce, Linux keycodes 115 and 114 | **PASS on hardware 2026-11-25** via temporary boot: 24 press/release pairs, balanced, 43 s idle with zero events. [Result](evidence/2026-11-25-volume-keys-result.md) |
| Touchscreen | Synaptics S3706B at I²C17 address `0x20`. GPIO122 level-low IRQ, GPIO54 reset, PM8150 L17 at 3.008 V, GPIO119 1.8 V enable. RMI4 I²C with F12 multi-touch | **PASS on hardware 2026-11-25**: RMI4 binds (`product: S3706B, fw id 2941235`), `event1` reports `PROP=2` direct multi-touch, X 0–1079 / Y 22–2339, five slots. The earlier "no bus" was a disabled GPI DMA controller, not the panel. [Result](evidence/2026-11-25-touchscreen-s3706-result.md) |
| GPU | Enable the existing Adreno 640 and GMU nodes. Use the signed ZAP from the GM1901 OTA | **Acceleration works on hardware 2026-11-25**: GMU firmware v2.0.261 loaded from the initramfs, glamor on Freedreno `FD640` (OpenGL 4.6) under Xorg, then sway/wlroots on the same renderer. Wayland is now the default session. **Stability open**: GPU translation faults persist under both compositors (19/2 Xorg vs 13/6 sway over comparable windows). [Wayland result](evidence/2026-11-25-wayland-sway-result.md) · [GPU result](evidence/2026-11-25-gpu-adreno640-result.md) |

The [OnePlus 7 Pro reference](https://github.com/TheDankMan94/oneplus7pro-postmarketos/tree/621a307d16a7a20987b31bf2e70273df23019635)
reports Adreno 640 acceleration and volume key events. The GM1901 key wiring
comes from the downstream SM8150 MTP base and the 18857 OEM DTSI. The
[GM1901 OEM DTBO analysis](evidence/2026-11-24-hardware-stage1.md#touchscreen-identity-from-the-local-oem-dt)
identifies S3706 and its board wiring. The Pro uses Samsung S6SY761 at
`0x48`. RMI4 function discovery, coordinate ranges and the 10 ms reset
hold / 100 ms startup wait are hypotheses for the GM1901 hardware trial.

## Artifacts and prerequisites

- [Candidate generator](../tools/hardware/build_candidates.py) generates the
  three DTBs and wraps the volume and GPU DTBs with the pinned M2 kernel.
  An independent DTB comparison found only the intended node and property
  changes. The boot verifier confirmed the expected kernel, DTB, Stage A
  ramdisk and Android v0 boot header integrity.
- [Volume boot image](../build/hardware-gm1901/boot-m2-volume.img), SHA-256
  `0c4e4f2f5908afd2344438811a35154c75d818d96a85b61162dcb3dc51d65edf`.
  Validated on hardware 2026-11-25:
  [result](evidence/2026-11-25-volume-keys-result.md).
- [GPU boot image](../build/hardware-gm1901/boot-m2-gpu.img), SHA-256
  `cdcd87e6e78cc0d80daa39e0979f05f6e510a7fa1ac34219c9f33b8e43339c00`.
- [GPU RAM-only image with firmware inside the initramfs](../build/hardware-gm1901/boot-m2-gpu-fw.img),
  25 829 376 B, SHA-256
  `3fa2903b2dc5c8617338f09d65af5ae181cf80951791a4f202af11e919cf70d7`.
  The built-in `msm` driver probes before userspace, so the six Adreno files
  are appended as a second newc cpio archive inside the zstd initramfs; the
  installed rootfs is not written. Kernel (`1ab5a8e1…`) and GPU DTB
  (`9ae8cd5b…`) are unchanged from the verified candidate.
  The [firmware manifest](../build/hardware-gm1901/firmware/SHA256SUMS) lists
  the six files dumped from `/firmware` in the vendor partition of
  `lineage-24.0-20261115-nightly-guacamoleb-signed.zip` (OTA SHA-256
  `f746438e9d6b68c86ba19b9dbe2445ecc0fc47faafc3b3a7a490b48a2971a782`).
  Stage them under `/lib/firmware` at matching relative paths before the
  GPU test, preserving any package-owned versions until their digests and
  compatibility are reviewed. The relocatable MDT segment spans 4 KiB
  and fits the existing 8 KiB M2 reserved region at `0x98b15000`.
  OpenGL validation requires the Mesa Freedreno driver in the rootfs.
- [Touch DTB](../build/hardware-gm1901/m2-touch.dtb), SHA-256
  `3eef341d6dd3bd5ac2df7d8fb375b27f0316740812d5467d62f0e72a071282b1`.
  The [build recipe](../tools/hardware/build_touch_kernel.sh) and
  [reset patch](../tools/hardware/rmi-i2c-reset.patch) are ready. Build the
  new release `7.0.0-sm8150-panel-touch` with its matching modules, run
  depmod on the staged module tree, then pass `--touch-kernel` to the
  generator. Stage that release's modules on the intended rootfs before
  the trial. The reset GPIO is optional in the RMI4 I²C driver. When
  defined, it is asserted before rail disable and released after rail
  stabilization. The driver invalidates its cached RMI register page
  after hardware reset.

## Physical acceptance

Start with a stable internal display, the dock disconnected, verified
serial `37d5a1f7`, slot A, fresh battery and verified M2 recovery image
`f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95`.
Follow the [M2 owner gates](m2-deployment-runbook.md) for recovery and
operation-specific authorization. Request one temporary boot per feature.

1. Volume. **PASS, 2026-11-25** — temporary boot of the volume candidate;
   evdev capture shows 15/15 `KEY_VOLUMEDOWN` and 9/9 `KEY_VOLUMEUP`
   press/release pairs, zero unbalanced events, and 43 s of idle silence.
   Audio mixer integration is a separate desktop check.
   [Result](evidence/2026-11-25-volume-keys-result.md)
2. Touch. **PASS, 2026-11-25** — RMI4 binds the Synaptics S3706B, `event1`
   reports `INPUT_PROP_DIRECT` multi-touch, and a 45 s capture shows 36
   `BTN_TOUCH` presses, 117 contacts, slots 0–4 and X 0–1079 / Y 22–2339 on the
   1080×2340 panel. The blocker was a disabled GPI DMA controller
   (`qcom,sm8150-gpi-dma`), not the panel. Raw-range orientation and libinput
   pointer integration remain un-tuned. [Result](evidence/2026-11-25-touchscreen-s3706-result.md)
3. GPU. **PARTIAL, 2026-11-25** — the driver binds, GMU firmware v2.0.261 loads
   from the initramfs, and Xorg runs glamor on `FD640` (OpenGL 4.6), so
   acceleration is real; but one GPU translation fault triggered a hangcheck
   recovery and ended the Xorg session after about 3.5 minutes. `glxinfo` is
   absent from the rootfs, so the renderer was read from `Xorg.0.log`. Open
   follow-ups: the GPU node has dummy `vdd`/`vddcx` regulators and gcc/gpucc
   report `sync_state() pending due to 2c6a000.gmu`. DisplayPort reached
   `connected/enabled` but the dock reported an empty EDID (fallback modes
   only), and Vulkan tools are absent.
   [Result](evidence/2026-11-25-gpu-adreno640-result.md)

The installed slot-A M2 image is the return path after a RAM-only test.
Persistent installation requires a separate owner decision.
