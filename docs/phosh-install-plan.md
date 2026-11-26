# Phosh desktop on GM1901 — plan and execution result

Owner request (2026-11-26): *"install Phosh with all components for comfortable
work"*. Status: **EXECUTED — Phosh is the active session** (OBSERVED on the
device, 2026-11-26 08:50–09:07 UTC). SXMO on sway remains installed as the
fallback session.

Scope: userspace only (packages + display-manager session). No boot-partition
write, no flash, no slot change, no reboot by the agent. `boot_a` was verified
unchanged before and after every transaction.

## 1. Result (OBSERVED)

| Item | Before | After |
|---|---|---|
| Packages | 843 | **1274** |
| Rootfs usage | 4.8 GiB | 6.2 GiB (203 GiB free) |
| Download | — | 406.4 MiB (measured plan) |
| Session | SXMO/sway (`~/.session-mode=phone`) | **Phosh** (`~/.session-mode=phosh`) |
| Processes | sway, sxmobar, swaybar | `phoc 22030`, `phosh 22108`, `gnome-session-binary`, `phosh-osk-stevia`, `xdg-desktop-portal-phosh`, Calls, goa-daemon, gnome-contacts |
| Display | DSI-1 connected | DSI-1 connected / enabled, 1080×2340 lock screen rendered (screenshot below) |
| `boot_a` 64 MiB fingerprint | `0e064b96…aa20c6` | `0e064b96…aa20c6` (unchanged in all 4 runs) |
| `/boot/boot.img` | `f45f8b2a…` | `f45f8b2a…` (unchanged, no rebuild needed) |
| greetd | absent | installed (hard dep of the UI meta) but **not** in the default runlevel |
| Battery / thermal | 99 % Full, 42.6 °C | 99 % Full, 38.8 °C |
| Telephony / audio | modem unavailable, no ALSA card on this kernel | unchanged: `mmcli -L` → "No modems were found", `/proc/asound/cards` → `--- no soundcards ---` (see §8) |

![Phosh lock screen on the internal DSI panel](evidence/2026-11-26-phosh-install/phosh-1.png)

The panel shows the Phosh lock screen (clock 09:04, Thursday 26 November,
Wi-Fi and battery indicators, "Slide up to unlock"). The owner unlocks it with
a swipe up and the regular user password.

## 2. Device state before the install (OBSERVED, 2026-11-26 ~08:20 UTC)

| Item | Value |
|---|---|
| OS | `Nura edge` (postmarketOS edge fork), `apk-tools 3.0.10-r1`, aarch64 |
| Kernel at first attempt | `7.0.0-sm8150-subsys-m2` (RAM-booted subsystem candidate) |
| Kernel after the incident / for the successful install | `7.0.0-sm8150-panel #6` (the validated M2 `boot_a` image) |
| Rootfs | `/dev/loop0p2`, 220 G; `/boot` 450 M, 356 M free |
| UI | SXMO on sway via tinydm autologin |
| Boot guard | `/etc/deviceinfo`: `deviceinfo_flash_kernel_on_update="false"`, `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"` |
| sudo | password-gated (`(ALL) ALL`); no passwordless sudo |

## 3. Solver blocker and fix (OBSERVED)

The plain `apk add postmarketos-ui-phosh` fails:

```
ERROR: unable to select packages:
  bluez-5.87-r0:
    breaks: obexd-enhanced-5.88-r0[bluez~5.88]
```

Chain: `postmarketos-ui-phosh` → `postmarketos-base-ui-gnome` →
`gnome-bluetooth` → `obexd-enhanced` (5.88) → `bluez~5.88`, while the image
pins `bluez/bluez-libs/bluez-openrc` at 5.87 (stale exact world pins) and
already has the inconsistent `obexd-enhanced 5.88` installed. Fix: bump those
three pins to the repository version (5.88-r0) **inside the same apk
transaction**. `apk add --upgrade bluez …` was rejected as a method because it
also drags unrelated dependency upgrades (dbus-libs, libexpat, glib, …).

## 4. Package set (validated offline, then installed)

```
postmarketos-ui-phosh
gnome-text-editor nautilus gnome-console gnome-calculator
gnome-calendar gnome-clocks gnome-weather gnome-contacts
calls callaudiod chatty loupe papers gnome-system-monitor
gnome-disk-utility seahorse firefox-esr
gnome-software gnome-software-plugin-apk2
bluez=5.88-r0 bluez-libs=5.88-r0 bluez-openrc=5.88-r0
```

Validated in a byte-copy of the apk database (`/tmp/apksim*`, `apk --root …
update` + `add --simulate -vv`): 438 new, 5 upgrades (bluez trio 5.87→5.88,
dbus r0→r1), 2 removals (`polkit`, `polkit-noelogind-libs` → replaced by
`polkit-elogind`), 406.4 MiB download, +1045.6 MiB disk. Simulated plan:
[evidence/2026-11-26-phosh-prep/phosh-plan-simulated.txt](evidence/2026-11-26-phosh-prep/phosh-plan-simulated.txt).

One file conflict was **not** visible in the simulation and surfaced on the
real device: `postmarketos-ui-phosh` ships `usr/share/applications/mimeapps.list`,
which `sxmo-utils` also owns. The installer therefore uses
`apk add --force-overwrite`; the first real transaction hit the conflict (see
§7), and `apk fix --force-overwrite postmarketos-ui-phosh` repaired the file.
The file is a default-MIME-association list; the Phosh version is intended
while Phosh is the UI (`apk fix sxmo-utils` restores the SXMO one on rollback).

## 5. Session wiring (OBSERVED process tree; implemented)

The real launcher on this image is `~/.session-mode`, not tinydm's `Exec=`:

```
supervise-daemon tinydm → /usr/bin/autologin pmos tinydm-run-session (tty1)
  → sources /etc/profile + ~/.profile
     → ~/.profile (tty1 branch) starts the script named by ~/.session-mode
        → ~/.phosh-session → phosh-session → dbus-run-session → phoc
          → gnome-session --session=phosh (mobi.phosh.Shell + OSK + gsd)
```

Implemented by the installer:

* `~/.profile` gets a `phosh) echo "$HOME/.phosh-session" ;;` case
  (observed line 33 after install).
* `~/.phosh-session` exports `WLR_DRM_NO_ATOMIC=1`,
  `WLR_NO_HARDWARE_CURSORS=1`, `MOZ_ENABLE_WAYLAND=1`, `XDG_CURRENT_DESKTOP`,
  then `exec phosh-session 2> ~/.phosh-session.log`.
* `~/.session-mode` = `phosh`; tinydm default session = `phosh.desktop`
  (second, independent path).
* `postmarketos-ui-phosh-openrc` enables `greetd` on install; it is removed
  from the default runlevel (single seat, tinydm autologin already validated,
  and `greetd` would also fail because `greetd-phrog` ships
  `/etc/phrog/greetd-config.toml`, not the `/etc/greetd/config.toml` the
  service requires).
* Panel workarounds are also exported via
  `/etc/tinydm.d/env-wayland.d/50-guacamoleb-phosh.sh` for the tinydm path.
* Automatic fallback: installer restores `~/.session-mode=phone` and the SXMO
  session if Phosh does not appear within 60 s. Not triggered in this run.

## 6. Boot-partition safety

`/etc/deviceinfo` keeps `deviceinfo_flash_kernel_on_update="false"`, so the
`postmarketos-mkinitfs` trigger runs `boot-deploy` but `flash_updated_boot_parts`
returns before any `dd` ([boot-deployment-policy.md](boot-deployment-policy.md)).
The installer records and compares a 64 MiB `boot_a` fingerprint before/after
the transaction and aborts without switching the session on mismatch. All four
runs: `0e064b96d44dc9c9856f13fd6c9a6f55a0dab26776d5c1fb0022ea8589aa20c6`
(equal before/after). `/boot/boot.img` also stayed `f45f8b2a…` (no rebuild was
needed because no kernel/initramfs package changed).

## 7. Execution record (OBSERVED)

| Run (UTC) | What happened | Outcome |
|---|---|---|
| 08:41:19 | First `apk add` on the RAM-booted `subsys-m2` kernel | **Device rebooted at ~08:43** during installation (~step 353/440). SSH died. apk transaction rolled back (db still 843 packages, `installed` mtime unchanged); partial files were left on disk and `greetd` had been added to the default runlevel (removed manually). `boot_a` unchanged. |
| 08:46:47 | Retry on the validated `boot_a` M2 kernel | 1274 packages committed (2492.2 MiB), but apk exited 1: `ERROR: postmarketos-ui-phosh-34-r0: trying to overwrite usr/share/applications/mimeapps.list owned by sxmo-utils-1.18.1-r5` |
| 08:49 (repair) | `apk fix --force-overwrite postmarketos-ui-phosh` | `mimeapps.list` re-owned by `postmarketos-ui-phosh`; `apk fix --simulate` clean |
| 08:50:06 | Installer re-run with `--no-restart` | Post-install config only; exit 0; `boot_a` unchanged |
| 08:50:24 | Installer re-run with display-manager restart | `phosh`/`phoc` running; exit 0; SXMO fallback armed |
| 08:51:39 | Lock screen blanked (DPMS off) ~65 s after session start | Investigated; `gsettings set org.gnome.desktop.session idle-delay 0` applied (see §8) |
| 09:03–09:07 | Session restarted with idle-delay 0 | Screen stays on (verified >75 s), Phosh lock screen rendered, screenshot captured |

Reboot root cause: **UNTESTED/UNEXPLAINED**. pstore had a console-ramoops buffer
but no panic/Oops line in it (the boot used `quiet`); the RAM-booted
`subsys-m2` kernel is an experimental candidate and the M2 image is the
validated one. The install was completed on the M2 kernel without further
incidents. No boot partition was written at any point.

## 8. Deviations, owner notes and follow-ups

* **Unlock**: swipe up. Phosh shows its numeric "Enter Passcode" keypad first
  (bottom row: keyboard button, `0`, backspace). The account password is
  alphanumeric, so tap the **keyboard icon left of `0`** — that opens the full
  on-screen keyboard (Stevia) for the text password — then "Unlock". The agent
  could not unlock (no input injection path is configured on the phone; a raw
  `/dev/uinput` device is not udev-tagged, so phoc/libinput ignores it — tested
  and rejected). Alternatives if wanted: set a digits-only PIN for the account
  (also changes the sudo password) or `gsettings set
  mobi.phosh.shell.lockscreen require-unlock false` (swipe-only unlock).
* **Idle/blanking**: with the default `idle-delay=300`, the lock screen blanked
  the panel after ~65 s of no input (DPMS off, connector disabled, backlight
  still 1023). During bring-up the agent set
  `gsettings set org.gnome.desktop.session idle-delay 0` (never blank); the
  screen has stayed on since. To restore normal phone behaviour:
  `gsettings set org.gnome.desktop.session idle-delay 300`. Touch/keyboard
  wake was **not** independently verified (owner check needed).
* **gnome-session warnings**: `Failed to upload environment to systemd`,
  `Could not get session path for session` — expected on OpenRC/elogind
  without systemd; gnome-session falls back to its non-systemd startup and the
  session works. Also `phoc-layout-transaction: Timeout (3000ms) expired with
  1 configures pending` at startup; display renders correctly despite it.
* **phrog/greetd** are installed but unused; a phrog/greetd greeter setup is a
  possible alternative to the tinydm autologin, not needed now.
* `guacamoleb-session-fix` / `guacamoleb-powerkey` (SXMO-specific helpers from
  the device package) stay enabled. The watchdog only unblanks fb0 when no sway
  socket exists (harmless under Phosh) and the power-key daemon's SXMO hook is
  a no-op without sway. Re-tuning them for Phosh is a follow-up.
* **Subsystem availability on the M2 kernel** (OBSERVED at install time, not a
  Phosh regression): `/proc/asound/cards` is empty (no ALSA card), so
  PipeWire/WirePlumber/`pipewire-pulse` and `callaudiod` run but have no
  hardware — phosh's volume control logs `Gvc-CRITICAL … gvc_mixer_stream_get_port`
  and Calls/Chatty have no modem (`mmcli -L` → "No modems were found").
  Bluetooth `hci0` is up (not blocked), Wi-Fi SSH works, GPU `okay`, 61 modules.
  Audio and telephony need the subsystem candidate kernel
  (`build/bringup-kernel-m2/boot-subsystems-m2.img`, RAM-boot only; journal
  session 004) — a kernel/rootfs follow-up that requires its own authorization.
* **Cold boot into Phosh is UNTESTED** — the agent did not reboot the phone.
  The configuration is persistent (`~/.session-mode`, `~/.profile`,
  `~/.phosh-session`, `tinydm` in the default runlevel, `greetd` removed from
  it), so the next normal reboot is expected to start Phosh; verify then.
* **Rollback is UNTESTED**. Session-only rollback:
  `sudo sh /home/pmos/phosh-rollback.sh` (sets `~/.session-mode=phone`, tinydm
  back to `swmo.desktop`, restarts the display manager). Phosh can be restored
  by writing `phosh` to `~/.session-mode` and restarting tinydm.
* Full package removal (deliberate, separate step): see below.

```sh
printf 'phone\n' | sudo tee /home/pmos/.session-mode >/dev/null
sudo tinydm-set-session -f -s /usr/share/wayland-sessions/swmo.desktop
sudo rc-service tinydm restart
# optional, removes the desktop but keeps the bluez 5.88 pin bump:
sudo apk del postmarketos-ui-phosh gnome-text-editor nautilus gnome-console \
    gnome-calculator gnome-calendar gnome-clocks gnome-weather gnome-contacts \
    calls callaudiod chatty loupe papers gnome-system-monitor gnome-disk-utility \
    seahorse firefox-esr gnome-software gnome-software-plugin-apk2
sudo apk fix sxmo-utils    # restores sxmo-utils' mimeapps.list
```

`polkit-elogind` and the bluez 5.88 pins stay after a removal (they replaced an
already-inconsistent state; SXMO works with them).

## 9. Scripts and evidence

* Installer: [tools/userspace/install-phosh.sh](../tools/userspace/install-phosh.sh)
  (also staged on the phone at `/home/pmos/install-phosh.sh`; supports
  `--no-restart`).
* Rollback: [tools/userspace/phosh-rollback.sh](../tools/userspace/phosh-rollback.sh)
  (staged at `/home/pmos/phosh-rollback.sh`).
* Execution evidence: [docs/evidence/2026-11-26-phosh-install](evidence/2026-11-26-phosh-install/README.md)
  — the four run directories, before/after package and world lists, `boot_a`
  fingerprints, screenshot.
* Offline plan validation: [docs/evidence/2026-11-26-phosh-prep](evidence/2026-11-26-phosh-prep/README.md).
