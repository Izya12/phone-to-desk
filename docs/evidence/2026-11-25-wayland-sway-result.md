# GM1901 Wayland (sway) bring-up — 2026-11-25

Result: **sway runs on the Adreno 640 and drives the internal 1080×2340
command-mode panel**, the S3706B touchscreen is seen as a touch device, and the
desktop is usable. GPU faults are *reduced but not eliminated*, so Wayland is a
better default but not the stability fix.

All observations are OBSERVED on serial `37d5a1f7`, slot A, RAM-only boots.

## Session stack

| Component | Value |
| --- | --- |
| Compositor | `sway 1.12`, wlroots 0.20 |
| Terminal | `foot` (auto-started) |
| Seat | elogind, session `c1` on `seat0`/`tty1` |
| DRM backend | **legacy** (`WLR_DRM_NO_ATOMIC=1`) — required, see below |
| Renderer | wlroots GLES2 on Freedreno `FD640` |

Session files on the installed rootfs (persistent, reversible):

* `~/.profile` — tty1 autostart; selects Wayland when `~/.wayland-session`
  exists, XFCE otherwise, `~/.autostart-disabled` drops to a shell; the
  previous profile is kept as `~/.profile.bak-xfce-20261125`.
* `~/.sway-session` — exports `WLR_DRM_NO_ATOMIC=1` and runs
  `sway --unsupported-gpu`, logging to `~/.sway-session.log`.
* `~/.config/sway/config` — includes `/etc/sway/config`, drops the missing
  `swaybg` wallpaper, and opens `foot`.

## The blocker: the internal panel needs the legacy DRM path

With the default atomic path the panel looked healthy from the kernel side —
`card0-DSI-1` `connected`, `enabled`, `dpms On`, mode 1080×2340, backlight
`actual_brightness 1023`, `bl_power 0` — but **no frame ever reached it**: the
owner saw a fully black screen while the dock-attached DP output rendered
normally. A full atomic re-modeset and connector disable/enable cycles changed
nothing.

Forcing wlroots onto the legacy DRM interface fixed it immediately:

```
WLR_DRM_NO_ATOMIC=1 sway --unsupported-gpu
```

The panel is a command-mode DSI panel (`oneplus,guacamoleb-panel`,
`dsi_samsung_s6e3fc2x01_cmd_display`), and the atomic commit path did not
produce a visible frame for it. Under Xorg the same panel worked, so the DPU/DSI
driver itself is fine; the difference is the commit path the compositor uses.

Runtime confirmation: `sway` + `foot` running, `card0-DSI-1 connected/enabled`,
backlight 1023, and the owner visually confirmed the image on the phone.
After terminating the tty1 session to re-run the profile, `loginctl` recreated
`seat0`/`tty1` and sway came back with the legacy path.

## Touchscreen under Wayland

`swaymsg -t get_inputs` reports:

```json
"identifier": "1739:0:Synaptics_S3706B",
"name": "Synaptics S3706B",
"type": "touch"
```

so libinput/sway classify the panel as a touch device, which is the
compositor-side confirmation of the earlier evdev validation.

## External display

Booting with the dock already attached gives a real EDID on DP-1 — modes
`2560x1080` and `3840x2160` appeared, unlike the empty-EDID fallback modes seen
when the dock was plugged in at runtime. This matches the recorded workaround
from 2026-11-24.

## GPU stability: improved numbers, same failure mode

| Session | Window | `gpu fault` | `hangcheck recover` |
| --- | --- | --- | --- |
| Xorg + glamor (2026-11-25 earlier) | ~10 min | 19 | 2 |
| sway, atomic path | ~16 min | 13 | 6 |
| sway, legacy path, DSI only | first ~2 min | 0 new | 0 new |

So the compositor changes the rate, not the existence of the fault. Every fault
keeps the same signature: `type=TRANSLATION`, `source=CCU`, `status 00800005`,
IOVA just above the 4 GiB boundary, and the hangcheck names the GPU client
(`Xorg` or `sway`).

## Rejected kernel change

A hand-ported backport of the reference project's `0051`
(`drm/msm: Fix vm_bo use-after-free in with_vm_locks()`) was built into the
combined kernel (`769cf7ce…`) and **hung the boot before userspace**: black
screen, no USB/NCM interface, no Wi-Fi association, no SSH. It is kept under
`tools/hardware/patches/reference/` and is **not** part of any active build.
The image built from it (`boot-m2-combo3.img`) is retired.

## Next steps

1. **Soak** the legacy-path session and count faults over 30+ minutes; if the
   rate drops to zero, the atomic path was also feeding the GPU faults.
2. Install `Xwayland` (or accept Wayland-only clients) and `swaybg` if a
   background is wanted.
3. Continue the GPU fault investigation with the deterministic IOVA window and
   the 4 GiB boundary as the anchor.

## Artifacts

* `artifacts/hardware-gm1901/wayland-20261125T122329Z/` — first Wayland boot
  (atomic path): `uname.txt`, `dmesg-full.txt`, `sway-session.txt`,
  `drm-gpu.txt`, `input-state.txt`, `session-state.txt`, `summary.json`.
* `artifacts/hardware-gm1901/wayland/preflight-20261125T120852Z.txt` and
  `fastboot-boot-*.log` — boot transcripts.
* `artifacts/hardware-gm1901/wayland/fastboot-boot-isolation-*.log` — the
  discriminating boot (known-good kernel + Wayland).
