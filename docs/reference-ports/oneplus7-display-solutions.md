# Reference ports: how the internal display problem was solved (2026-11-22)

Question: check the two public OnePlus 7-series postmarketOS repositories and
compare their approach to our GM1901 (`guacamoleb`, OnePlus 7).

Sources:
- <https://github.com/regueiroangel/oneplus7-postmarketos> (OnePlus 7, our port)
- <https://github.com/TheDankMan94/oneplus7pro-postmarketos> (OnePlus 7 Pro)

Reference files downloaded for offline comparison: `artifacts/reference-ports/`.

## 1. regueiroangel/oneplus7-postmarketos — display NOT solved

* README status table: **"Display, touch, audio, modem data, BT — Not tested /
  not configured"**. The repository is explicitly a **headless 24/7 server**
  bring-up.
* The board DTS patch (`patches/0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch`)
  is the same simple-framebuffer approach we currently boot with:
  * `aliases { display0 = &framebuffer0; }`, `chosen/stdout-path = "display0"`;
  * `framebuffer@9C000000` with `compatible = "simple-framebuffer"`, 1080x2340,
    `a8r8g8b8`, reserved-memory `fb_mem`;
  * comment in the patch: *"Touchscreen is left disabled (headless bring-up)"*.
* No MDSS/DSI/panel/DRM code, no display kernel patch, no display packages.
  A repository-wide search for `mdss` / `panel` / `drm` / `display` code returns
  no display implementation (only the simplefb node above).
* **Conclusion:** this repo confirms the same baseline we have and does **not**
  solve visible output on the built-in screen.

## 2. TheDankMan94/oneplus7pro-postmarketos — display SOLVED (OnePlus 7 Pro, different panel)

Status table: **Display (DRM/KMS): working**, "panel-samsung-oneplus-dsc + MSM
DPU/DSI", 3120x1440 @ 90 Hz command-mode DSC.

The solution is kernel patch
`device/testing/linux-postmarketos-qcom-sm8150/0004-drm-msm-enable-native-guacamole-dsc-panel.patch`
(22.9 kB) plus kernel configuration and DTS changes:

1. **Root cause documented** (matches our observation exactly):
   * command-mode panels have their own GRAM;
   * they only update when the host DPU/DSI fires MIPI DCS write triggers;
   * once ABL hands off, refreshes stop;
   * writes to `/dev/fb0` update host RAM only — the panel keeps the frozen
     boot frame. Their docs: *"writing to `/dev/fb0` updates host RAM at
     0x9c000000, but without active DPU refresh pulses, the physical panel's
     GRAM remains unchanged — frozen displaying the boot penguins."*
2. **DTS changes** (in `arch/arm64/boot/dts/qcom/sm8150-oneplus-guacamole.dts`):
   * removed the `simple-framebuffer` `chosen` node and its reserved-memory
     `fb_mem` (the "bootloader framebuffer hack");
   * added a fixed `panel_avdd_1p8` regulator on **TLMM GPIO130**;
   * added pinctrl for panel AVDD (GPIO130) and TE (GPIO8, `mdp_vsync`);
   * enabled `&mdss`, `&mdss_mdp`, `&mdss_dsi0`, `&mdss_dsi0_phy`;
   * bound `mdss_dsi0` to `vreg_l3c_1p2`, DSI PHY to `vreg_l5a_0p875`;
   * added `panel@0` under `&mdss_dsi0`:
     `compatible = "samsung,oneplus-dsc"`, `vddio-supply = <&vreg_l14a_1p8>`,
     `avdd-supply = <&panel_avdd_1p8>`, `reset-gpios = <&tlmm 6 ACTIVE_LOW>`,
     `pinctrl-0 = <&panel_te_default>`, port endpoint to `mdss_dsi0_out`;
   * `&mdss_dsi0_out { data-lanes = <0 1 2 3>; ... }`.
3. **Kernel driver patch**:
   * new panel driver `drivers/gpu/drm/panel/panel-samsung-oneplus-dsc.c`
     (generated with `linux-mdss-dsi-panel-driver-generator` from the vendor
     DT), with DCS command-mode init, DSC PPS programming, DCS backlight, reset
     sequence and 60/90 Hz modes;
   * Kconfig/Makefile entries; `CONFIG_DRM_PANEL_SAMSUNG_ONEPLUS_DSC=y`;
   * MSM DSI host fix for **2 DSC slices per packet**: adds
     `dsc_slice_per_pkt` to `struct drm_dsc_config` and corrects
     `bytes_per_pkt`, `pkt_per_line`, `wc` computations in `dsi_host.c`.
4. **Kernel config**: `CONFIG_DRM_MSM=y`, `CONFIG_DRM_MSM_DPU=y`,
   `CONFIG_DRM_MSM_DSI=y`, `CONFIG_DRM_MSM_DSI_7NM_PHY=y`,
   `CONFIG_DRM_PANEL_SAMSUNG_ONEPLUS_DSC=y`.

Their repo also documents the same UFS HS-G3 and Wi-Fi/BT fixes we already use,
so the remaining delta is the display stack.

## 3. What this means for our OnePlus 7 (guacamoleb, S6E3FC2X01 1080x2340)

The OnePlus 7 is **not** the 7 Pro: different panel (1080x2340 vs 1440x3120,
no DSC on ours) and different supply rails. We cannot reuse their driver or
timings, but their method applies directly.

Our Android reference (archived `stock-dtbo1.txt`, fragment@34/35) describes:

| Property | OnePlus 7 (guacamoleb) |
|---|---|
| panel | Samsung S6E3FC2X01, `dsi_cmd_mode`, 1080x2340 @ 60 Hz, 24 bpp, burst mode, DCS backlight (max 1023) |
| reset | TLMM GPIO 6 |
| TE | TLMM GPIO 8 (`mdp_vsync`) |
| POC/AVDD | TLMM GPIO 130 (`qcom,platform-poc-gpio`) |
| supplies | `vddio` 1.8 V + `lab` / `ibb` 4.6–6.0 V (PM8150L AMOLED block: `qcom,pm8150l@5/qcom,amoled/ibb@dc00` in the stock DTBO) |
| DSI | 4 lanes, `mdss_dsi0`, 7 nm PHY |
| DSC | none in the OnePlus 7 panel node (unlike 7 Pro) |

Upstream mainline has `panel-samsung-s6e3fc2x01.c`, but code search shows it is
used only by **OnePlus 6T (`sdm845-oneplus-fajita`)**: compatible
`samsung,s6e3fc2x01-ams641rw`, supplies `vddio`/`vci`/`poc`, reset GPIO6, TE
GPIO10, **video-burst** mode. The panel IC is the same family (1080x2340), but
the board wiring, supply model and DSI mode differ from our Android reference;
it is at best a candidate to test, not a drop-in solution.

**Recommended adaptation (not authorised yet):**

1. Generate a guacamoleb panel driver from our archived vendor DTBO with
   `linux-mdss-dsi-panel-driver-generator` (same tool as the reference port),
   or adapt the upstream `s6e3fc2x01` driver if its init sequence matches our
   vendor panel node; command-mode DCS path + DCS backlight are required.
2. Add DT nodes on top of the verified Stage A baseline:
   * enable `mdss`, `mdss_mdp`, `dsi@ae94000`, `phy@ae94400`;
   * panel node under DSI0: reset GPIO6, TE GPIO8, POC/AVDD fixed regulator on
     GPIO130, `vddio` = `vreg_l14a_1p8`, `lab`/`ibb` from the PM8150L AMOLED
     block (need mainline regulator support/DT nodes for that block), 4 data
     lanes, port endpoint to `mdss_dsi0_out`;
   * remove or disable the `simple-framebuffer` chosen node so DRM owns the
     display (keep a fallback only if needed for early boot).
3. Kernel config: enable the panel driver symbol; no DSC slice patch is needed
   for the non-DSC OnePlus 7 panel, but command-mode DPU updates are required.
4. Offline build + FDT diff + image hashes first; then a separate authorised
   boot test. Stage A (`3b55051b…`) remains the rollback baseline.
5. DP work: enabling MDSS/DPU is shared with the USB-C DisplayPort path and
   therefore benefits Phase 4, but DP still needs its own controller/PHY/
   alt-mode/FSA4480 work (the reference repo also lists DP alt mode as not done).

## 4. Verified references

* `regueiroangel` README + DTS patch (simplefb, headless, touch disabled) —
  display not solved.
* `TheDankMan94` patch `0004-drm-msm-enable-native-guacamole-dsc-panel.patch`,
  kernel config, `dts/sm8150-oneplus-guacamole-working.dts`,
  `docs/BRINGUP_GUIDE.md` § "Display: SimpleFB vs Command-Mode DSC", `docs/PLAN.md`
  display section — display solved on OnePlus 7 Pro.
* Mainline `panel-samsung-s6e3fc2x01.c` + binding + `sdm845-oneplus-common.dtsi`
  — same panel IC, OnePlus 6T wiring, not guacamoleb.
