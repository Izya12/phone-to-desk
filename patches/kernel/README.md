# Kernel patch series — GM1901 subsystem bring-up (Linux 7.0.0-sm8150)

Apply order: [`series`](series). Apply tool:
`python tools/bringup/apply_kernel_patches.py --target <tree>` (uses
`patch -p1 --batch --forward`, retries with fuzz, records a JSON apply log), or
the full build wrapper `powershell -File tools/bringup/build-kernel.ps1 -Reset`.

State (2026-11-25): **23/23 patches apply cleanly in order to the pristine
7.0.0 tree**; the patched tree builds `Image.gz`, `System.map` and the module
tree offline (see `docs/bringup/offline-subsystems-2026-11-25.md`).

| Directory | Patches | Provenance | Notes |
|---|---|---|---|
| `audio/` | 2 | `guacamole_nura` 0007 + the `dai_init` hunk of 0008 | new `SND_SOC_TFA9874`; every SLIMbus link mapped |
| `sensors/` | 1 | `guacamole_nura` 0017 / `hotdog` 0148 | FastRPC sensor-PD message buffers from the reserved pool |
| `modem/` | 2 | `nura` 0015 + own analysis | bounded `gsi_trans_commit_wait`; IPA v4.1 AP_MODEM_TX mapping (RFC, droppable) |
| `camera/` | 18 | `nura` 0025–0046 + own | CAMSS SM8150/C-PHY/camnoc, IMX586/IMX471, LC898217XC, CCI binding, 7.0 API fixup (`0018`) |

Patches **not** shipped because 7.0.0 already contains them: Nura IPA
0013/0014/0016 (`ipa_data-v4.1.c`, `ipa_reg-v4.1.c`), S5K3M5 and the DRM GEM fix,
IMX481/telephoto/pop-up support (no such hardware on guacamoleb). Each
per-directory `README.md` records the dry-run/rejection evidence.

Rules: LF endings, no proprietary blobs, no change to bootloader/slot/code;
hardware validation is gated by `docs/modem|audio|sensors|cameras/hardware-plan.md`.
