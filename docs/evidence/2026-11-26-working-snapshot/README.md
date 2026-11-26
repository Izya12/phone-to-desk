# Working snapshot: M2 SXMO baseline (2026-11-26 05:39 UTC)

**Status: WORKING at snapshot time — OBSERVED, short test only (~30 min
uptime).** Long-run stability (hours, suspend/resume, power cycling) was not
tested; this snapshot is the current known-good fallback for further subsystem
experiments.

## What works in this state

- Boots `7.0.0-sm8150-panel` from slot A (`androidboot.slot_suffix=_a`).
- Internal DSI panel on (`card0-DSI-1 connected`, backlight 1023, no blank).
- SXMO on sway session, status bar (`sxmobar`) alive.
- Touchscreen (Synaptics S3706B), volume keys, power-button wake (dedicated
  `guacamoleb-powerkey` daemon), Bluetooth, Wi-Fi.
- Console/SSH access for maintenance.

## Backed-up artifacts

Everything is stored outside the repository under
`artifacts/backups/2026-11-26-working-m2/` (see its `README.md`):

| Artifact | SHA-256 |
| --- | --- |
| `boot_a-m2-working.img` (25 853 952 B) | `fe0896ec…` |
| `rootfs-config-snapshot.tar.gz` (54 442 610 B) | `9ca9384c…` |
| `apk-list.txt` (824 packages) | `43f67dd6…` |
| `device-state.txt` | metadata captured at snapshot time |

The full `boot_a` partition hash at snapshot time was `60d98243…` (96 MiB
partition including unused tail).

## Restore

1. `fastboot set_active a` (slot B is never written; ABL may fall back after
   failed boot counters).
2. `fastboot flash boot_a artifacts/backups/2026-11-26-working-m2/boot_a-m2-working.img`
3. `fastboot reboot`; optionally restore the rootfs config snapshot with
   `sudo tar -xzf rootfs-config-snapshot.tar.gz -C /`.

## Caveats recorded with the snapshot

- The SXMO state file `/run/user/10000/sxmo.state` can become empty and leave
  the buttons dead; `guacamoleb-session-fix` now repairs it automatically.
- Session restarts must not leave a stale sway process holding
  `/dev/dri/card0`; kill it before restarting `tinydm`.
- This baseline does not include the subsystem work (audio/SSC/modem/camera
  DT + `-subsys` kernel); that candidate remains
  `build/bringup-kernel-m2/boot-subsystems-m2.img` (sha256 `6e99ee94…`) and is
  to be tried with `fastboot boot` only.

Raw device metadata: `artifacts/backups/2026-11-26-working-m2/device-state.txt`.
