# Installation run 2026-11-20 22:01 — partial: writes done, slot activation pending

Owner instruction at 22:00: "start" — the destructive stage recorded in
[phase3-installation-plan.md](phase3-installation-plan.md) was begun. Evidence:
`artifacts/phase3-install-run/20261120-220141/` (`RUN-STATUS.txt`,
`step-A1…`, `step-A2…`, `step-B…`, `step-B2…`, `step-C…`).

## What was executed (OBSERVED)

| Time (local) | Command | Result |
|---|---|---|
| 22:01:51 | `adb -s 37d5a1f7 reboot bootloader` | fastboot up, slot `b`, `unlocked yes`, `secure yes`, battery 4326 mV |
| 22:02:12 | `fastboot -s 37d5a1f7 erase dtbo_a` | **OKAY** (`partition-size:dtbo_a` unchanged 0x1800000) |
| 22:02:19 | `fastboot -s 37d5a1f7 flash boot_a boot.img` (sha256 `220cb07f…`) | **OKAY** (`Sending 'boot_a' (26920 KB)`, `Writing 'boot_a'`) |
| 22:02:28 | `fastboot -s 37d5a1f7 flash userdata oneplus-guacamoleb.img` (sha256 `e15704ed…`) | **FAILED immediately** (`Failed to resparse` path: single ~619 MB sparse chunk, `FAILED (remote: 'unknown command')`). Userdata **not** written; ABL `getvar` state degraded afterwards |
| 22:02–22:13 | diagnosis | client resparsed image into one 619 MB chunk; ABL rejects that download; self-made sparse encoder confirmed the representation is ~619 MB; a small sparse flash to the inactive `boot_a` succeeded, proving the sparse format itself is supported |
| 22:13:31 | `fastboot -S 128M -s 37d5a1f7 flash userdata oneplus-guacamoleb.img` | **SUCCESS**: `Sending sparse 'userdata' 1/5 … 5/5 OKAY`, `Writing 'userdata' OKAY`, total 54.3 s |
| 22:14 | post-write getvars / `set_active a` | ABL session degraded: `getvar partition-size:dtbo_a` → `unknown command`, `battery-voltage` → not found; `fastboot set_active a` → **`fastboot: error: Device does not support slots`** (client-side; slot getvars unreadable). `fastboot reboot` sent |
| 22:14–22:18 | enumeration | phone re-appeared as `USB\VID_18D1&PID_D001` **"Android Composite ADB Interface"**, `adb devices` → `37d5a1f7 unauthorized`, no fastboot, no network adapter, `172.16.42.1` unreachable |

Root causes established:

1. **ABL download limit below its advertised `max-download-size`** for the
   client's single 619 MB sparse chunk → forced 128 MiB chunks (`-S 128M`) fixed
   the write. This is now mandatory in the plan.
2. **ABL fastboot state degrades after the multi-chunk sparse write** — `getvar`
   answers become inconsistent and `set_active` cannot be issued. The plan now
   requires `fastboot reboot-bootloader` (fresh session) before `set_active`.

## Current device state (as of 22:18, OBSERVED)

* `dtbo_a` — erased (upstream requirement).
* `boot_a` — pmOS Android-boot image, sha256 `220cb07f…`.
* `userdata` — pmOS combined image written, sha256 `e15704ed…` (all 5 chunks
  `OKAY`; content not read back — the ABL has no read command).
* `boot_b`, `dtbo_b`, `vbmeta_b` — untouched (Android backups intact).
* **Active slot: still `b`** (`set_active a` was never accepted).
* The phone cannot boot Android (userdata replaced) and cannot boot pmOS
  (slot A is not active), so it sits in an Android **ADB-unauthorized** state
  (no fastboot interface). It is **not** bricked: the bootloader is reachable
  with the hardware key combo; no partition is in an unknown state beyond the
  three writes above.

## The single blocking action

A **fresh fastboot session** is required; it cannot be obtained over USB from
the current state (adb is unauthorized, no fastboot interface). Owner action
(physical, on the phone):

1. Look at the screen. If a recovery/menu is shown, choose
   **Reboot to bootloader** with the Volume keys and confirm with Power.
2. Otherwise: hold **Power ~10–20 s** to force the phone off, then hold
   **Volume Up + Volume Down + Power** until *Fastboot Mode* appears.

Then the following (non-destructive except the intended slot change) will be run:

```powershell
fastboot devices                          # must list 37d5a1f7
fastboot reboot-bootloader                # force fresh ABL session
fastboot devices
fastboot getvar current-slot              # expect b
fastboot getvar slot-count                # expect 2
fastboot set_active a
fastboot getvar current-slot              # MUST answer a
fastboot reboot                           # first pmOS boot attempt
```

If `set_active a` is accepted, the first pmOS boot follows (expected: USB
gadget NCM adapter, 172.16.42.1, SSH; first boot performs the automatic rootfs
grow; see the plan §8). If it is not accepted on a clean session, stop and
report — do not improvise.

## Safety notes

* No re-flash of `boot_b`/`dtbo_b`/`vbmeta_b`; no modem/persist writes.
* A slot-B fallback (flash the pmOS boot image to `boot_b` and erase `dtbo_b`,
  making the currently active slot boot pmOS) exists and its Android payloads
  are backed up, but it is **not** part of the upstream method and requires a
  separate owner decision.
* If the device cannot be brought to a clean fastboot session at all, the
  remaining recovery path is the documented LineageOS kit procedure
  ([phase3-android-restore-plan.md](phase3-android-restore-plan.md)); EDL is
  still not relied upon.
