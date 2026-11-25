# XFCE autostart on the phone console (prepared 2026-11-22)

**STATUS: ACTIVE since 2026-11-22 11:15Z** — root step applied by the owner
(`/etc/inittab.bak-xfce-20261122-111538` backup exists); XFCE started through
this exact chain on tty1 with DSI 1080x2340 and external DP 2560x1080, zero
stopped processes. Evidence: `artifacts/m2-validation/gate-d-xfce-20261122.txt`.

Goal: the phone boots to Linux and the XFCE desktop starts on the local console
(tty1) without a manual login, including when the USB-C dock/HDMI monitor is
attached. SSH logins must not start a graphical session.

## Design (why it looks like this)

* **Autologin:** `/etc/inittab` tty1 line becomes
  `tty1::respawn:/sbin/agetty -a pmos -J tty1 38400 linux`. BusyBox `getty` has
  no autologin option; util-linux `agetty` (installed) does (`-a pmos`),
  `/bin/login -f` is used, so a normal login shell for `pmos` is created.
* **User files (no root needed):**
  * `~/.profile` — starts X only when `tty` is `/dev/tty1` and `DISPLAY` is
    empty; SSH/pty logins never match.
  * `~/.xinitrc` — runs XFCE through the **xterm-pty wrapper**:
    `exec /usr/sbin/xterm -geometry 100x28+0+0 -e /home/pmos/.xfce-session`.
    This is deliberate: a plain `startxfce4` session on 2026-11-22 09:25 put
    every XFCE process into `T` (stopped) state via SIGTTIN (background tty
    read). The xterm pty + `</dev/null` pattern was the proven-good Gate 5
    launch. Do not replace it with a bare `startxfce4` without re-testing a
    console login.
  * `~/.xfce-session` — `exec dbus-run-session -- xfce4-session </dev/null`.
* **Session holder:** the xterm stays as the process that owns the pty; XFCE
  windows cover it. This is cosmetic, not a bug.

## Safety / escape hatches

* A failed X start creates `~/.xfce-autostart-disabled` and drops to an
  interactive shell, so the getty cannot respawn-loop forever.
* Disable autostart: `touch ~/.xfce-autostart-disabled` (next console login
  gives a shell).
* Switch away from X: `Ctrl+Alt+F2` (tty2 keeps a getty).
* Full revert: restore the inittab backup and `kill -HUP 1`:
  `cp -p /etc/inittab.bak-xfce-<stamp> /etc/inittab && kill -HUP 1`.
* No packages were installed for this; only `agetty` usage and user files.
  `xorg-server`, `xfce4`, `xf86-video-fbdev`, `modesetting_drv.so`, `xterm`,
  `dbus-run-session` were already present.

## Files and hashes

| File | Mode | SHA-256 |
|---|---|---|
| `tools/m2/xfce-autostart/profile` | 0644 | `8ae5867c…` (deployed to `~/.profile`) |
| `tools/m2/xfce-autostart/xinitrc` | 0755 | `12480999…` (deployed to `~/.xinitrc`) |
| `tools/m2/xfce-autostart/xfce-session` | 0755 | `df3d4ae0…` (deployed to `~/.xfce-session`) |

Deploy user files (no sudo): `tools/m2/deploy-xfce-user-files.ps1`
(existing files are backed up as `<name>.bak-<stamp>`).

Root step (owner, interactive password): `tools/m2/install-xfce-autostart-root.ps1`
→ stages `install-xfce-autostart-root.sh` (SHA-256 `161db19d…`), edits
`/etc/inittab` with a validated `sed`, verifies every other inittab line is
unchanged, `kill -HUP 1`, polls for the XFCE session and prints a verification
report. Any failure restores the backup and re-signals init.

## Verification after the root step

* `pgrep -x Xorg`, `pgrep -x xfce4-session`, no GUI process in `T` state.
* `DISPLAY=:0 xset q` works (with `~/.serverauth.*`).
* `/sys/class/drm/card0-DSI-1/status=connected`, `card0-DP-1/status=connected`
  when the dock/HDMI is attached; Xorg log has no `(EE)` errors.
* `/etc/inittab` has exactly one `tty1::respawn:` line with agetty autologin;
  tty2–tty6 getty lines unchanged; a backup `/etc/inittab.bak-xfce-<stamp>`
  exists.

## Risks

* The dock/DP path is the same display stack as the unresolved freeze incident
  (M2 does not fix it). A freeze during the first X start would need a hard
  reset; the autostart itself is then still enabled and can be disabled with
  the marker or the inittab rollback.
* `agetty -a pmos` means anyone with physical access to the phone gets the pmos
  shell/desktop; this is a deliberate trade-off for the owner's device.
