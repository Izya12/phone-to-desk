# Fix v1 test — WCN3990 Bluetooth comes up and scans (2026-11-21)

Owner authorized the fix test (flash `boot_a` + reboot). This document records
the operation, the evidence and the remaining follow-ups.
Predecessor: [`phase2-padrx-results.md`](phase2-padrx-results.md) (root cause).

Labels: **OBSERVED**, **UPSTREAM**, **INFERRED**.

---

## 1. Change under test (one variable)

The bt3 DTB gave `serial@c8c000` a TLMM GPIO46 wake interrupt while providing
only a `default` pinctrl state. At probe the wake-IRQ request muxes GPIO46 (UART
RX) to the GPIO function, and the pinctrl core then treats every
`geni_se_resources_on()` re-apply as a no-op, so RX stayed disconnected.

Fix v1 removes the second (`&tlmm 46`) interrupt only; the plain GIC SPI 585
interrupt remains. Matches the working OnePlus 7 Pro DT.

- Builder: `tools/phase3/build_bt_dtb_fix.py`
- DTB: `artifacts/pmos/2026-11-21-bt/fix/bt-fix1.dtb`
  (98,509 B, SHA-256 `cca0e95e706f45939e3696840bdde0dbf7dd986f114911b9f2b32efab59fda40`)
- Boot image: `artifacts/pmos/2026-11-21-bt/fix/ufs-production-bt4.img`
  (27,566,080 B, SHA-256 `8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b`),
  built from the verified upstream baseline `220cb07f…`; vmlinuz, initramfs and
  cmdline byte-identical, only the appended DTB replaced.

## 2. Operation (OBSERVED)

| Step | Result |
| --- | --- |
| Preflight | `boot_a` = `/dev/sde11`, PARTNAME `boot_a`, 100,663,296 B; current head = bt3 `cd8e37cd…`; rollback head = production `f94d801f…`; battery 79 %, 24 °C |
| Upload | image copied to `/home/pmos/ufs-production-bt4.img`, remote SHA-256 verified `8efce55f…` |
| Write | `dd if=… of=/dev/sde11 bs=4096 conv=fsync` — 6730/6730 records, 147.2 MB/s, rc 0; `sync` rc 0 |
| Read-back | `head -c 27566080 /dev/sde11 | sha256sum` = `8efce55f…` → `READBACK_OK` |
| Reboot | owner-authorized; SSH back at uptime 11 s, new boot, `boot_a` head hash verified `8efce55f…` |

## 3. Result: controller boots, firmware loads, radio works (OBSERVED)

Boot dmesg:

```
Bluetooth: hci0: setting up wcn399x
Bluetooth: hci0: QCA Product ID   :0x0000000a
Bluetooth: hci0: QCA SOC Version  :0x40010224
Bluetooth: hci0: QCA ROM Version  :0x00001001
Bluetooth: hci0: QCA Patch Version:0x00006699
Bluetooth: hci0: QCA controller version 0x02241001
Bluetooth: hci0: QCA Downloading qca/crbtfw21.tlv
Bluetooth: hci0: QCA Downloading qca/crnv21.bin
Bluetooth: hci0: QCA setup on UART is completed
Bluetooth: MGMT ver 1.23
```

- `dmesg | grep -c "tx timeout"` = **0** (previously 4 per cycle, every cycle).
- `QCA setup on UART is completed` = **2** (normal: the HCI device is set up
  once at boot and again when the controller is opened).
- One benign line `Frame reassembly failed (-84)` appears before the version
  read (ROM noise before the first valid frame); it does not affect setup.
- `hciconfig -a` after `hciconfig hci0 up`: **UP RUNNING**, Qualcomm (29),
  HCI 5.1, LMP 5.1, `RX bytes 2488 … events 229 errors 0`.
- `btmgmt info`: `powered connectable discoverable bondable le`, current
  settings after `btmgmt le on`: `powered br/edr le ll-privacy`.
- **Functional proof:** `btmgmt find` (12 s LE discovery) reported 8+ advertisers,
  including named devices:
  - `E4:48:6F:25:E5:15` … `Buds3 Pro` (RSSI −86)
  - `78:3B:B3:54:0D:3C` … `Buds3 Pro пользователя Дмитрий` (RSSI −82)
  - several unnamed LE advertisers with RSSI −41…−96
- Pinmux after fix: all four pins owned by `c8c000.serial`, function `qup13`;
  the old `msmgpio 46` wake IRQ line is gone from `/proc/interrupts`
  (IRQ 128 is now an unrelated PDC `dp_hs_phy_irq`).

**Conclusion:** the WCN3990 is healthy; the Bluetooth radio receives and
transmits. The whole investigation's failure was the RX pad muxed to GPIO by
our own DTB. Root cause CONFIRMED by repair.

## 4. Remaining follow-ups (not blockers)

1. **Bluetooth address.** The controller reports `02:00:37:F5:BA:28` (locally
   administered, no NVM address). For a stable public address, derive one from
   the factory Wi-Fi MAC in `persist/wlan_mac.bin` and apply it with
   `btmgmt public-addr` (the OnePlus 7 Pro port does exactly this with a udev
   rule + oneshot service). Needed for tidy desktop integration, not for radio
   operation.
2. **BlueZ service.** `hciconfig`/`btmgmt` are present, but there is no
   `bluetooth` init script/service running (the earlier audit found none). For
   GNOME/Phosh pairing, enable `bluetoothd` and add the address rule.
3. **Wake-up capability.** Fix v1 removed the wake IRQ. If suspend wake-on-BT
   is wanted, adopt the reference pattern instead: add a `qup-uart13-sleep`
   state (`function = "gpio"`) and `pinctrl-names = "default", "sleep"` before
   restoring the second interrupt (flame/vayu/hotdog do this). That is a
   separate, later change; do not combine it with this verified fix.
4. **Production path.** `tools/phase3/build_bt_dtb_fix.py` is now the DTB
   builder to use for the BT-enabled boot image; `build_bt_dtb2.py` is kept as
   the historical (buggy) variant and must not be used.
5. **Wi-Fi** remains a separate, unresolved subsystem (MPSS/WLFW path); this
   test did not touch it.

## 5. Artifacts

`artifacts/bt-investigation/2026-11-21-fix1/`:
`preflight.txt`, `flash-fix1.sh`, `flash-console.txt`, `post-boot.txt`,
`hci-up.txt`, `le-scan.txt`, `verify-pins-scan.txt` (probe attempt for pin
registers in the post-boot session returned no records — a kprobe-recording
quirk of the 8-argument `vfs_read` probe; the functional evidence supersedes
it), plus the local copy of the candidate image in
`artifacts/pmos/2026-11-21-bt/fix/`.

Rollback remains available: `/home/pmos/boot_a-rollback.img` (production head
`f94d801f…`) and the bt3 image `cd8e37cd…` held offline.
