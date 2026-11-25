# Bootloader rehearsal — 2026-11-20

Owner permission: granted in the 2026-11-20 message ("4 — Даю разрешение на
выполнение"). Operations performed: reboot to bootloader (ABL fastboot),
read-only `getvar`/`oem` queries, `fastboot reboot` back to Android. No unlock,
no flash, no erase, no partition writes.

## Blocker and fix (host side)

The device entered fastboot as `USB\VID_18D1&PID_D00D\37D5A1F7` but Windows had
no driver bound (`Code 28`), so `fastboot devices` was empty. The staged driver in
the DriverStore was a Meta/Oculus `android_winusb.inf` (only VID 2833); Google USB
Driver r13 does not declare `PID_D00D`. The owner installed the "Android Bootloader
Interface" driver (Google, Inc., WinUSB service); afterwards:

```
37d5a1f7	fastboot
```

`Get-PnpDevice` state: Status OK, FriendlyName "Android Bootloader Interface",
Class `RealityLabsUsbDeviceClass`, Problem `CM_PROB_NONE`, service `WinUSB`,
driver provider `Google, Inc.`.

## Variables read (raw in `fastboot-session.txt`, `fastboot-getvar-all.txt`)

| Variable | Result |
|---|---|
| `current-slot` | **b** |
| `slot-count` | 2 |
| `has-slot:boot` | **yes** |
| `has-slot:dtbo` | FAILED — `GetVar Variable Not found` |
| `has-slot:vbmeta` | FAILED — `GetVar Variable Not found` |
| `product` | `msmnile` |
| `variant` | `SDM UFS` |
| `unlocked` | **yes** |
| `secure` | yes (secure boot enabled) |
| `serialno` | `37d5a1f7` (identical to the ADB serial) |
| `is-userspace` | FAILED — `GetVar Variable Not found` |
| `battery-voltage` | 4125 (mV) |
| `battery-soc-ok` | yes |
| `max-download-size` | 805 306 368 B (768 MiB) |
| `version-baseband` | empty |
| `version-bootloader` | FAILED — `unknown command` |
| `getvar all` | FAILED — `GetVar Variable Not found` |
| `partition-size:dtbo` | `0x1800000` (24 MiB) |
| `partition-size:system` | `0xD9000000` (3 640 655 872 B) |
| `partition-size:boot`, `:vbmeta`, `:vendor`, `:userdata`, `:metadata`, `:misc` | FAILED (unsupported / unknown command) |

```
oem device-info
(bootloader) Verity mode: true
(bootloader) Device unlocked: true
(bootloader) Device critical unlocked: false
(bootloader) Charger screen enabled: true
```

## Return to Android (raw in `return-to-android.txt`)

`fastboot reboot` → OKAY; ADB device present after 16 s; `sys.boot_completed=1`
after 50 s. Post-return state: `ro.lineage.version=22.2-20250504-NIGHTLY-guacamoleb`,
`ro.boot.slot_suffix=_b`, `ro.boot.verifiedbootstate=orange`,
`ro.boot.bootreason=bootloader`, battery 40 %, USB powered, 34.4 °C.

## Conclusion

Bootloader access, slot layout and OEM device state are confirmed on this unit
with the exact serial. The only plan query that this ABL does not answer is
`has-slot:dtbo` (and `has-slot:vbmeta`); the A/B nature of those partitions is
established instead from `/dev/block/by-name` (`dtbo_a`/`dtbo_b`, `vbmeta_a`/
`vbmeta_b`) and from the partition-size query above.

Host limitation recorded: a working "Android Bootloader Interface" driver
(Google, Inc., WinUSB) must stay installed for later `fastboot boot` experiments;
`getvar all` and most `partition-size:*` queries are not supported by this ABL.
