# Phase 3 wireless deployment plan — GM1901 (guacamoleb)

Prepared 2026-11-21 from a read-only audit of the running system and offline
analysis of the stock Android artifacts. Labels: OBSERVED / INFERRED / UNTESTED.

## Audit summary

### Kernel — OBSERVED, complete
`CONFIG_BT=m`, `BT_HCIUART=m` + `BT_HCIUART_QCA=y` + `BT_HCIUART_SERDEV=y`,
`BT_QCA=m`, `BT_HIDP=m`, `BT_RFCOMM=m`, `BT_BREDR=y`, `BT_LE=y`;
`ATH10K=m` + `ATH10K_SNOC=m`; `QCOM_QMI_HELPERS=y`, `QRTR=m`, `RPMSG_QCOM_GLINK_SMEM=m`,
`REMOTEPROC=y`, `QCOM_SMEM/SMP2P/SMD_RPM=y`.

Every module needed is present under `/lib/modules/7.0.0-sm8150`: `btqca`,
`hci_uart`, `bluetooth`, `rfcomm`, `hidp`, `ath10k_core`, `ath10k_snoc`,
`cfg80211`, `mac80211`, `qcom_q6v5_pas`, `qcom_pd_mapper`, `qcom_glink_smem`,
`qcom_common`, `qcom_sysmon`, `qcom_pil_info`, `qcom_q6v5`, `qrtr`.
`qrtr_smd` is absent, which only matters for SMD transports; WCN3990 uses SNOC.

### Wi-Fi — no device-tree change required
**OBSERVED.** The live device tree already contains `/soc@0/wifi@18800000` with
`compatible = "qcom,wcn3990-wifi"`, **`status = okay`**, `memory-region`, `iommus`,
`cxo`/`qdss` clocks, interrupts and all four supplies
(`vdd-0.8-cx-mx`, `vdd-1.8-xo`, `vdd-1.3-rfa`, `vdd-3.3-ch0`). Node probe needs
no DT edit.

**OBSERVED missing pieces:** no `/lib/firmware/qcom` (modem PAS images), and the
WLAN firmware tree holds only generic `.zst` blobs (`board-2.bin.zst`,
`firmware-5.bin.zst`, `wlanmdsp.mbn.zst`), no OnePlus board data.
`remoteproc0` = `modem`, state **offline**.

**OBSERVED.** A prepared bundle already exists in the repository:
`artifacts/firmware/guacamoleb-bundle/ath10k/WCN3990/hw1.0/board-2.bin`
(26,396 B, `fd003f19…d28f`, generated from OxygenOS 12 `bdwlan.bin` as
`bus=snoc,qmi-board-id=ff`) plus `qcom/sm8150/oneplus7/` with the OOS 11 modem
segments and the OOS 12 `wlanmdsp.mbn`. Packaged as
`firmware-oneplus-guacamoleb-20261120-r0.apk` (39,054,330 B).

**OBSERVED.** Userspace for Wi-Fi is already installed and running:
`networkmanager`, `networkmanager-wifi`, `wpa_supplicant`, `rmtfs`,
`tqftpserv`, `libqmi`, `qrtr-libs`. There is no `pd-mapper` binary.

### Bluetooth — device-tree change required
**OBSERVED.** The live tree has **no Bluetooth node at all**:
`serial@c8c000` exists but is `status = "disabled"` with no pinctrl, and
`&qupv3_id_2` is not enabled by the board DTSI.

**OBSERVED — recovered from this unit's own stock artifacts** by merging the
stock base DTB (`boot_b.img`, dtsi 18857, msm-id 339 v2) with the stock overlay
(`dtbo_b.img`, entry 1, dtsi 18857, pcb 12–55):

| Item | Value |
| --- | --- |
| BT serial engine | QUPv3 SE13 at `0xc8c000`, 4-wire with CTS/RTS |
| Pins | CTS `gpio43`, RX `gpio46`, RTS `gpio44`, TX `gpio45`, function `qup13` |
| Pin config | drive-strength 2; CTS/RX bias-disable, RTS bias-pull-down, TX bias-pull-up |
| VDD core (1.8 V) | `pm8150_l7` → mainline `vreg_l7a_1p8` |
| VDD PA (1.304 V) | `pm8150l_l2` → mainline `vreg_l2c_1p3` |
| VDD LDO (3.0–3.312 V) | `pm8150l_l11` → mainline `vreg_l11c_3p3` |
| VDD IO (0.75 V) | `vreg_l1a_0p75` — already defined in `sm8150-oneplus-common.dtsi` |

The merge resolved all 237 labels and 714 fixups, so these mappings are read from
the board's own data, not copied from another model.

**OBSERVED — mainline contract.** `qca_init_regulators()` uses
`devm_regulator_bulk_get`, and the binding marks `vddio`, `vddxo`, `vddrf` and
`vddch0` as required: **all four rails must be wired.** The `sm8150-google-flame`
and `sm8150-xiaomi-vayu-common` boards use exactly this four-rail mapping, and the
vayu file also sets `firmware-name = "crnv21.bin", "crbtfw21.tlv";`.

**OBSERVED — firmware recovered from this unit.** The `bluetooth` partition
(`bluetooth_a` = `sde5`, 1 MiB, FAT, `sha256 365d8902…12c5`; identical to
`bluetooth_b`) contains:

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `CRBTFW21.TLV` | 229,812 | `46a09f53f93c4e6e0d03cac8e69b3653216b2f1df86de0dbed62fc003e61a6f7` |
| `CRNV21.BIN` | 4,710 | `148255b19bce3b7a048da461279dff908f97365140bd93c18cec32691cf0057c` |
| `CRNV21.B44/.B46/.B47/.B55/.B71` | 4,814 each | `d615985e…0bebc9f5` (all identical) |

This settles the "which revision" question for this unit: **revision 21**, the
same major the Xiaomi SM8150 board uses.

**OBSERVED — userspace gap.** No `bluez` package: no `bluetoothd`, no
`bluetoothctl`, no `/etc/init.d/bluetooth`. `bluez-btmgmt`, `bluez-deprecated`
and `bluetooth.ko`/`hci_uart.ko` are present.

**OBSERVED — no internet on the phone.** Only the `usb0` link and its
172.16.0.0/16 route exist; `ping 1.1.1.1` reports "Network unreachable", and
`resolv.conf` points at a Docker-internal resolver. `apk` cannot fetch, so
packages must be resolved and downloaded on the host and copied over.

## What the deployment would do

### Step 1 — Bluetooth device tree (offline build, then one boot_a write)

Add to the production DTB, using libfdt in the pinned build container:

1. `&qupv3_id_2` → `status = "okay"`.
2. New pinctrl state under `/soc@0/pinctrl@03000000`:
   `qupv3-se13-4uart-pins` with children `ctsrx` (gpio43+gpio46, `qup13`,
   drive 2, bias-disable), `rts` (gpio44, `qup13`, drive 2, bias-pull-down) and
   `tx` (gpio45, `qup13`, drive 2, bias-pull-up).
3. `serial@c8c000` → `status = "okay"`, `pinctrl-names = "default"`,
   `pinctrl-0 = <&qupv3_se13_4uart_pins>`.
4. Child node `bluetooth` with `compatible = "qcom,wcn3990-bt"`,
   `vddio-supply = <&vreg_l1a_0p75>`, `vddxo-supply = <&vreg_l7a_1p8>`,
   `vddrf-supply = <&vreg_l2c_1p3>`, `vddch0-supply = <&vreg_l11c_3p3>`,
   `max-speed = <3200000>`, `firmware-name = "crnv21.bin", "crbtfw21.tlv"`.

Only a "default" pinctrl state is added at first; no sleep state, so suspend
cannot leave the BT pads parked in GPIO mode during bring-up.

The boot image is rebuilt exactly as the production one was: installed kernel and
initramfs payloads unchanged, only the appended DTB replaced, legacy SHA-1 image
ID recomputed. Expected size 27,566,080 + ΔDTB bytes.

### Step 2 — Bluetooth firmware and BlueZ (rootfs files only)

- Install `/lib/firmware/qca/crbtfw21.tlv` and `/lib/firmware/qca/crnv21.bin`
  from the extracted partition files above.
- Install `bluez` (plus its OpenRC service) from host-downloaded Alpine
  `edge/aarch64` packages.
- `rc-update add bluetooth default`, then reboot so serdev binds at probe time.

### Step 3 — Wi-Fi firmware and modules (rootfs files only)

- Install the prepared bundle: plain `board-2.bin` and `firmware-5.bin` under
  `/lib/firmware/ath10k/WCN3990/hw1.0/` (plain files win over the generic
  `.zst`), plus `qcom/sm8150/oneplus7/{modem.mdt,modem.b*,wlanmdsp.mbn}`.
- `modprobe qrtr qcom_glink_smem qcom_common`, then `ath10k_snoc`; capture
  `dmesg` and `/sys/class/ieee80211`.
- If the probe needs the modem PD, `modprobe qcom_q6v5_pas` to bring `remoteproc0`
  online from `qcom/sm8150/oneplus7/modem.mdt`.
- NetworkManager then owns association; `nmcli` for the scan and WPA2 join.
- No `pd-mapper` install is planned initially: it registers remoteproc PD
  services and is not on the WCN3990 SNOC path. It becomes a candidate only if
  the QMI handshake fails.

### Step 4 — Validation

- `hci0` present, `bluetoothctl show`, `btmon` during TX.
- Owner pairs the physical keyboard and mouse; `bluetoothctl trust` and
  `pair`/`connect`, then verify `/dev/input/event*` and `libinput list-devices`.
- Wi-Fi: `nmcli dev wifi list`, join WPA2, DHCP, `ssh` over `wlan0`.
- Simultaneity: Wi-Fi SSH traffic while both HID devices are active; watch
  `dmesg`, `btmon` and `ping` for drops.
- Reboot and confirm automatic reconnection of Wi-Fi and both HID devices.

## Risks

| Risk | Impact | Mitigation |
| --- | --- | --- |
| Wrong DT node breaks early boot | phone stops before USB | additive-only change; staged rollback; fastboot path proven |
| Regulator rail wrong for WCN3990 | BT fails to power, no hci0 | rails taken from this unit's own overlay merge |
| `board-2.bin` board-id mismatch | WLAN firmware load fails | fallback name `snoc,board-id=ff`; probe log will show the requested name |
| `apk` dependency missing for bluez | service fails to start | resolve the full closure on the host and verify with `apk add --no-network` |
| Reboot with a bad image | temporary loss of the shell | rollback image staged on the device and on the host |

## Rollback

1. `/home/pmos/boot_a-rollback.img` will be replaced with the **current known-good**
   production image `ufs-production-g3.img` (`f94d801f…4442`) before the new write.
2. Any failed boot is recoverable by hardware keys → fastboot → `fastboot flash boot_a`
   with that file, or `fastboot boot` of the same image.
3. Firmware and package installs are file-level and reversible with `apk del` and
   `rm`; they do not touch partitions.

### Attempt 3 — BOOTED, controller created, chip silent (PARTIAL)

OBSERVED. DTB v3 corrected the interrupt specifier (`<&gic 0 585 4>` plus
`<&tlmm 46 2>`, seven cells) and the phone booted normally: SSH back in 25 s,
`limit-hs-gear = 3` intact.

For the first time the Bluetooth stack came up on this unit:

| Observation | Value |
| --- | --- |
| `/sys/class/bluetooth/hci0` | present |
| serdev chain | `cc0000.geniqup/c8c000.serial/c8c000.serial:0/serial0/serial0-0/bluetooth/hci0` |
| modules | `hci_uart`, `btqca`, `bluetooth`, `rfkill` loaded |
| dmesg | `Bluetooth: hci0: setting up wcn399x` |
| pin mux | pins 43/44/45/46 owned by `c8c000.serial`, function `qup13` |
| rails during probe | ldo1 752000 uV, ldo7 1800000 uV, ldo2 1304000 uV, ldo11 3000000 uV — all enabled |
| rfkill | not blocked |

The controller then fails to answer the EDL version query:

```
Bluetooth: hci0: command 0xfc00 tx timeout
Bluetooth: hci0: Reading QCA version information failed (-110)
Bluetooth: hci0: Retry BT power ON:0   (repeats to 2)
```

So UART instance, pin mux and regulator wiring are all proven correct; the
WCN3990 itself stays silent.

Source evidence for the next step (`drivers/bluetooth/hci_qca.c`): for the
wcn399x family `qca_power_on()` moves the host to **2400 baud** and sends a
one-byte `QCA_WCN3990_POWEROFF_PULSE`, because on this chip "powering up the
power sources will not enable BT, until we send a power on pulse at 115200 bps";
an external circuit on the TX pin decodes the pulse. The comment also states
that "disabling hardware flow control is mandatory while sending power pulses".

Open hypotheses, in order of likelihood:

1. The pulse never reaches the chip because `qcom_geni_serial` does not honour
   the baud/flow-control transitions `hci_qca` performs (2400 baud pulse, flow
   control forced off, then 115200).
2. The chip needs its 32.768 kHz low-power clock; the node has no `clocks`
   property (optional in the binding, but the reference boards omit it too).
3. A board-level enable/reset line exists that the stock overlay does not
   describe (the stock `bt_wcn3990` node carries only supplies and voltage
   levels, no GPIO).

### Current device state

`boot_a` carries the DTB v3 image (`cd8e37cd…`), which boots and keeps UFS at
gear 3; Bluetooth nodes are present but the controller is silent. The known-good
production image is staged at `/home/pmos/ufs-production-g3.img` and its prefix
hash `f94d801f…4442` was re-verified before this write.

## Approval requested for

- writing the rebuilt boot image to `boot_a`;
- installing firmware files and Alpine packages into the rootfs;
- enabling the `bluetooth` OpenRC service;
- one reboot, and further reboots during HID testing.

## Execution log

### Attempt 1 — FAILED (2026-11-21, DTB v1)

OBSERVED. The first Bluetooth DTB added `&qupv3_id_2` okay, a three-group
pinctrl state (ctsrx/rts/tx), `serial@c8c000` okay, the `bluetooth` child, and
claimed **`serial0`** for the UART. The image booted far enough to bind
`qcom_geni_serial`, which reported `Invalid line -19` and refused the port.

The follow-up image (same nodes plus the alias) **did not boot**: the phone left
USB entirely, then reappeared in LineageOS recovery on slot `_b`, i.e. ABL had
judged slot A unbootable and switched slots. Recovery used the documented path:
`adb reboot bootloader` → `fastboot flash boot_a ufs-production-g3.img` →
`fastboot set_active a` → reboot; pmOS returned with SSH at 10:57 and the UFS
gear cap intact (`limit-hs-gear = 3`).

Root cause (INFERRED, high confidence): `serial0` is the console UART alias on
SM8150. OBSERVED in the reference boards —
`sm8150-xiaomi-vayu-common.dtsi` and `sm8150-google-flame.dts` both declare
`serial0 = &uart2; hsuart0 = &uart13;`. Claiming `serial0` for the Bluetooth
UART displaced the console mapping.

### Attempt 2 — built and verified offline, UNTESTED

DTB v2 follows the reference boards exactly:

| Item | Value |
| --- | --- |
| Alias | `hsuart0 = "/soc@0/geniqup@cc0000/serial@c8c000"`, `serial0` untouched |
| Pin state | `qup-uart13-default-state`: gpio43–46, `qup13`, drive 2, `bias-disable` |
| Interrupts | `interrupts` deleted, `interrupts-extended = <&gic 585 4>, <&tlmm 46 2>` |
| Bluetooth child | `qcom,wcn3990-bt`, rails `0xe2`–`0xe5`, `max-speed` 3200000, `crnv21.bin`/`crbtfw21.tlv` |

Offline verification (`tools/phase3/verify_bt_dtb.py`) — PASS: 262 distinct
phandles with no duplicates, `serial0` empty, exactly two nodes added
(`bluetooth`, `qup-uart13-default-state`), three nodes with changed properties,
no node removed, no property changed outside the intended set.

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `bt2.dtb` | 98,521 | `a1547e59e5b40fd065f2f8f987bcee5114ae9b204b53fb807cbe6653977d003c` |
| `ufs-production-bt2.img` | 27,566,080 | `7122ec864df5a7003084d00264744301908e1b112270a670b837559ed0d07cc4` |

Kernel (`47ae11ef…`), initramfs (`6559c500…`) and cmdline are byte-identical to
the installed production image; only the appended DTB differs.

Rollback staged and verified on the device before any write:
`/home/pmos/boot_a-rollback.img`, whose first 27,566,080 bytes hash to
`f94d801f8e17f26ff062041ab4ce4246fdb2c600e5ed5f09db18ef64ae324442`.

### Wi-Fi status after the audit

OBSERVED. WLAN firmware (OnePlus `board-2.bin`, `firmware-5.bin`) and the OOS 11
modem PAS image plus OOS 12 `wlanmdsp.mbn` are installed. `ath10k_snoc` binds
`18800000.wifi` and stops silently: this kernel's probe path registers a WLFW QMI
client, and the WLAN firmware is uploaded by the modem subsystem, so `wlan0`
cannot appear until MPSS runs. `remoteproc0` starts from
`qcom/sm8150/oneplus7/modem.mdt` and then reports
`fatal error without message` and recovers, which blocks the Wi-Fi path.
MPSS does not auto-start at boot, so it does not affect normal boot stability.

