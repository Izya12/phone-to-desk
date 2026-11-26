# Phosh desktop installation plan — GM1901 (postmarketOS "Nura edge")

Date: 2026-11-26 (Asia/Yekaterinburg). Owner request: *"install Phosh with all
components for comfortable work"*. This document is the prepared, offline-verified
plan. The privileged install step itself is **not yet executed** (see §8).

Scope: userspace only (packages + display-manager session). No boot-partition
write, no flash, no slot change, no reboot. The boot path (`boot_a` image, DTB,
kernel modules) is untouched by policy and is re-verified by the installer.

## 1. Current device state (OBSERVED, 2026-11-26 ~08:20–08:30 UTC)

| Item | Value |
|---|---|
| OS | `Nura edge` (postmarketOS edge fork), `apk-tools 3.0.10-r1`, aarch64 |
| Running kernel | `7.0.0-sm8150-subsys-m2` (RAM-booted subsystem candidate, session 004) |
| Installed kernel package | `linux-postmarketos-qcom-sm8150-7.0.0-r3` (`/lib/modules/7.0.0-sm8150`) |
| Rootfs | `/dev/loop0p2`, 220 G, 4.8 G used, 204 G free; `/boot` 450 M, 356 M free |
| Packages | 843 (`apk list -I`) |
| UI today | SXMO on sway via `tinydm` autologin, session `/usr/share/wayland-sessions/swmo.desktop` |
| Display | `card0-DSI-1 connected`, backlight 1023, `/dev/dri/card0` + `renderD128` |
| Battery / thermal | 99 % Full (charger online), thermal zone 42.6 °C |
| Boot guard | `/etc/deviceinfo`: `deviceinfo_flash_kernel_on_update="false"`, `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"` |
| `boot_a` today | M2 working image, size 25 853 952 B, sha256 `fe0896ec…` (journal 2026-11-26) |
| `/boot/boot.img` | 27 660 288 B, sha256 `f45f8b2a…` (mtime 2026-11-26 06:11) |
| SSH | Wi-Fi `10.187.1.109` (key auth) — **no passwordless sudo** (`sudo -n -l`: `(ALL) ALL` password-gated; only `pstore-export-ro` is NOPASSWD) |

Consequence: the agent can do all read-only work and prepare everything, but the
install transaction needs the owner's interactive `sudo` (same pattern as
SESSION_HANDOFF §20).

## 2. Why the plain `apk add postmarketos-ui-phosh` fails today (OBSERVED)

The first solver run failed:

```
ERROR: unable to select packages:
  bluez-5.87-r0:
    breaks: obexd-enhanced-5.88-r0[bluez~5.88]
```

Root cause chain (all observed in the apk database / APKINDEX):

* `gnome-bluetooth-47.2-r0` (a dependency of `postmarketos-base-ui-gnome`, which
  `postmarketos-ui-phosh` requires) depends on `obexd-enhanced`.
* `obexd-enhanced-5.88-r0` requires `bluez~5.88`.
* The image already has `obexd-enhanced 5.88` installed **and** `bluez 5.87`
  installed with a stale exact world pin (`bluez><Q1tpIkCu…=`), i.e. the current
  system is already inconsistent; the pin blocks the upgrade that would fix it.
* `bluez-btmgmt` / `bluez-deprecated` are already 5.88 — only bluez,
  bluez-libs and bluez-openrc are pinned at 5.87.

Fix used in the plan: bump those three pins to the repository version (5.88-r0)
**inside the same apk transaction** as the Phosh install. A plain
`apk add --upgrade` was rejected as a method because it also drags unrelated
dependency upgrades (dbus-libs, libexpat, libeconf, glib, …) in the same step.

## 3. Validated package plan (OBSERVED, offline simulation)

Method: a byte-copy of the device apk database (`/etc/apk` + `/lib/apk/db/installed`
+ index cache) under `/tmp/apksim*`, `apk --root <copy> update`, then
`apk --root <copy> add --simulate -vv <set>`. This never touches the live
database. Full simulated plan: [evidence](evidence/2026-11-26-phosh-prep/phosh-plan-simulated.txt).

Transaction (one `apk add`):

```
postmarketos-ui-phosh
gnome-text-editor nautilus gnome-console gnome-calculator
gnome-calendar gnome-clocks gnome-weather gnome-contacts
calls callaudiod chatty loupe papers gnome-system-monitor
gnome-disk-utility seahorse firefox-esr
gnome-software gnome-software-plugin-apk2
bluez=5.88-r0 bluez-libs=5.88-r0 bluez-openrc=5.88-r0
```

Simulated result:

| Metric | Value |
|---|---|
| New packages | 438 |
| Upgraded | 5 — `bluez`, `bluez-libs`, `bluez-openrc` (5.87→5.88), `dbus`, `dbus-daemon-launch-helper` (1.16.4-r0→r1) |
| Removed | 2 — `polkit`, `polkit-noelogind-libs` (replaced by `polkit-elogind` + `polkit-elogind-libs`, the elogind build the Phosh stack requires) |
| Download | 406.4 MiB |
| Disk after | +1045.6 MiB (final 1274 packages, 2492.2 MiB installed) |
| Solver errors | none |

Key components pulled in: `phosh 0.59.0`, `phoc 0.59.0`, `phosh-session`,
`gnome-session 48.0`, `gnome-settings-daemon 51.1`, `gnome-control-center 51.1`,
`stevia` (OSK, provides the `phosh-osk-stub` virtual), `feedbackd`,
`xdg-desktop-portal-phosh`, `postmarketos-base-ui-gnome(-mobile)`,
`postmarketos-usb-moded`, `greetd` + `greetd-phrog`, GNOME apps listed above.

## 4. Session wiring decision (OBSERVED process tree and scripts)

The effective launcher on this image is **not** tinydm's `Exec=` line. Observed
process tree:

```
supervise-daemon tinydm → /usr/bin/autologin pmos tinydm-run-session (tty1)
  → /bin/sh /bin/tinydm-run-session
     sources /etc/profile and ~/.profile
     → ~/.profile (tty1 branch) starts the script named by ~/.session-mode
        → /home/pmos/.sxmo-session → sxmo_swayinit.sh → sway
```

`~/.profile` blocks inside the session script, so `tinydm-run-session` never
reaches its own `Exec=` (`swmo.desktop`). The real session selector is
**`~/.session-mode`** (values today: `phone`, `desktop-labwc`, `desktop-sway`,
`shell`; see the header comment of `~/.profile`).

Plan therefore:

* Add a `phosh` mode to `~/.profile` (`phosh) echo "$HOME/.phosh-session" ;;`).
* Create `~/.phosh-session`: exports the panel workarounds, then
  `exec phosh-session` (→ `phoc` + `gnome-session --session=phosh`, required
  components `mobi.phosh.Shell`, `sm.puri.OSK0` (Stevia), gsd components).
  `phosh-session` starts its own dbus session via `dbus-run-session` when none
  is present, so tinydm's profile path needs no dbus change.
* Also point the tinydm default session at `phosh.desktop` as a second,
  independent path (`tinydm-set-session`), so both launchers agree.
* `postmarketos-ui-phosh-openrc` post-install runs `rc-update add greetd default`.
  The phone is single-seat and already uses tinydm autologin; greetd would fight
  it for the seat and its `required_files=/etc/greetd/config.toml` is not
  provided by `greetd-phrog` (it ships `/etc/phrog/greetd-config.toml`), so the
  installer removes greetd from the default runlevel. The packages stay.
* Panel workarounds: `WLR_DRM_NO_ATOMIC=1` and `WLR_NO_HARDWARE_CURSORS=1`
  (the command-mode DSI panel freezes on the wlroots atomic path and renders the
  cursor plane as a stripe — same reason the SXMO session sets them) plus
  `MOZ_ENABLE_WAYLAND=1`. They are exported from `~/.phosh-session` and, as a
  second path, from `/etc/tinydm.d/env-wayland.d/50-guacamoleb-phosh.sh`.
* `guacamoleb-session-fix` and `guacamoleb-powerkey` (SXMO-specific OpenRC
  helpers from the device package) stay enabled: the watchdog only unblanks
  fb0 when no sway socket exists, and the power-key daemon's SXMO hook is a
  harmless no-op without sway. Re-tuning them is a follow-up, not part of the
  install.
* Fallback: `~/.session-mode` back to `phone` (and tinydm back to
  `swmo.desktop`), done by `tools/userspace/phosh-rollback.sh`; also automatic
  inside the installer if Phosh does not come up within 60 s.

## 5. Boot-partition safety

* `/etc/deviceinfo` keeps `deviceinfo_flash_kernel_on_update="false"`, so the
  `postmarketos-mkinitfs` trigger runs `boot-deploy` but `flash_updated_boot_parts`
  returns before any `dd` (policy: [docs/boot-deployment-policy.md](boot-deployment-policy.md)).
  The trigger **will** rebuild `/boot/initramfs` and `/boot/boot.img` (with the
  protected stage-a DTB) — a rootfs-only write, no partition write.
* The installer reads a 64 MiB fingerprint of `boot_a` before and after the apk
  transaction and aborts (exit 2, session not switched) if it changed.
* The current `/boot/boot.img` (M2, `f45f8b2a…`) is recorded before/after in the
  run log; the validated `boot_a` content stays in
  `artifacts/backups/2026-11-26-working-m2/boot_a-m2-working.img` (`fe0896ec…`).
* Known live backup copies on the device: `/home/pmos/boot_a-backup.img`,
  `/home/pmos/boot_a-rollback.img`, `ufs-production-*.img`.
* No reboot is performed by the installer; the display manager is restarted
  instead.

## 6. Execution (owner, one interactive command)

The scripts are already staged on the phone at
`/home/pmos/install-phosh.sh` and `/home/pmos/phosh-rollback.sh` (mode 644,
syntax-checked with the phone's `busybox ash`).

```sh
# from the PC (key auth, Wi-Fi SSH) — the owner types this:
ssh pmos@10.187.1.109
sudo sh /home/pmos/install-phosh.sh   # ~406 MiB download, one apk transaction
# ...or configure only and start Phosh later (reboot / DM restart):
sudo sh /home/pmos/install-phosh.sh --no-restart
```

The script logs to `/home/pmos/phosh-install/<UTC-stamp>/install.log` and prints
progress. Exit codes: `0` Phosh running, `1` preflight, `2` `boot_a` changed
(session not switched), `3` Phosh failed (SXMO restored automatically).

Then, read-only verification from the PC (agent):

```sh
apk list -I | wc -l                                   # expect 1274
cat /home/pmos/.session-mode                          # phosh
readlink -f /var/lib/tinydm/default-session.desktop   # phosh.desktop
rc-status default | grep -E 'tinydm|greetd'           # tinydm started, no greetd
pgrep -x phosh; pgrep -x phoc
cat /home/pmos/.phosh-session.log                     # session stderr, empty is good
sha256sum -c /home/pmos/phosh-install/<stamp>/boot-a-*.sha256
```

## 7. Rollback

Session-only rollback (keeps packages, reversible):

```sh
sudo sh /home/pmos/phosh-rollback.sh   # ~/.session-mode -> phone, tinydm -> swmo.desktop, restart
```

Equivalent manual steps: `printf 'phone\n' > /home/pmos/.session-mode`,
`sudo tinydm-set-session -f -s /usr/share/wayland-sessions/swmo.desktop`,
kill the phosh/phoc/phosh-session processes, `sudo rc-service tinydm restart`.

Full package removal (deliberate, separate step; not automatic):

```sh
sudo tinydm-set-session -f -s /usr/share/wayland-sessions/swmo.desktop
sudo rc-service tinydm restart
sudo apk del postmarketos-ui-phosh gnome-text-editor nautilus gnome-console \
    gnome-calculator gnome-calendar gnome-clocks gnome-weather gnome-contacts \
    calls callaudiod chatty loupe papers gnome-system-monitor gnome-disk-utility \
    seahorse firefox-esr gnome-software gnome-software-plugin-apk2
```

Package-state notes on a full removal: `polkit-elogind` stays (its `polkit`
predecessor was removed by the install), the bluez 5.88 pin bump stays (it is
strictly better than the previous inconsistent 5.87 pin and is required by the
already-installed `obexd-enhanced`), and `greetd` may stay installed. A return to
SXMO does not depend on any of those.

## 8. Status and risks

**Status: PREPARED, NOT EXECUTED.** Depends on the owner's interactive sudo
(password-gated by design; see §1). After execution this section is replaced by
the OBSERVED result and a journal entry.

| Risk | Assessment / mitigation |
|---|---|
| `polkit` → `polkit-elogind` swap | Expected on pmOS/elogind; SXMO's `/etc/polkit-1/rules.d/00-sxmo.rules` remains. If SXMO behaves oddly after rollback, this is the first suspect. |
| `postmarketos-usb-moded` takes over USB gadget | USB networking (`172.16.42.1`) may change/stop; the install runs over Wi-Fi SSH, which stays available. Re-check USB SSH after the first reboot. |
| `/boot` regenerated by mkinitfs trigger | No flash (deviceinfo guard); `/boot/boot.img` is rebuilt with the stage-a DTB and is **not** what should be flashed later (M2 image is authoritative). |
| Phosh/wlroots on the command-mode DSI panel | Untested at runtime; workarounds are pre-set. If the panel stays black, the installer falls back to SXMO automatically and keeps the tinydm log. |
| Touch/scale | `phoc` drives the touchscreen directly; scale/UI density may need a follow-up `gsettings` tweak after the first look. |
| Sensors | Already FAILED (hexagonrpcd) before this change; not a Phosh regression. |
| Install size | +1.05 GiB of 204 GiB free — no constraint. |
| `dbus` r0→r1 and bluez 5.87→5.88 running-system changes | Services are not restarted by apk; the session restart at the end loads the new libs. Bluetooth keyboards must be re-checked after the switch. |

Evidence directory: [docs/evidence/2026-11-26-phosh-prep](evidence/2026-11-26-phosh-prep/README.md).
