# GM1901 Sxmo (sway) phone session — 2026-11-25

Result: the phone now boots into **Sxmo on sway** from `boot_a`, with the Adreno
GPU enabled, the internal command-mode DSI panel rendering, the S3706B
touchscreen driving the UI, and the PMIC GPIO volume keys present as menu
navigation. This replaces the Xorg/XFCE baseline on slot A.

Everything below is OBSERVED on serial `37d5a1f7`, slot A.

## What is installed

| Component | Detail |
| --- | --- |
| Phone session | `postmarketos-ui-sxmo-de-sway` (Sxmo 1.16-era, sway 1.12, wlroots 0.20) |
| Desktop session | `labwc 0.20.3` + Xwayland, plus the packaged sway session |
| Removed | all `xfce4*`, `xorg-server`, `xorg-server-common`, `xinit` |
| Session files | `/usr/share/wayland-sessions/{swmo,labwc,sway}.desktop`; no `xsessions` |

Session selection is a plain file, `~/.session-mode`:

```
phone          -> Sxmo on sway        (default)
desktop-labwc  -> labwc
desktop-sway   -> sway with ~/.config/sway/config
shell          -> console
```

`~/.profile` reads it on tty1, and refuses to start any Wayland session when
`/proc/device-tree/soc@0/gpu@2c00000/status` is `disabled` (that is the case on
the pristine installed baseline, which would otherwise drop to a console).

## Boot image on boot_a

| Item | Value |
| --- | --- |
| Image | `boot-m2-sxmo-vol.img` |
| SHA-256 | `fe0896ecb7be3067122f448b9a47d30584816fa8b4685f5d6d297d482bdd9244` |
| Kernel | `8c60a141…`, release `7.0.0-sm8150-panel`, RMI4 I²C/F11/F12 built in, RMI4 reset patch, no `0051` backport |
| DTB | `7e669279…` — GPU/GMU `okay`, zap shader, `i2c@c80000`, GPI DMA `okay`, `gpio-keys` with volume keys |
| Ramdisk | stock M2 payload plus Adreno firmware under `usr/lib/firmware/qcom/sm8150/oneplus7/` |
| Rollback | `build/hardware-gm1901/rollback/boot_a-backup-stock.img` (`dc6d2f90…`, the image that was on `boot_a` before this work) |

## Display: two switches are required

1. **`WLR_DRM_NO_ATOMIC=1`** — the command-mode DSI panel produces no visible
   frame at all on wlroots' atomic path (connector reports `connected`,
   `enabled`, `dpms On`, backlight 1023, yet the panel is black). The legacy
   DRM path renders.
2. **`WLR_NO_HARDWARE_CURSORS=1`** — on the legacy path the hardware cursor
   plane comes out as a full-width stripe artifact; software cursor rendering
   fixes it.

Known limitation of this combination: after a blanking/idle cycle the legacy
path does not resume scanning (`dpms=On`, backlight on, no image). A forced
`swaymsg output DSI-1 disable; enable` restores it. `~/.cache/sxmo/sxmo.noidle`
and `~/.cache/sxmo/sxmo.nosuspend` are created so Sxmo does not blank or
suspend.

## Touchscreen

`swaymsg -t get_inputs` reports

```json
"identifier": "1739:0:Synaptics_S3706B",
"type": "touch"
```

`~/.config/sxmo/profile` (delivered as `~/.config/sxmo/deviceprofile.sh` +
symlink, see below) pins `SXMO_TOUCHSCREEN_ID` to that identifier, and
`sxmo_swayinitconf.sh` maps touch to the focused output. The owner confirmed
taps work for dismissing a notification and navigating the Sxmo menu.

## Volume keys

The kernel exposes a `gpio-keys` input device with `KEY_VOLUMEUP` (115) and
`KEY_VOLUMEDOWN` (114); sway sees it as `1:1:gpio-keys`. In Sxmo these are
**menu navigation** (`XF86AudioRaiseVolume/LowerVolume` → `Up`/`Down` in
`mode "menu"`), which the owner confirmed; volume itself is changed from the
Sxmo audio menu. The combined DTB originally omitted `gpio-keys`; that is fixed
in `7e669279…`.

## Deviceprofile without root

Sxmo resolves `sxmo_deviceprofile_<sanitized compatible>.sh` through `PATH`, and
`~/.config/sxmo/hooks` is on that PATH. Two traps were hit:

* the file must be named with the sanitized compatible string
  (`oneplus,guacamoleb`), not a human-readable name — setting
  `SXMO_DEVICE_NAME` to a pretty name made the lookup fail;
* `sxmo_migrate.sh` renames unknown files in `~/.config/sxmo/hooks/`, so the
  working layout is the real file at `~/.config/sxmo/deviceprofile.sh` and a
  **symlink** `~/.config/sxmo/hooks/sxmo_deviceprofile_oneplus,guacamoleb.sh`
  pointing at it (migration skips symlinks).

Result: the `No deviceprofile found oneplus,guacamoleb` warning no longer
appears at session start.

## GPU

Zero `gpu fault` and zero `hangcheck recover` lines on the current boot; DVFS
active. The earlier kernel backport of the reference project's `0051`
(`vm_bo` use-after-free) is **not** in this image: a build carrying it hung
before userspace.

## Rollback

```
fastboot flash boot build\hardware-gm1901\rollback\boot_a-backup-stock.img
```

or the previously working intermediate image
`build/hardware-gm1901/boot-m2-combo2.img` (`8141ea03…`).
