# Wi-Fi current state — OnePlus 7 GM1901 (guacamoleb)

Scope: native Linux (postmarketOS/Nura edge, kernel `7.0.0-sm8150`) on this unit.
Captured 2026-11-21 over USB-NCM SSH `pmos@172.16.42.1`, entirely read-only
(`tools/wifi/audit-10-state.sh`, `tools/wifi/audit-11-prereq.sh`).
Raw evidence: `artifacts/wifi/20261121-151417/audit-10-state.txt`,
`artifacts/wifi/20261121-151417/audit-11-prereq.txt`.

Labels: **OBSERVED** (this unit, this session), **HISTORICAL-OBSERVED** (this unit, earlier
authorized session, raw log retained), **UPSTREAM** (kernel/package source), **INFERRED**
(basis stated), **UNVERIFIED**.

> **POST-EXPERIMENT UPDATE (2026-11-21 16:40, OBSERVED) — the state below is historical.**
> The authorized experiment (`modprobe qcom_pd_mapper` + `rc-service rmtfs start`; no flash, no DT
> change, no NV write) put the whole chain up: MPSS running → WLFW (`board_id 0xff`,
> `WLAN.HL.3.0.c8-00232`) → `ath10k_snoc` with `phy0`/`wlan0` → DHCP 10.187.1.109/24 → SSH over
> Wi-Fi. Persistence was then applied and verified over **two authorized reboots**: Wi-Fi comes up
> with no manual step (modem 9.7 s, WLFW 11.6 s, association 18.9 s), both Bluetooth HID devices
> reconnect automatically, USB SSH stays available, `boot_a` is still `8efce55f…3a3b` and UFS
> shows no errors. All 13 acceptance criteria are met. The final state and the small set of
> persistent changes (including `/etc/local.d/bluetooth-autostart.start` for a pre-existing BlueZ
> autostart gap) are recorded in `deployment-plan.md §11`, `validation-plan.md §6-§7`,
> `summary-ru.md` and the journal entries of 16:22/16:31/16:40. Sections 1-7 below remain the
> pre-experiment baseline record.

## 1. Identity and boot baseline

| Item | Value | Label |
| --- | --- | --- |
| Model | `OnePlus 7` (`/proc/device-tree/model`) | OBSERVED |
| Kernel | `7.0.0-sm8150 #4-postmarketos-qcom-sm8150 SMP PREEMPT aarch64` | OBSERVED |
| Bootloader serial | `androidboot.serialno=37d5a1f7` | OBSERVED |
| Root compatible | `oneplus,guacamoleb`, `oneplus,oneplus7`, `qcom,sm8150` | OBSERVED (DT patch) |
| `boot_a` (`/dev/sde11`) head 27 566 080 B | `8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b` | OBSERVED (read back from device) |
| Local image `artifacts/pmos/2026-11-21-bt/fix/ufs-production-bt4.img` | same SHA-256, 27 566 080 B | OBSERVED |
| Running image == BT fix v1 image | yes, byte-identical | OBSERVED |
| Management path | USB NCM `usb0` 172.16.42.1/16, SSH as `pmos` + passwordless-to-root via documented install password | OBSERVED |
| UFS | `limit-hs-gear = <3>` intact (no UIC/OCS errors in dmesg) | OBSERVED |
| Bluetooth HID | `hci0` up; `bluetoothctl devices Connected`: `13:05:AA:82:0A:0C Bluetooth Keyboard`, `13:05:AA:00:08:3D BT5.2 Mouse`; `/dev/uhid` present; `hid-generic` bound | OBSERVED |

The task's requirement to "verify the full hash and the actual running boot image before
doing anything else" is satisfied: the running `boot_a` payload is the Bluetooth fix image
`8efce55f…3a3b`, not a later or unknown image. Protected rollback/recovery artifacts were not
read-modify-written at any point.

## 2. Subsystem table

| # | Subsystem | Driver / service | Built-in vs module | Observed state | Earliest failure |
| --- | --- | --- | --- | --- | --- |
| 1 | MPSS remoteproc node | `qcom_q6v5_pas` (`qcom,sm8150-mpss-pas`) @ `4080000.remoteproc` | `=m`, **auto-loaded at boot** | driver loaded, `remoteproc0` registered, **state offline** | not started (by design; no userspace pulls it up) |
| 2 | MPSS firmware (PAS) | `modem.mdt` + 30 segments | firmware files | present in `/lib/firmware/qcom/sm8150/oneplus7/`, `firmware-name` in DT | not requested yet this boot |
| 3 | MPSS bring-up | `rmtfs -s` (userspace) | `rmtfs 1.3-r0` installed | **not running, not in any runlevel** | 1st missing prerequisite |
| 4 | PD mapper (SERVREG) | `qcom_pd_mapper.ko` (in-kernel pd-mapper) | `=m`, **not loaded** | `/sys/bus/auxiliary/devices/` has only `aux_bridge…` | 2nd missing prerequisite |
| 5 | TFTP firmware server | `tqftpserv 1.3-r0` | userspace | **running**, boot runlevel (pid 1564, no args, cwd `/`) | none |
| 6 | QRTR transport | `qrtr.ko` | `=m`, loaded (`qrtr 45056 6`) | `PF_QIPCRTR` registered at boot (dmesg 5.482) | none |
| 7 | QRTR name service | in-kernel `net/qrtr/ns.c` via `qrtr_ns_init()` | `=y` inside `qrtr` | active with `qrtr.ko` | none (userspace `qrtr-ns` **not** required) |
| 8 | WLAN host driver | `ath10k_snoc` + `ath10k_core`/`ath`/`mac80211`/`cfg80211` | `=m`, auto-loaded at boot | **bound** to `18800000.wifi`, probe complete, waiting for WLFW QMI | none at probe |
| 9 | WLFW QMI client | `ath10k_qmi` (inside `ath10k_snoc`) | built with module | registered lookup; **no WLFW service exists yet** | no WLFW service → no `wlan0` |
| 10 | WLAN board data | `ath10k/WCN3990/hw1.0/board-2.bin` | firmware file | installed, `fd003f19…d28f`, name `bus=snoc,qmi-board-id=ff` | not consumed yet (needs WLFW) |
| 11 | WLAN DSP image | `wlanmdsp.mbn` served by tqftpserv | firmware file | installed `c3c22b29…` (WLAN.HL.3.0.c8) | not consumed yet (needs modem) |
| 12 | Network userspace | `NetworkManager 1.58.1`, `wpa_supplicant 2.11` | installed, running | `nmcli dev status`: only `lo`, `usb0` | no `wlan0` to manage |
| 13 | Regulatory | `wireless-regdb 2025.10.07`, `regulatory.db` + `.p7s` | installed | `cfg80211: Loading compiled-in X.509 certificates for regulatory database` | n/a until wlan0 |
| 14 | `iw` | not installed | — | `MISSING` | optional tooling gap |

### Where exactly it stops

```
boot
 ├─ qcom_q6v5_pas loaded by udev (OF modalias)          OBSERVED
 ├─ remoteproc0 = "modem" registered, state "offline"   OBSERVED  dmesg 5.878
 ├─ ath10k_snoc probes, regulator bulk, QMI lookup      OBSERVED  dmesg 5.912
 │    └─ waits for a WLFW QMI server; never arrives
 ├─ tqftpserv running (serves files on demand)          OBSERVED
 ├─ NO rmtfs  → modem was never started                 OBSERVED
 └─ NO qcom_pd_mapper → no SERVREG/pd-map service       OBSERVED
```

Consequently: **no `wlan0`, no `phy0`, no MPSS activity this boot.** The chain stops at
"modem never started + PD map service absent", i.e. *before* any firmware compatibility
question can even be asked. This is the earliest meaningful defect.

## 3. Firmware present on the device (hashes read from the device)

| Path | Bytes | SHA-256 |
| --- | ---: | --- |
| `/lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin` | 26 396 | `fd003f19cad4c70d20021d9af23091acfa39b747c1b21c992f33326a2c35d28f` |
| `/lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin` | 60 | `fef6539e0127579536bc977be57a90d018b83f2931fedc3a8870fbe38d6c4127` |
| `/lib/firmware/qcom/sm8150/oneplus7/wlanmdsp.mbn` | 4 070 084 | `c3c22b29388a4ddda9ab1de991d17f953d56ec38ee170c0190ff2ecc75e7c408` |
| `/lib/firmware/qcom/sm8150/oneplus7/modem.mdt` | 9 260 | `a7051126a3442be520609a3d138344a4de8cc9869b4821edf95bfb89bc38be4d` |
| `/lib/firmware/qcom/sm8150/oneplus7/modem.b00 … .b31` (30 segments) | 75 885 395 total | see `artifacts/wifi/20261121-151417/audit-10-state.txt` lines 284-313 |
| `/lib/firmware/qca/crbtfw21.tlv` (BT) | 229 812 | `46a09f53…a6f7` |
| `/lib/firmware/qca/crnv21.bin` (BT) | 4 710 | `148255b1…057c` |

The firmware bundle is installed. Wi-Fi failure is **not** "missing firmware" at this point
(this corrects the earlier project assumption). Details: `firmware-audit.md`,
`wcn3990-board-data.md`.

Audit results that close the "is the firmware right?" question (OBSERVED, decoded against the
exact v7.0.0 parsers — see `firmware-audit.md`):

- `firmware-5.bin` is **byte-identical** to the upstream file in Alpine
  `linux-firmware-ath10k 20261019-r0` (60 B, `fef6539e…`); it is a valid non-BMI API-5 descriptor
  (timestamp 2018-10-11, features with `NON_BMI`, WMI/HTT op version TLV), accepted by this
  driver without an embedded image. The 66 B `.zst` → 60 B relationship is normal zstd framing.
- `board-2.bin` wraps the OEM BDF bit-identically (BDF SHA-256 `e90f6d6b…` = the OOS12
  `bdwlan.bin` input; nothing was regenerated or edited), under the name
  `bus=snoc,qmi-board-id=ff`, which is the driver's **last, most permissive** candidate
  (`core.c:1624-1684` tries variant+chip-id, then chip-id, then plain).
- `wlanmdsp.mbn` is `WLAN.HL.3.0.c8-00232` — the OOS12-era build the community port documents as
  working under mainline ath10k (the OOS11 `WLAN.HL.3.2` build is the one that fails station
  vdev start and needs the quiet-mode workaround).
- `modem.mdt` is a valid PAS ELF32 whose segments fit `mpss_mem` with margin; MPSS booted from it
  (HISTORICAL-OBSERVED) so the image is not "too large" — the OOS12 modem, which is, was not used.

## 4. DT / kernel configuration relevant to Wi-Fi (read from the live system)

`/soc@0/wifi@18800000` — OBSERVED in the live-DTB dump
(`artifacts/phase3-wireless/20261121-103253/current-dtb-wifi-node.txt`):

- `compatible = "qcom,wcn3990-wifi"`, `status = "okay"`, `reg = <0 0x18800000 0 0x800000>`
- `memory-region = <0xe1>` (MSA), `iommus = <0x44 0x640 1>`
- `clocks = <&gcc 8>, <&gcc 113>` (`cxo_ref_clk_pin`, `qdss`)
- 4 supplies: `vdd-0.8-cx-mx` (L1A), `vdd-1.8-xo` (L7A), `vdd-1.3-rfa` (L2C), `vdd-3.3-ch0` (L11C)
- no `pwrseq`, no `qcom,msa-fixed-perm`, no `qcom,no-msa-ready-indicator`

`&mpss_mem = <0 0x8dc00000 0 0x9600000>` (157 286 400 B);
`&remoteproc_mpss { status = "okay"; }` with `firmware-name = "qcom/sm8150/oneplus7/modem.mdt"`
resolved at runtime as `/sys/class/remoteproc/remoteproc0/firmware` — OBSERVED.
`&scm { qcom,dload-mode = <&tcsr 0x13000>; }` present in the production DT patch (reboot
safety for a running modem/WLAN) — OBSERVED in
`docs/evidence/2026-11-20-phase0/upstream-port/0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch:123-134`.

Kernel config (OBSERVED, `/proc/config.gz`):
`ATH10K=m`, `ATH10K_SNOC=m`, `CFG80211=m`, `MAC80211=m`, `QRTR=m`, `REMOTEPROC=y`,
`QCOM_QMI_HELPERS=y`, `QCOM_PD_MAPPER=m`, `RPMSG_QCOM_GLINK_SMEM=m`, `ARM_SMMU=y`,
`QCOM_RMTFS_MEM=y`, `FW_LOADER_COMPRESS_ZSTD=y`, `BT_*` unchanged.

**No Device-Tree change is indicated for Wi-Fi.** The node, supplies, MSA memory and MPSS
reserved memory are all present and consistent with the working OnePlus 7 Pro port.

One benign anomaly is observed and explained, not a blocker: the v7.0 driver requests five
bulk supplies (`ath10k_regulators[]` includes `vdd-3.3-ch1`), while the DT exposes four, so
`ath10k_snoc` logs `supply vdd-3.3-ch1 not found, using dummy regulator`
(`drivers/net/wireless/ath/ath10k/snoc.c:46-53`, `:1803`). The WCN3990 has no CH1 rail on this
board; the OnePlus 7 Pro port runs the same four rails. See `qualcomm-dependency-chain.md §7`.

## 5. Protected NV storage — current state (read-only check)

| Partition | by-partlabel target | Size (blocks) | Mounted? | Notes |
| --- | --- | ---: | --- | --- |
| `modemst1` | `/dev/sdf2` | 2 048 | no | modem EFS slot 1 |
| `modemst2` | `/dev/sdf3` | 2 048 | no | modem EFS slot 2 |
| `fsg` | `/dev/sdf4` | 2 048 | no | modem factory FS |
| `fsc` | `/dev/sdf5` | 128 | no | modem FSC |
| `persist` | `/dev/sda2` | (see partitions) | no | factory MAC etc. |

`/etc/conf.d/rmtfs` already sets `rmtfs_avoid_writing="true"` → `rmtfs -r` (shadow-buffer,
never writes partitions). `rmtfs` is **not running** and **not enabled**, so today no process
opens these partitions at all. Nothing was formatted, erased or written.

## 6. What is NOT the problem (corrections to earlier assumptions)

1. **Not a missing `ath10k_snoc` driver** — it is built as a module, auto-loads, binds `18800000.wifi`.
2. **Not missing DT Wi-Fi nodes** — all present, `status=okay`.
3. **Not missing WLAN firmware files** — `board-2.bin`, `firmware-5.bin`, `wlanmdsp.mbn` installed with correct hashes.
4. **Not "MPSS never starts"** — HISTORICAL-OBSERVED: MPSS PAS loaded and `remoteproc0` reached `running`
   (`remote processor modem is now up`) in the earlier authorized session.
5. **Not a WLFW/driver incompatibility yet** — WLFW was never reached; there is no evidence of
   firmware rejection at the WMI layer on this unit.

## 7. Next gate

The remaining prerequisites are all *userspace/file-level*, not kernel/DT:
`qcom_pd_mapper` load + `rmtfs` start (which pulls MPSS up) with `tqftpserv` already running.
That is exactly one bounded hardware experiment; see `deployment-plan.md`. It requires owner
authorization because it starts a remote processor.

## 8. Evidence index

- `artifacts/wifi/20261121-151417/audit-10-state.txt` — full system/DT/dmesg/config capture
- `artifacts/wifi/20261121-151417/audit-11-prereq.txt` — userspace prerequisites, partitions, module aliases
- `artifacts/pmos/2026-11-21-bt/wlan-dyndbg.txt` — HISTORICAL-OBSERVED MPSS up + fatal + recovery
- `artifacts/pmos/2026-11-21-bt/mpss-start.txt` — HISTORICAL-OBSERVED `echo start` → `state=running`
- `artifacts/pmos/2026-11-21-bt/wlan-*.txt` — HISTORICAL-OBSERVED ath10k bind/rebind attempts
- `docs/phase3-wireless-plan.md` — earlier audit that this report supersedes where it differs
