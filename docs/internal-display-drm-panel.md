# Internal display bring-up: DRM/DSI panel candidate (offline preparation)

Status (2026-11-22 09:16 local): **COMPLETE for the internal-display milestone — Candidate B (`1fa6dabb…`) is FLASHED in `boot_a` and running; internal panel, Wi-Fi, Bluetooth keyboard/mouse and owner local login verified. Only the expected one-time BTF-mismatch warning remains. The durable follow-up, a matched `7.0.0-sm8150-panel` kernel + complete module set with the BTF workaround removed, is being built offline (`tools/kernel-matched/`, output `build/matched/`). Current full state: `docs/SESSION_HANDOFF.md`; history: the journal tail.**
Every device write (boot partition flash, reboot) still needs explicit owner
authorization. Stage A remains the rollback baseline.

## 1. Why this approach

The fbdev test failed because the OnePlus 7 panel is a **command-mode**
Samsung S6E3FC2X01 AMOLED: after the bootloader hands off, nothing drives the
panel's GRAM, so `simplefb` writes to host RAM but the screen shows a frozen
frame. The reference OnePlus 7 Pro port solved exactly this by replacing
simplefb with the native MSM DPU/DSI stack + a generated panel driver
(`TheDankMan94/oneplus7pro-postmarketos`, patch
`0004-drm-msm-enable-native-guacamole-dsc-panel.patch`). Our port
(`regueiroangel/oneplus7-postmarketos`) is headless and does not implement it.

Detailed comparison: `docs/reference-ports/oneplus7-display-solutions.md`.

## 2. Components built

| Component | Value |
|---|---|
| Kernel source | `https://gitlab.nura.eco/soc/qualcomm-sm8150/linux` tag `v7.0.0-sm8150` (commit `8e126dbc4044`) |
| Kernel config | exact installed config (`config.gz`, 7.0.0-sm8150) + `CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01_GUACAMOLEB=y`; `CONFIG_LOCALVERSION_AUTO` disabled only to keep the release string `7.0.0-sm8150` |
| Compiler | Debian clang 19.1.7 / LLD 19.1.7 (installed kernel was built with Alpine clang 23.1.5; same source/config, no module ABI involved) |
| Panel driver | generated from the archived vendor DTBO with `linux-mdss-dsi-panel-driver-generator`, then adapted: command-mode DSI flags (no `MIPI_DSI_MODE_VIDEO*`), `vddio` + `poc` supplies, unique compatible `oneplus,guacamoleb-panel` |
| DTB | libfdt edit of the verified Stage A DTB (hash `e23b31e0…`), no phandle renumbering |
| Boot image | Stage A legacy-v0 header + new `Image.gz` + new DTB; initramfs and cmdline byte-identical |

### DTB changes (`tools/internal-display/build_panel_dtb.py`)

* enable `display-subsystem@ae00000`, `display-controller@ae01000` (DPU),
  `dsi@ae94000`, `phy@ae94400`;
* bind DSI0 `vdda-supply` to PM8150L LDO3 (`vreg_l3c_1p2`), DSI PHY
  `vdds-supply` to PM8150 LDO5 (`vreg_l5a_0p875`);
* add fixed POC/AVDD regulator `panel-poc-1p8` on TLMM GPIO130 (1.8 V model,
  active high);
* add `panel@0` under DSI0: compatible `oneplus,guacamoleb-panel`,
  `vddio-supply` = PM8150 LDO14 (`vreg_l14a_1p8`), `poc-supply`, reset GPIO6
  active low, port/endpoint linked to DSI0 output, 4 data lanes;
* leave DisplayPort and every other node untouched.

### Panel driver source

`artifacts/internal-display/panel/panel-oneplus-guacamoleb.c`

Adaptations relative to the generator output:

* `dsi->mode_flags = MIPI_DSI_MODE_LPM | MIPI_DSI_MODE_NO_EOT_PACKET |
  MIPI_DSI_CLOCK_NON_CONTINUOUS;` — **no** `MIPI_DSI_MODE_VIDEO_BURST`
  (the generator emitted it wrongly for this command-mode panel; with a video
  flag the MSM DSI host configures the video path and the panel receives no
  DCS updates);
* supplies `vddio` + `poc` instead of the vendor `vddio/lab/ibb`, matching the
  fixed POC regulator on GPIO130 (same pattern as the working 7 Pro port);
* `drm_panel_add()` / `drm_panel_remove()` for the 7.0 API (no
  `devm_drm_panel_add` in this kernel);
* backlight: DCS `set_display_brightness_large`, max 1023 (matches the vendor
  panel `bl-max-level = 0x3ff`).

## 3. Known risks / assumptions

1. **Lab/IBB rails are not modeled.** The vendor panel supply list references
   `vddio` + `lab` + `ibb` from the PM8150L AMOLED block. Mainline has no
   `qcom,qpnp-amoled-regulator` driver for that block. The working 7 Pro port
   also models only vddio + a fixed AVDD enable on GPIO130, relying on the
   bootloader leaving the AMOLED rails enabled. This candidate makes the same
   assumption. If the panel stays dark while DSI/MDSS probe successfully, the
   next offline step is to port/enable a PM8150L AMOLED (LAB/IBB) regulator
   driver, not to repeat the same boot blindly.
2. **POC modeled as 1.8 V fixed rail.** Vendor `qcom,platform-poc-gpio` is
   GPIO130; the 7 Pro reference uses the same GPIO as a 1.8 V AVDD enable.
3. **Late probe ordering is avoided** by building the panel driver into the
   kernel (not as a module), so the panel is present before the MSM component
   master binds.
4. `simple-framebuffer`/`chosen` remains in the DTB as an early-console
   fallback. DRM MSM owns the display once it probes; if the DRM aperture
   takeover conflicts, a later DTB revision can remove it. This is one
   variable, not changed now.
5. Kernel version/source identical to the installed kernel; only the panel
   driver symbol and the DTB differ. No module ABI dependency.
6. The bootloader still passes its vendor cmdline (`msm_drm.dsi_display0=…`,
   `panel_type=normal`); mainline ignores these.

## 4. Verification already done offline

* kernel source tag verified; `.config` from the running device;
* `make olddefconfig`, `make modules_prepare`, full `Image.gz` build;
* DTB generated by libfdt from the exact Stage A DTB; hash recorded;
* boot image built from the exact Stage A image; builder asserts:
  header magic/version, page size, no second stage, cmdline/extra_cmdline
  byte-identical, initramfs byte-identical, new kernel/DTB embedded, legacy
  AOSP id recomputed, exact size arithmetic;
* panel driver compiled; `_dev_err` etc. are exported; module fallback also
  builds with vermagic `7.0.0-sm8150 SMP preempt mod_unload aarch64`.

## 5. Hardware test plan (needs separate owner authorization)

Preconditions: battery ≥ 30 % and charging reported, SSH up, owner at the
device, USB/fastboot available. **Slot A only; slot B never touched.**

1. Owner reviews hashes and authorizes the flash in a separate terminal.
2. `fastboot flash boot_a` candidate image (exact path/hash below).
3. Reboot (separate authorization), watch the screen and SSH.
4. Read-only checks:
   * `dmesg | grep -iE 'msm|dsi|drm|panel|guacamoleb|backlight'`
   * `ls -l /dev/dri /sys/class/drm /sys/class/backlight`
   * `cat /sys/kernel/debug/dri/0/summary` (if debugfs mounted)
   * check the panel shows the DRM console and, if successful, start the Xorg
     modesetting test on VT7 (no display manager, no autostart):
     `sudo xinit /usr/bin/xterm -- :7 vt7 -nolisten tcp`
5. Success criterion: `/dev/dri/card0` exists, MSM/DSI probes without fatal
   errors, and the physical screen visibly updates (console and/or Xorg).
6. Failure/rollback: re-flash the verified Stage A image
   `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0`
   (`ufs-production-stageA.img`) to `boot_a`, reboot (separate authorization),
   verify SSH and boot id. No slot switch, no slot-B write.

## 6. Authorization gates

Nothing in this document has been executed on the device. Flashing `boot_a`
and rebooting are separate owner-authorized hardware operations; the boot
image hash, rollback image hash and fresh battery reading must be shown before
each.

## 7. Artifacts

`artifacts/internal-display/panel/`:

* `boot-panel.img` — candidate boot image (new kernel + panel DTB);
* `sm8150-oneplus-guacamoleb-panel.dtb`;
* `panel-oneplus-guacamoleb.c` — built-in driver source;
* `panel-oneplus-guacamoleb.ko` — module fallback (not needed for primary
  candidate);
* `Makefile.module` — external-module Makefile for the fallback;
* `SHA256SUMS`.

Candidate hashes are filled by the build and recorded in `README.md` /
`SHA256SUMS` in that directory.

## 8. Built candidate (2026-11-22)

Primary (panel driver built into the kernel):

* boot image `artifacts/internal-display/panel/boot-panel.img` —
  `2139e5064bafe5e4fa9b6a7c8bff9ca0ee5cdeb412263454c0bdd4da4e254ebc`
  (27 590 656 B);
* `Image.gz` — `c753eeade47bacb613db8a32462e0a9ed44be18ff86a17f0a96db75c24fe80e2`
  (17 018 678 B, release `7.0.0-sm8150`);
* DTB — `cddb43da69b446a4f7469efaca7674f8bcbbccb6f43ec16a26c765ad9e1aeba1`
  (99 882 B);
* the kernel was built with `CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01_GUACAMOLEB=y`;
  `vmlinux` contains the driver strings and the compatible
  `oneplus,guacamoleb-panel`;
* boot image verification passed: Stage A legacy-v0 header, cmdline and
  initramfs byte-identical, new kernel + DTB embedded, legacy AOSP id
  recomputed, exact size arithmetic.

Fallback (Stage A kernel + panel DTB only, panel driver as a module):

* `artifacts/internal-display/panel/boot-panel-module.img` —
  `cbad9c375ce57316fe842145188563c06c5f44069824922f83a8b9cf15885a71`;
* `panel-oneplus-guacamoleb.ko` —
  `34eb80c51e8bda3e08940ba67b2d380e95d8dd44120be20d5cb21dc9e43ade65`
  with vermagic `7.0.0-sm8150 SMP preempt mod_unload aarch64`.

**Candidate B was flashed to `boot_a` and booted (PASSED 2026-11-22 08:57
local).** See the journal tail and `docs/SESSION_HANDOFF.md` for the current
state; the next gate is the minimal Xorg test (owner-authorized 2026-11-22
09:20 local).
