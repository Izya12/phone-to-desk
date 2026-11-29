# 2026-11-26 — second spontaneous reboot and post-reboot Phosh failure

The phone rebooted by itself while in use at ~10:00 UTC (owner report), then the
Phosh session did not come back; the agent recovered it over Wi-Fi SSH.

## Evidence in this directory

| File | What it is |
|---|---|
| `reboot2-dmesg.txt` | `dmesg` of the boot after the reboot (10:00 UTC). Contains **10 `arm-smmu … Unhandled context fault`** entries at ~1.38 s and a `[dpu error]… frame done timeout` at 8.9 s. |
| `reboot2-pmsg-ramoops.txt` | Bootloader/initramfs pmsg log of this boot: ext4 **`recovering journal`** and `Clearing orphaned inode …` → the previous shutdown was **unclean** (hard reset/power loss, not a clean reboot). |
| `reboot2-console-ramoops.txt` | Console ramoops of this boot; ends at "Switching root" after 5 s, no panic/Oops line (boot uses `quiet`). |
| `reboot2-tinydm-old.log` | Tail of the pre-reboot session log: it ends with Firefox's `[GFX1-]: Detect DeviceReset DeviceResetReason::RESET …` — a GPU/WebRender device reset just before the reboot. |
| `after-reboot3.png` | Recovered Phosh lock screen at 10:06 UTC after the fix (screen on, session alive). |

## Why the session did not start after the reboot (OBSERVED)

`plymouthd` (boot splash, pid 174) was still alive and kept `/dev/dri/card0`
and the DRM master. phoc then logged:

```
connector DSI-1: Failed to set DPMS property: Permission denied
```

and gnome-session/phosh never came up (repeated session respawns, one attempt
also failed with `No backend was able to open a seat` — seatd not ready yet).

## Fixes applied

1. Killed the lingering `plymouthd`.
2. New OpenRC service `guacamoleb-phosh-prep`
   ([tools/userspace/guacamoleb-phosh-prep.initd](../../../tools/userspace/guacamoleb-phosh-prep.initd)):
   runs before `tinydm` and kills a lingering `plymouthd`. Added to the default
   runlevel.
3. `rc_need=seatd` appended to `/etc/conf.d/tinydm`, so the session starts only
   after seatd (phoc uses libseat/seatd).

After that the clean restart sequence stopped tinydm, killed the leftover
phosh/phoc/stevia/autologin processes and started tinydm; the session came up
(phosh/phoc/stevia/gnome-session running, panel on).

## Open issue

The reboot itself is a kernel/GPU-level event (IOMMU context faults, DPU frame
done timeout, Firefox GPU device reset). Capturing a real panic log needs a
non-quiet console or persistent pstore dmesg record; that is the next
investigation step if it repeats.