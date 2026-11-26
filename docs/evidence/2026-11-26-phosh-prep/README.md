# 2026-11-26 — Phosh install preparation (offline)

Owner request: install Phosh with all components for comfortable work (recorded
in [docs/phosh-install-plan.md](../../phosh-install-plan.md)).

Status: **PREPARED** — the offline plan and scripts for the install that was
then executed on 2026-11-26 08:50 UTC. Execution result, deviations and the
lock-screen screenshot: [docs/phosh-install-plan.md](../../phosh-install-plan.md)
and [evidence/2026-11-26-phosh-install](../2026-11-26-phosh-install/README.md).

## What was observed / verified in this preparation

1. **Device reachable and unchanged** (Wi-Fi SSH, read-only): kernel
   `7.0.0-sm8150-subsys-m2`, `Nura edge`, 843 packages, `card0-DSI-1 connected`,
   battery 99 % Full, tinydm session `swmo.desktop`, `/etc/deviceinfo` no-flash
   guard present.
2. **Solver blocker found**: `postmarketos-ui-phosh` → `postmarketos-base-ui-gnome`
   → `gnome-bluetooth` → `obexd-enhanced 5.88` → `bluez~5.88`, while the image
   pins `bluez 5.87` (and already has the inconsistent `obexd-enhanced 5.88`).
3. **Offline resolution validated**: apk database copy under `/tmp/apksim3`
   (`apk --root … update` + `add --simulate -vv`) resolves with bluez bumped
   inside the same transaction:
   * 438 new packages, 5 upgrades (bluez trio 5.87→5.88, dbus r0→r1),
     2 removals (polkit → polkit-elogind), 406.4 MiB download,
     +1045.6 MiB disk, final 1274 packages / 2492.2 MiB.
   * Full simulated plan: [phosh-plan-simulated.txt](phosh-plan-simulated.txt).
4. **Session wiring inspected from package contents and the live process tree**:
   `postmarketos-ui-phosh-openrc.post-install` runs `rc-update add greetd default`;
   `phosh.desktop` `Exec=phosh-session` → `gnome-session` `phosh.session`.
   The live tree shows the real launcher on this image:
   `supervise-daemon tinydm → autologin → tinydm-run-session → sources ~/.profile
   → ~/.profile (tty1 branch) starts the script named by ~/.session-mode
   (.sxmo-session today)`; tinydm's own `Exec=` is never reached because the
   profile branch blocks. Plan: add a `phosh` mode (`~/.phosh-session`), switch
   `~/.session-mode`, keep tinydm, disable greetd, SXMO session as fallback.
5. **Installer and rollback scripts written and staged on the phone**
   (`/home/pmos/install-phosh.sh`, `/home/pmos/phosh-rollback.sh`, busybox-ash
   syntax-checked): [tools/userspace/install-phosh.sh](../../../tools/userspace/install-phosh.sh),
   [tools/userspace/phosh-rollback.sh](../../../tools/userspace/phosh-rollback.sh).

## Commands used (read-only on the device)

```sh
# device state
cat /etc/os-release; uname -r; apk list -I | wc -l; df -h / /boot
cat /etc/deviceinfo; readlink -f /var/lib/tinydm/default-session.desktop
ls /dev/dri; cat /sys/class/drm/card0-DSI-1/status
sudo -n -l                                  # proves sudo is password-gated

# offline apk-db copy (does not touch the live database)
mkdir -p /tmp/apksim3/{etc/apk,lib/apk/db,var/cache/apk}
cp -a /etc/apk/. /tmp/apksim3/etc/apk/
cp -a /lib/apk/db/installed /lib/apk/db/triggers /tmp/apksim3/lib/apk/db/
apk --root /tmp/apksim3 update
apk --root /tmp/apksim3 add --simulate --no-interactive -vv \
    postmarketos-ui-phosh <apps> bluez=5.88-r0 bluez-libs=5.88-r0 bluez-openrc=5.88-r0
```

No reboot, no service restart, no partition access, no package change on the
device during this preparation.
