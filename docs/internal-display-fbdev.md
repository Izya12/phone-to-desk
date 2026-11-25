# Internal display (DSI) bring-up via fbdev — investigation, 2026-11-21

Status: **read-only investigation complete; nothing installed, no Xorg started, no
device configuration changed.** The owner changed the immediate Phase 4 priority:
first bring XFCE up on the built-in phone screen, then continue USB-C DisplayPort.
The existing DisplayPort work is preserved (`docs/displayport/`).

## 1. Observed platform state (read-only, 2026-11-21 17:33–17:43 UTC)

| Item | Observation |
|---|---|
| `/proc/fb` | `0 simple` (legacy `simplefb` fbdev, not DRM) |
| `/dev/fb0` | chr 29:0, `root:video`, mode 0660; `/dev/dri` absent, `/sys/class/drm` only `version` |
| Framebuffer | `name=simple`, `mode=U:1080x2340p-0`, `virtual_size=1080,2340`, `stride=4320`, `bits_per_pixel=32`, `blank=0`, `state=0`, `rotate=0` |
| `/chosen/framebuffer@9c000000` | `compatible="simple-framebuffer"`, `status="okay"`, reg 0x9c000000 size 0x9a3f80 (10 108 800 B = 4320×2340), width 1080, height 2340, stride 4320, format `a8r8g8b8`; `stdout-path="display0"` → `/chosen/framebuffer@9c000000` |
| Driver binding | `9c000000.framebuffer` on `/sys/bus/platform/drivers/simple-framebuffer`; dmesg: `simple-framebuffer ... format=a8r8g8b8, mode=1080x2340x32, linelength=4320`, `Console: switching to colour frame buffer device 135x146`, `fb0: simplefb registered!` |
| fbcon | `vtcon1: (M) frame buffer device bind=1`; active VT `tty1`; 63 VTs available; getty on tty1–tty6 |
| Backlight | **no** `/sys/class/backlight` device (panel brightness is set by the bootloader; Android controls it via DCS commands, not a Linux backlight class) |
| Display DT nodes | `display-subsystem@ae00000` **disabled**; `displayport-controller@ae90000` disabled; `dsi@ae94000`, `phy@ae94400`, `dsi@ae96000`, `phy@ae96400` disabled; no panel/backlight nodes |
| Kernel config | `CONFIG_FB_SIMPLE=y`, `CONFIG_FRAMEBUFFER_CONSOLE=y`, `CONFIG_VT=y`; `CONFIG_DRM=y`, `CONFIG_DRM_MSM=y`, `CONFIG_DRM_MSM_DSI=y`, `CONFIG_DRM_MSM_DP=y`, `CONFIG_DRM_MSM_DPU=y`, `CONFIG_DRM_MSM_DSI_7NM_PHY=y`; **`# CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01 is not set`** (driver exists in the tree, not built) |
| Input | BT mouse (`event2`, REL) and BT keyboard (`event3`, kbd) via `libinput-libs` + `libinput-udev`; powerkey `event0` |
| X11 state | no Xorg/xinit/xf86 drivers installed; **XFCE 4.20 installed** (`startxfce4`, `xfce4-session`, `xfwm4`, `xfdesktop`, `xfce4-panel`, `xfsettingsd`, `thunar`, `xfconf`), `dbus-x11`/`dbus-launch`, `elogind`, `iceauth`, fonts present; `xfce4-terminal` absent |
| Framebuffer content | read-only 64 KiB sample SHA-256 `49f6ff9b…` ≠ SHA-256 of 64 KiB zeros (`de2f2560…`) — the framebuffer memory contains pixels (boot console/splash), no write performed |

### Active pipeline vs bootloader-inherited framebuffer

* The kernel registered a real fbdev (`simplefb`) over the bootloader-provided
  minimal framebuffer described in `/chosen`; fbcon is bound and the console
  switched to it. So Linux owns the pixel memory and can draw into it.
* However, **the display controller (MDSS/DSI) is still configured by the
  bootloader**, not by Linux (no DRM/KMS, no modeset, no page-flip, no vsync, no
  backlight control). This is a "live fbdev on a bootloader-initialised DSI
  pipeline": writing to `/dev/fb0` is expected to become visible because the
  panel keeps scanning out from the same memory, but it cannot change mode,
  brightness, or recover the panel after the bootloader hands off.
* The owner reports the built-in screen works. Final proof that new content is
  visible requires one approved write (see §4); we did **not** write any test
  pattern.

## 2. Can Xorg use `/dev/fb0` without DRM/KMS? (INFERRED + upstream knowledge)

Yes, with the `xf86-video-fbdev` driver. The X server does not need
`/dev/dri`; it opens `/dev/fb0`, mmaps it, and runs software rendering
(`ShadowFB` if needed). Required practical points:

* Run the test server as **root** (it must open `/dev/fb0` and a VT:
  `/dev/tty0` is `root:tty` 0620, `/dev/tty1` `root:root` 0620; `pmos` is not in
  `video`/`input` groups). Root is acceptable for a temporary test; a permanent
  non-root session would need group changes + seat handling (separate approval).
* Use an unused VT (**tty7**) so getty on tty1–6 is not disturbed; Xorg switches
  VTs itself. SSH stays on its own pty and is unaffected.
* XFCE already installed; `postmarketos-base-ui-x11` (meta, 1.6 KiB, no files,
  depends on `libinput`, `xf86-input-libinput`, `xf86-video-fbdev`) is
  auto-pulled by `install_if` when Xorg is installed.
* Software rendering: `mesa`/`mesa-egl` already installed; XFCE/Xfwm4 use
  XRender; no GLX acceleration expected on fbdev.
* Known limitations: fixed 1080×2340 portrait mode; no brightness control; no
  vsync/tearing; no DPMS; high DPI (1080×2340 ≈ 400 ppi, Xft DPI must be raised
  for usable text, e.g. `Xft.dpi=192`); no rotation by default (fbdev driver may
  support `Option "Rotate"` with ShadowFB, untested).

## 3. Missing packages (simulated with `apk add --simulate`, nothing installed)

Minimal X11 test set (Alpine edge aarch64 + pmOS main):

```sh
xorg-server xf86-video-fbdev xf86-input-libinput xinit xterm
```

Verified resolution (OBSERVED simulation): **17 packages** for
`xorg-server xf86-video-fbdev xf86-input-libinput xinit` (+ ~9.8 MiB, 978.4 MiB /
626 packages total), plus **3 packages** for `xterm` (`libxpm`, `libxaw`,
`xterm`, + ~1.4 MiB):

* direct: `xorg-server`, `xf86-video-fbdev`, `xf86-input-libinput`, `xinit`,
  `xauth` (xinit dependency), `xterm`
* automatic: `xorg-server-common`, `libxfont2`, `libxcvt`, `xkbcomp`,
  `xkeyboard-config` (already installed), `xmodmap`, `xrdb`, `mcookie`,
  `font-alias`, `font-cursor-misc`, `font-misc-misc`, `util-macros`,
  `libinput`, `postmarketos-base-ui-x11` (meta, no files)
* not needed: LightDM, `xf86-input-evdev` (libinput is the right input driver),
  extra GL stack (already installed), XFCE components (already installed)

No package in this set touches kernel/module/mkinitfs trigger paths, and the
boot-deploy safety gate (§5) independently prevents any boot-partition write.

## 4. Smallest proposed visual test (requires owner approval)

Not executed. Preconditions: battery > 30 %, Wi-Fi SSH working, owner at the
device, boot safety gate verified, and **explicit approval to install the
packages and write pixels**.

### 4.1 Install (one transaction)

```sh
sudo apk add --no-cache xorg-server xf86-video-fbdev xf86-input-libinput xinit xterm
```

### 4.2 Temporary fbdev Xorg config (in /tmp, no persistent system files)

```sh
sudo tee /tmp/xorg-fbdev.conf >/dev/null <<'EOF'
Section "Device"
    Identifier "fbdev0"
    Driver "fbdev"
    Option "fbdev" "/dev/fb0"
EndSection
Section "Screen"
    Identifier "screen0"
    Device "fbdev0"
    DefaultDepth 24
    SubSection "Display"
        Depth 24
        Modes "1080x2340"
    EndSubSection
EndSection
Section "ServerLayout"
    Identifier "layout0"
    Screen "screen0"
EndSection
EOF
```

### 4.3 Test 1 — visible X11 window (xterm), VT7, root, no SSH impact

```sh
# start (detached; log to /tmp)
sudo setsid sh -c 'xinit /usr/bin/xterm -geometry 90x30+20+40 -- \
  :0 -config /tmp/xorg-fbdev.conf -logfile /tmp/Xorg.0.log -nolisten tcp vt7 \
  > /tmp/xinit-test.log 2>&1' </dev/null >/dev/null 2>&1 &
sleep 3
# diagnostic (read-only)
sudo tail -40 /tmp/Xorg.0.log; sudo tail -10 /tmp/xinit-test.log
```

Success criterion: owner sees a white xterm window with a shell prompt on the
phone screen (Xorg log: `Using fbdev`, `Framebuffer`; no fatal errors).
Stop:

```sh
sudo pkill -f 'Xorg :0'; sleep 1; sudo chvt 1
```

### 4.4 Test 2 — XFCE session (only after Test 1 is confirmed)

```sh
sudo setsid sh -c 'xinit /usr/sbin/startxfce4 -- \
  :0 -config /tmp/xorg-fbdev.conf -logfile /tmp/Xorg-xfce.log -nolisten tcp vt7 \
  > /tmp/xfce.log 2>&1' </dev/null >/dev/null 2>&1 &
sleep 5
sudo tail -30 /tmp/Xorg-xfce.log; sudo tail -20 /tmp/xfce.log
```

Owner confirms desktop/panel/window rendering. Stop:

```sh
sudo pkill -f xfce4-session; sleep 1; sudo pkill -f 'Xorg :0'; sudo chvt 1
```

### 4.5 Recovery / rollback

* Screen black or Xorg fails → SSH still works; inspect `/tmp/Xorg.0.log` and
  `/tmp/xfce.log`; `sudo pkill -f 'Xorg :0'`, `sudo chvt 1`.
* No persistent changes: config lives in `/tmp`, no display manager, no
  autostart, no boot changes. Packages can stay installed (removal is a separate
  apk transaction if desired).
* No reboot, flash or boot-partition write is part of the test.

## 5. Boot-deploy safety gate (verified 2026-11-21 17:43 UTC)

| Check | Result |
|---|---|
| `/etc/deviceinfo` | exists, `deviceinfo_flash_kernel_on_update="false"`, `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"` |
| Protected DTB | `/boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb`, 99 165 B, `e23b31e0…2479` — matches |
| boot-deploy | 0.25.0-r0; guard line `[ "${deviceinfo_flash_kernel_on_update}" = "true" ] || return 0` present (count 1) |
| Slot | `androidboot.slot_suffix=_a` |
| `boot_a` | image prefix `3b55051b…9586c` — unchanged |
| `boot_b` | full partition `09f1d4fe…2c612d` — unchanged |
| Phase 2 test (earlier) | `apk fix postmarketos-mkinitfs` ran mkinitfs+boot-deploy with Stage A DTB and **no flash line** |

So installing Xorg packages cannot trigger an automatic boot flash, and even a
future kernel update would be staged in `/boot` only.

## 6. Task 5 — if fbdev does not produce visible output

Possible causes and evidence to collect first (no kernel rebuild):

1. Xorg/fbdev misconfiguration or missing driver (`fbdev_drv.so` absent, wrong
   `Option "fbdev"`, VT permission) — check `/tmp/Xorg.0.log`.
2. Backlight/panel already off after bootloader handoff (no `/sys/class/backlight`
   in this kernel; brightness was set by ABL). This would be visible as a black
   panel even though /dev/fb0 writes succeed.
3. DSI scanout stopped when the bootloader handed off (less likely: simplefb
   exists precisely to keep the bootloader framebuffer visible).
4. Xorg starts but writes to a different fb / wrong format — check log modes.

Android/current DT comparison (OBSERVED from archived DT / DTBO dumps):

* Android base FDT: `qcom,sde-kms` MDSS/DPU nodes present and enabled by default
  (downstream nodes have no `status="disabled"`); DTBO provides the panel:
  `fragment@34/__overlay__/qcom,mdss_dsi_samsung_s6e3fc2x01_cmd`
  (Samsung S6E3FC2X01, `dsi_cmd_mode`, 24 bpp, 1080×2340 @ 60 Hz, DSC-capable,
  `bl_ctrl_dcs` brightness, reset/te/poc GPIOs, panel supply entries) and
  `fragment@35/__overlay__/dsi_samsung_s6e3fc2x01_cmd_display`; ABL enables it
  via cmdline `msm_drm.dsi_display0=dsi_samsung_s6e3fc2x01_cmd_display:`.
* Current mainline Stage A DTB: MDSS/DPU/DSI/PHY/DP nodes all `disabled`, no panel
  node, no backlight node; `dispcc` exists; `sm8150-oneplus-common.dtsi` only
  defines DSI regulators (`vdda_dsi_0_0p9`, `vdda_dsi_1_0p9`, PLL rails), it does
  not enable display.
* Kernel already has `CONFIG_DRM_MSM`, `CONFIG_DRM_MSM_DSI`, `CONFIG_DRM_MSM_DP`,
  `CONFIG_DRM_MSM_DPU`, `CONFIG_DRM_MSM_DSI_7NM_PHY=y`; the S6E3FC2X01 panel
  driver **exists in the tree but is not built**
  (`# CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01 is not set`), so enabling internal DSI
  would require a **kernel rebuild + DT work**, not just an overlay tweak.

**Is internal DRM/DSI enablement actually necessary?** No, not for XFCE on the
built-in screen: the fbdev path is independent of MDSS/DRM and is the smallest
test. It would become necessary only for modesetting/brightness/rotation/DPMS,
or for the later USB-C DisplayPort work — and for DP, enabling MDSS/DPU is a
shared prerequisite (internal DSI additionally needs the panel driver, panel DT
node, backlight/DCS handling). Internal DRM work would therefore help DP, but it
is not on the critical path for the first XFCE-on-internal-screen milestone.

## 7. Risks / rollback

* Root Xorg test is privileged; temporary only, no listener (`-nolisten tcp`).
* Single-buffer fbdev: tearing/artifacts possible; display stays on (battery
  drain) until Xorg is stopped.
* No brightness control: panel brightness remains at the bootloader level.
* High DPI: XFCE will look very small until `Xft.dpi` (~192) is set.
* Package install is a normal apk transaction; no kernel/boot packages, and the
  boot safety gate remains active.
* Rollback: stop Xorg, `chvt 1`, remove `/tmp` config; no persistent system
  changes were made.

## 8. Evidence

* `artifacts/internal-display/device-check*.txt` — raw read-only observations
* `artifacts/internal-display/safety-gate.txt` — boot-deploy safety verification
* `artifacts/internal-display/session-check.txt` — XFCE session prerequisites
* `artifacts/internal-display/stageA.dts` — decompiled Stage A DTB
* `artifacts/internal-display/pkgmeta/` — package metadata/index used offline
* Android DT references: `artifacts/displayport/20261121-1640/stock-dtbo1.txt`
  (panel fragments 34/35), `stock-fdt4.txt` (base FDT), `stock-fdt4.dtb`

## 9. Test attempt 1 (2026-11-21 18:15 UTC) — stopped before install: power precondition

The owner authorised the test ("разрешаю тест"). Preflight found that the device
had **rebooted since the investigation** (`boot_id` changed to
`c8ac0c68-4c2f-4f72-905c-d724dd38a374`, uptime ~8 min; no reboot was issued from
this session) and the battery was **3 % (Charging, 0.65 A, 3.996 V)**.

Per the project rule to stop on a failed power check, and because package
installation + a display-on test at 3 % risks an abrupt power loss during
rootfs writes, **no packages were installed, no Xorg was started and no pixels
were written**. State re-verified (read-only): slot `_a`; `boot_a` prefix
`3b55051b…9586c`; `boot_b` `09f1d4fe…2c612d`; `/etc/deviceinfo` and protected DTB
`e23b31e0…2479` intact; `/boot` staged files unchanged; `ext4 errors_count=0`;
framebuffer `simple` 1080×2340 still active; no Xorg packages installed
(609 packages unchanged).

Resume condition: battery ≥ 30 % (preferably ≥ 50 %) and owner confirmation that
the device's reboot was intentional (and, ideally, what was visible on the
internal screen during boot). Then execute §4 unchanged.

## 10. Test result (2026-11-21 19:48 UTC) — FBDDEV VISIBLE OUTPUT FAILED

The authorised minimal test was executed (no display manager, SSH preserved):

* installed `xorg-server 21.1.26-r0`, `xf86-video-fbdev 0.5.0-r6`,
  `xf86-input-libinput 1.5.0-r0`, `xinit 1.4.4-r0`, `xterm 412-r0` (20 packages,
  exit 0, 629 packages total); **no mkinitfs/boot-deploy/flash lines**;
  `boot_a`/`boot_b` hashes unchanged;
* created `/tmp/xorg-fbdev.conf` (fbdev, `/dev/fb0`, 1080x2340, depth 24) and
  started Xorg :0 on VT7 + xterm as root. Xorg log: FBDEV on `/dev/fb0`,
  hardware `simple` (9871 kB), shadow framebuffer, mode `current` 1080x2340,
  GLX swrast, libinput loaded, no fatal errors; VT7 active; processes running;
* the framebuffer memory changed (642 081 non-zero bytes right after start;
  after rollback the console redraw left 2 969 775 non-zero bytes), so Xorg and
  fbcon **do write into `/dev/fb0`**;
* **owner report: the physical screen did not change** ("На экране, без
  изменений"), and after the rollback it shows **frozen console text that does
  not update** ("Застывший текст консоли, не меняется");
* rollback: xterm/Xorg killed, `chvt 1`, VT1 active, no X processes left.

**Conclusion:** the `simplefb` framebuffer is a frozen bootloader/early-boot
image, not a live scanout path. CPU writes to `/dev/fb0` (both Xorg and the
console) never reach the panel. The bootloader-initialised command-mode DSI
pipeline is not refreshed after handoff, so no DRM-less path can update the
internal screen. **Internal DRM/DSI enablement is necessary for XFCE on the
built-in screen.**

Evidence: `artifacts/internal-display/test/` (`RESULT-fbdev-failed.txt`,
`owner-observations.txt`, `install.txt`, `start-xterm.txt`, `xterm-state.txt`,
`Xorg.0.log`, `xinit-test.log`, `rollback.txt`, `after-report-state.txt`).

## 11. Required internal DRM/DSI work (offline plan; not authorised yet)

Upstream feasibility is good:

* the kernel tree already contains **`panel-samsung-s6e3fc2x01.c`**
  (`CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01`, currently `=not set`), compatible
  `"samsung,s6e3fc2x01-ams641rw"`, supplies `vddio`, `vci`, `poc`, `reset-gpio`,
  DCS backlight (max 1023), 4-lane RGB888, video-burst mode;
* `CONFIG_DRM_MSM`, `CONFIG_DRM_MSM_DPU`, `CONFIG_DRM_MSM_DSI`,
  `CONFIG_DRM_MSM_DSI_7NM_PHY`, `CONFIG_DRM_MSM_DP` are already `=y`; the
  current Stage A DTB has `display-subsystem@ae00000`, `display-controller@ae01000`,
  `dsi@ae94000`, `phy@ae94400` **disabled**, and no panel or backlight node;
* the Android reference enables the same IP and instantiates the
  `qcom,mdss_dsi_samsung_s6e3fc2x01_cmd` panel (DSC, 1080x2340@60, reset/TE/POC
  GPIOs, panel supplies) through DTBO fragments 34/35.

Minimal offline build (requires separate authorisation; **no device write** in
the build step):

1. enable `CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01` in the kernel config (kernel
   package rebuild) and keep the Stage A DTB baseline;
2. add DT nodes on top of the verified Stage A DTB: enable MDSS/DPU, DSI0, DSI0
   PHY; add the panel node under DSI0 with compatible
   `samsung,s6e3fc2x01-ams641rw`, `vddio`/`vci`/`poc` regulator mapping,
   `reset-gpios`, TE GPIO, DSC/timing data and the DSI endpoint; keep dispcc,
   iommu and interconnects consistent;
3. verify offline (FDT semantic diff, driver bind expectations, image hashes,
   rollback to `3b55051b…`), then request a **separate** boot-test authorisation;
4. only after the internal panel works, return to DisplayPort — enabling MDSS/DPU
   is also a prerequisite for the DP controller, so this work benefits Phase 4,
   but DP still needs its own controller/PHY/alt-mode enablement.

Risks: kernel rebuild + new `boot_a` image (explicit authorisation, Stage A
rollback via fastboot); panel variant/timing mismatch (verify against Android
DTBO); MDSS power-domain/IOMMU dependencies; no display manager/autostart is
added by this work.

## 12. Reference-port check (2026-11-22) — how others solved the internal screen

Detailed comparison: `docs/reference-ports/oneplus7-display-solutions.md`.

* **regueiroangel/oneplus7-postmarketos (our port): display NOT solved.** It is
  a headless server bring-up; README lists display/touch as "not tested / not
  configured"; the DTS patch uses the same bootloader `simple-framebuffer` and
  leaves the touchscreen disabled. No MDSS/DSI/panel/DRM code exists.
* **TheDankMan94/oneplus7pro-postmarketos (OnePlus 7 Pro): display SOLVED.** Its
  patch `0004-drm-msm-enable-native-guacamole-dsc-panel.patch` explains the exact
  frozen-simplefb mechanism we observed (command-mode panel GRAM only updates on
  DPU/DCS triggers) and replaces simplefb with DRM/KMS:
  * DTS: remove simplefb chosen node/reserved-memory; enable `mdss`,
    `mdss_mdp`, `mdss_dsi0`, `mdss_dsi0_phy`; add panel `@0` with
    `vddio`/AVDD (GPIO130 fixed regulator), reset GPIO6, TE GPIO8, 4 lanes;
  * a generated `panel-samsung-oneplus-dsc` driver (command-mode DCS, DSC PPS,
    DCS backlight);
  * a MSM DSI host fix for 2 DSC slices per packet;
  * `CONFIG_DRM_PANEL_SAMSUNG_ONEPLUS_DSC=y`.
* **Applicability to guacamoleb:** their method is the blueprint, but their
  driver/timings are for the 1440x3120 7 Pro panel. Our panel is Samsung
  S6E3FC2X01 1080x2340 **command mode, no DSC**, reset GPIO6, TE GPIO8,
  POC/AVDD GPIO130, supplies `vddio` (1.8 V) + `lab`/`ibb` (PM8150L AMOLED
  block). Upstream has `panel-samsung-s6e3fc2x01.c`, but it is used by the
  OnePlus 6T (SDM845): supplies vddio/vci/poc, TE GPIO10, video-burst mode — a
  candidate to test, not a drop-in.
* **Revised approach:** generate a guacamoleb panel driver from the archived
  vendor DTBO (same generator as the reference port), add Stage-A DT nodes for
  MDSS/DPU/DSI0/PHY + panel with the correct rails, enable the panel driver in
  the kernel, build/stage offline, then a separately authorised boot test.
  Enabling MDSS/DPU also benefits the USB-C DP path; the reference repo still
  lists DP alt mode as not done.

## 13. DRM/DSI offline candidate (2026-11-22)

The required DRM/DSI path is now prepared offline in
`docs/internal-display-drm-panel.md` and `docs/internal-display-test-plan.md`:
a panel driver generated from the archived vendor DTBO, built into a new
`7.0.0-sm8150` kernel (`Image.gz` `c753eead…`), plus a libfdt DTB
(`cddb43da…`) enabling MDSS/DPU/DSI0/PHY and the S6E3FC2X01 panel. Candidate
boot image `2139e506…4ebc` (27 590 656 B) is built from the verified Stage A
baseline; initramfs and cmdline are byte-identical. **Nothing has been flashed
or booted**; Stage A `3b55051b…9586c` remains the rollback baseline and slot B
is untouched.
