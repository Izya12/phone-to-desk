# Hardware test plan — internal DRM/DSI panel candidate

Status: **PASSED — Candidate B boots the internal panel; owner confirmed keyboard/mouse input and local login (`seat0 tty1`); Wi-Fi and Bluetooth work; only the expected BTF-mismatch warning remains.** Read-back of the flash itself was not performed (no non-disruptive method). **Gate 4 (minimal Xorg/xterm) authorized by the owner 2026-11-22 09:20 local; executed by the owner locally on tty1** (an SSH session has no seat), command below.
Every partition write and every reboot needs separate explicit owner
authorization (AGENTS.md). Slot B is never touched.

## Candidate

| Item | Path / hash |
|---|---|
| Candidate boot image | `artifacts/internal-display/panel/boot-panel.img` — SHA-256 `2139e5064bafe5e4fa9b6a7c8bff9ca0ee5cdeb412263454c0bdd4da4e254ebc` (27 590 656 bytes) |
| New kernel `Image.gz` | `c753eeade47bacb613db8a32462e0a9ed44be18ff86a17f0a96db75c24fe80e2` (17 018 678 bytes) |
| Panel DTB | `sm8150-oneplus-guacamoleb-panel.dtb` — `cddb43da69b446a4f7469efaca7674f8bcbbccb6f43ec16a26c765ad9e1aeba1` (99 882 B) |
| Baseline / rollback boot image | `artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img` — `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` (27 570 176 B) |
| Baseline DTB | `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` |

The candidate differs from the verified Stage A image only in the kernel
payload (`Image.gz` rebuilt with the panel driver built-in) and the appended
DTB; the initramfs and cmdline are byte-identical (asserted by the builder).

## Gate 0 — preflight (read-only)

1. Battery ≥ 30 % and charging:
   `cat /sys/class/power_supply/qcom-battery/capacity /sys/class/power_supply/qcom-battery/status`
2. SSH up, boot id and uptime recorded:
   `cat /proc/sys/kernel/random/boot_id; cut -d' ' -f1 /proc/uptime`
3. Slot A active and slot B untouched:
   `fastboot getvar current-slot` (read-only; expect `a`)
4. Verify local candidate hash:
   `sha256sum artifacts/internal-display/panel/boot-panel.img`
   must equal `2139e5064bafe5e4fa9b6a7c8bff9ca0ee5cdeb412263454c0bdd4da4e254ebc`.
5. Owner at the device, USB/fastboot available, rollback image available on
   the host.

If any check fails: stop.

## Gate 1 — flash `boot_a` (separate owner authorization)

Owner runs in a separate interactive terminal after seeing the exact command,
slot, image hash and rollback path:

```sh
fastboot flash boot_a C:\AI\phone-to-desk\artifacts\internal-display\panel\boot-panel.img
```

Rules: **slot A only**, never `fastboot flash boot` without a slot if it could
resolve to B, never `set_active`, never erase/format any partition, never touch
`boot_b`/`dtbo_b`/`vbmeta_b`.

After the flash: record the fastboot output, verify the device is still in
fastboot and the host candidate hash is unchanged.

## Gate 2 — boot attempt (separate owner authorization)

Owner runs:

```sh
fastboot reboot
```

Watch the screen. The expected first observable is the bootloader splash then
the pmOS kernel/console; if DRM/DSI works the screen must update (not remain a
frozen frame).

## Gate 3 — post-boot diagnostics (read-only, over SSH)

Run `tools/internal-display/post-boot-check.sh` over SSH. Key observations:

* `dmesg` shows `msm`, `dpu`, `dsi`, `panel-oneplus-guacamoleb` probe and no
  fatal `-EPROBE_DEFER`/timeout errors;
* `/dev/dri/card0` and `/sys/class/drm/card0-*` exist;
* `/sys/class/backlight/*` exists and brightness can be set;
* `dmesg` has no `msm`/`dsi` timeouts or `panel` probe failure;
* physical screen visibly changes (console text, cursor, Xorg).

If SSH is unreachable after the boot: do **not** assume anything; recover by
asking the owner to use USB/fastboot. The rollback is a `boot_a` re-flash, not a
slot switch.

## Gate 4 — minimal Xorg visual test (only if Gate 3 passes) — AUTHORIZED 2026-11-22 09:20

No display manager, no autostart; **no package install needed** (verified:
`xorg-server 21.1.26-r0` with built-in modesetting, `xinit`, `xterm`,
`xf86-input-libinput`/`libinput`, `libepoxy`, `xkeyboard-config`,
Mesa/EGL/GBM/DRI; `/usr/libexec/Xorg.wrap` is setuid root;
`/etc/X11/Xwrapper.config` = `needs_root_rights=yes`). The owner runs it locally
on the phone keyboard from the `tty1` login (an SSH session has no seat):

```sh
startx /usr/bin/xterm -- :0 -nolisten tcp vt7
```

Expect: white xterm window on black at 1080x2340, working Bluetooth keyboard and
mouse. Verification (read-only, can be done over SSH):
`~/.local/share/xorg/Xorg.0.log` shows the `modesetting` driver and
`card0-DSI-1`; `ps` shows Xorg. Stop: close xterm or `Ctrl+Alt+F1`. Recovery if
the session wedges: long-press Power (no partition change — `boot_a` still
Candidate B, which boots normally).

Check: visible xterm window on the internal panel, pointer/keyboard input works,
Xorg log uses the modesetting driver and the DRM connector. Stop X afterwards
(`sudo pkill Xorg`; `sudo chvt 1` if needed) and restore VT1.

## Success criterion

`/dev/dri/card0` present, MSM/DSI/panel probe clean, and the physical internal
screen visibly updates (console and/or Xorg). Screenshot/photo evidence is
recorded in `artifacts/internal-display/panel/test/`.

## Failure / rollback

1. Collect evidence first (dmesg, Xorg log, screen photo, boot id).
2. Owner authorizes re-flash of the rollback image to `boot_a`:
   `fastboot flash boot_a …\ufs-production-stageA.img` (SHA-256
   `3b55051b…9586c`).
3. Owner authorizes `fastboot reboot`; verify SSH, boot id, battery, and that
   Wi-Fi/Bluetooth still work.
4. Do not repeat the same experiment without new evidence/instrumentation
   (anti-loop policy: max 2 failed hardware experiments per root cause).

## Risks

* If the new kernel cannot load the existing kernel modules (Wi-Fi), SSH may be
  unavailable after boot. The kernel release string and vermagic are
  `7.0.0-sm8150` exactly (same source/config); rollback via fastboot is the
  recovery path.
* Lab/IBB AMOLED rails are not modeled; the panel may stay dark even if
  MDSS/DSI probe cleanly. That would be a new, specific root cause (panel power)
  and needs the PM8150L AMOLED regulator work, not a blind repeat.
* Kernel built with clang 19 vs installed clang 23; same source/config, no
  module ABI involved. Rollback image is unchanged.

## Authorization checklist (owner)

- [ ] Gate 0 preflight shown and passed
- [ ] Gate 1 flash `boot_a` authorized
- [ ] Gate 2 reboot authorized
- [ ] Gate 3 diagnostics executed
- [x] Gate 4 Xorg test authorized 2026-11-22 09:20 local (minimal xterm first)
- [ ] rollback path reviewed
