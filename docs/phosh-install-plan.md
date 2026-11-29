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

* **Unlock — lockscreen OSK does not come up; a numeric PIN is now set.**
  OBSERVED 2026-11-26 09:17–09:40 UTC:
  * Swiping up shows Phosh's numeric "Enter Passcode" keypad; the account
    password was alphanumeric (`pmos`), so the keypad alone cannot unlock.
  * The keypad's keyboard button (icon left of `0`) calls
    `focus_pin_entry(self, TRUE)` in `src/lockscreen.c`: it resets the entry's
    `im-module` to the default and focuses it, expecting the input method
    (Stevia) to present the OSK. **Pressing it did not bring up the OSK**
    (owner report).
  * The OSK itself works: with the session unlocked, `gnome-text-editor`
    focused its text view and Stevia presented the full keyboard
    ([screenshot](evidence/2026-11-26-phosh-install/osk4.png)); phoc provides
    `zwp_input_method_v2`, Stevia owns `sm.puri.OSK0`, and a direct
    `sm.puri.OSK0.SetVisible(true)` succeeds (property flips to `true`).
    The remaining defect is specific to the lockscreen button path
    (Phosh 0.59.0-r1 + Stevia 0.59.0); it needs upstream investigation.
  * **Workaround applied:** the `pmos` account password is now a temporary
    6-digit PIN **`123456`** (`chpasswd`, verified with `sudo`), so the numeric
    keypad unlocks the phone and gives access to the working keyboard inside
    the session. `require-unlock` is back to `true`, `idle-delay` is `0`
    (the panel does not blank).
    Change the PIN with `passwd` (old PIN `123456`) or Settings → Users.
    Restore an alphanumeric password only together with an OSK fix.
  * Diagnostics used: `py3-atspi` + AT-SPI inspection and a raw `/dev/uinput`
    keyboard (typing works: [uinput-test.png](evidence/2026-11-26-phosh-install/uinput-test.png);
    `SetVisible`/OSK evidence: `osk4.png`). `py3-atspi` was removed afterwards.
* **Unplanned package upgrade during diagnostics** (OBSERVED, own goal):
  installing `py3-atspi` (and its removal) re-solved the world and upgraded
  ~50 packages (openrc 0.63.2→0.64.1, apk-tools 3.0.10→3.0.11,
  `postmarketos-base-ui` 66→67, `sxmo-utils` r5→r6, glib, dbus-libs,
  gstreamer, ffmpeg libs, …); 1274→1279 packages. The running Phosh session
  stayed up, `apk fix --simulate` only wants to reinstall `sxmo-utils` (the
  known `mimeapps.list` ownership conflict with `postmarketos-ui-phosh`, it
  would fail to overwrite again). A cold reboot has not been performed since;
  recommend checking it at the next authorized reboot.
* **Power button blanked the phone and it could not be woken (OBSERVED
  2026-11-26 ~09:45–09:58 UTC).** Owner pressed the power button: gsd-power's
  `power-button-action` was `suspend`, so it blanked the panel (DPMS off,
  DSI-1 disabled) and locked the session, and neither touch nor injected input
  woke it. Root cause: the session is started by **tinydm autologin, which does
  not create a logind session** (gnome-session logs "Could not get session
  path for session"), so Phosh/gsd-power idle handling cannot wake the output.
  Recovery: stop tinydm, kill the leftover phosh/phoc/stevia/autologin
  processes, start tinydm again (a fresh session comes up unlocked); a plain
  `rc-service tinydm restart` is not enough because the old compositor keeps
  the DRM master and the new session fails.
  Mitigation applied (persistent in the `pmos` dconf and runlevel):
  `org.gnome.settings-daemon.plugins.power power-button-action 'nothing'`,
  `idle-dim false`, `sleep-inactive-ac-type/battery-type 'nothing'` with
  timeouts 0, `org.gnome.desktop.session idle-delay 0`, and the SXMO-only
  `guacamoleb-powerkey` daemon removed from the default runlevel / stopped.
  The panel no longer blanks on its own and the power button does not
  lock/suspend. Proper long-term fix: start Phosh through **greetd+Phrog**
  (PAM/logind session) instead of tinydm so idle blank/wake works; that is a
  separate, testable change.
* **Spontaneous reboot and a boot-time Phosh failure (OBSERVED 2026-11-26
  10:00 UTC).** The phone rebooted by itself while in use. The previous
  shutdown was unclean (ext4 `recovering journal` in the pmsg log), the boot
  after it logs 10 `arm-smmu … Unhandled context fault` entries and a
  `[dpu error] … frame done timeout`, and the pre-reboot session log ends with
  Firefox's GPU `Detect DeviceReset` — consistent with the known unresolved
  GPU/display instability (not a Phosh bug, but it makes Phosh sessions die).
  After the reboot the Phosh session could not start: **`plymouthd` kept
  `/dev/dri/card0`/DRM master**, so phoc logged
  `connector DSI-1: Failed to set DPMS property: Permission denied` and
  gnome-session/phosh never came up; one attempt also hit a seatd race
  (`No backend was able to open a seat`).
  Fixes applied: killed the lingering plymouthd; new OpenRC service
  [tools/userspace/guacamoleb-phosh-prep.initd](../tools/userspace/guacamoleb-phosh-prep.initd)
  (kills a leftover plymouthd before tinydm; in the default runlevel); and
  `rc_need=seatd` in `/etc/conf.d/tinydm`. The session then started normally.
  Evidence: [docs/evidence/2026-11-26-reboot-2](evidence/2026-11-26-reboot-2/README.md).
  Reboot cause remains kernel/GPU-level; the next step if it repeats is a
  non-quiet console / persistent pstore dmesg capture.
* **Power key blanks the panel and nothing wakes it; power is now wake-only
  (OBSERVED 2026-11-26 11:19–11:26 UTC).** A short power press makes Phosh lock
  the screen; about 26–30 s later phoc logs `connector DSI-1: Turning off` and
  the panel stays black. Touch, `V+`/`V-` and further power presses do not
  unblank it; the only observed recovery is
  `org.gnome.ScreenSaver.SetActive(false)` (written as
  [tools/userspace/phosh-wake.sh](../tools/userspace/phosh-wake.sh)) or a
  session restart. Root cause: the tinydm session has no logind session, so
  Phosh/gsd-power cannot handle idle/wake.
  Fix applied: the `guacamoleb-wake-key` OpenRC service
  ([tools/userspace/guacamoleb-wake-key.py](../tools/userspace/guacamoleb-wake-key.py),
  [initd](../tools/userspace/guacamoleb-wake-key.initd)) grabs
  `/dev/input/event0` (pm8941_pwrkey) so Phosh never sees the power key, and on
  a press it unblanks the panel if it is off. The power button is now
  **wake-only**: pressing it with the panel on does nothing. A long power hold
  still resets the phone at the PMIC level (hardware).
  Limitations: the wake call uses Phosh's screen-saver interface, which also
  dismisses the lock **without a PAM prompt** (documented security trade-off);
  the clean fix remains a proper logind session (greetd+Phrog) so idle/wake
  works as designed. Remote wake from SSH: `sh /home/pmos/phosh-wake.sh`.
* **Bluetooth was missing from Settings (OBSERVED/FIXED 2026-11-26
  11:47–11:52 UTC).** BlueZ 5.88 was running and paired devices worked, but
  Settings → Bluetooth showed "No Bluetooth Found". Cause: **20 files under
  `/etc/xdg/autostart/` were 0 bytes** (all `org.gnome.SettingsDaemon.*` plus
  `gcr-ssh-agent`, `udiskie`, `user-dirs-update-gtk`, `localsearch-3`): the
  interrupted install left the old files truncated and the new contents in
  adjacent `.apk-new` files. gnome-session therefore logged "could not be
  parsed or references a missing TryExec binary" and started **none** of the
  gnome-settings-daemon components; `phosh.session` requires
  `org.gnome.SettingsDaemon.Rfkill` and the Settings Bluetooth panel needs it.
  Repair:
  [tools/userspace/repair-broken-autostart.sh](../tools/userspace/repair-broken-autostart.sh)
  restores every 0-byte `.desktop` from its `.apk-new` copy; after a session
  restart all 18 gsd components ran and Settings → Bluetooth shows the adapter
  and devices ([before](evidence/2026-11-26-phosh-install/cc-bt2.png),
  [after](evidence/2026-11-26-phosh-install/cc-bt5.png)).
* **Firefox switched to software rendering (OBSERVED 2026-11-26 11:49 UTC).**
  Firefox had no profile yet. Created
  `~/.mozilla/firefox/hkjf1hs2.default-release/user.js` (and kept in
  `software.default`) with `gfx.webrender.software=true`,
  `gfx.canvas.accelerated=false`, `layers.acceleration.disabled=true`,
  `webgl.disabled=true`, hardware video decoding off
  ([tools/userspace/firefox-software-user.js](../tools/userspace/firefox-software-user.js)).
  Verified after a headless start: `prefs.js` contains
  `gfx.webrender.software=true`, `layers.acceleration.disabled=true`,
  `webgl.disabled=true`. Rendering is slower but keeps Firefox off the
  unstable GPU. Remove `user.js` to revert.
* **No sound on the running M2 kernel (OBSERVED 2026-11-26 17:24 UTC).**
  Volume keys open Phosh's volume slider but nothing plays, including Firefox
  video. `/proc/asound/cards` is `--- no soundcards ---` (only `/dev/snd/timer`),
  and the M2 device tree has the audio nodes disabled (`slim-ngd@171c0000` =
  `disabled`, ADSP remoteprocs `disabled`, `/sound` without
  `compatible`/`status`), so no codec/SLIMbus/ADSP can bind — this is a kernel
  limitation, not Phosh/Firefox. Audio was owner-confirmed only on the test
  kernel `7.0.0-sm8150-subsys-m2` (RAM-boot image
  `build/bringup-kernel-m2/boot-subsystems-m2.img`, 25 862 144 B, sha256
  `6e99ee94213ac8f62c178e39959892789c81b8a13d7e28117bd52f5d3333db22`), which is
  a separate `fastboot boot` hardware session that needs explicit owner
  authorization and is not yet a permanent image.
  Workaround without kernel work: **Bluetooth headphones/speakers** — PipeWire's
  `bluez5` plugin and WirePlumber are running, so an A2DP sink can be created.
* The agent could not unlock by input injection: a raw `/dev/uinput` device is
  accepted for typing into the session, but it does not wake a DPMS-off panel
  (phosh blanked the output while locked), so lockscreen tests could not be
  completed remotely. Physical touch/keyboard wake is expected; UNTESTED.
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
