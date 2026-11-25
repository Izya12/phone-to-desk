# Android baseline dossier — GM1901 (guacamoleb) Bluetooth / WCN3990

Prepared 2026-11-21. Offline analysis of this unit's own dumped images plus read-only
public source. Labels: **OBSERVED** (this unit/artifact), **UPSTREAM** (pinned source),
**INFERRED** (basis stated), **UNVERIFIED**, **FAILED**.

Companion docs (do not edit): `docs/bluetooth/gm1901-dt-comparison.md`,
`wcn3990-initialization-analysis.md`, `bluetooth-timeout-root-cause.md`.
This dossier supersedes them only where explicitly noted (correction C1).

## 0. Provenance of the sources

| Ref | Source | Notes |
| --- | --- | --- |
| S1 | `artifacts/device/2026-11-20-slot-b/boot_b.img` + `dtbo_b.img` (dumped from this unit) | OEM-derived device tree; merged base DTB dtsi 18857 / msm-id 339 v2 with DTBO entry 1 (pcb 12–55): `stock-bt-wiring.txt`, and re-derivation `artifacts/ksrc/tmp/merged-bt-full.txt` (132/132 fragments applied, 6659 props merged) |
| S2 | Vendor kernel `LineageOS/android_kernel_oneplus_sm8150` @ `9f007fac27dce21d29d8230753b71d5634b8a00e` | Exact kernel commit pinned by the local OTA's `build-manifest.xml`; local mirrors in `artifacts/ksrc/tmp/vendor24/` |
| S3 | QTI BT userspace HAL mirrors: `vendor_qcom_proprietary` @ `36fc163a…` (newer gen.) and `9a79e3c6…` (older gen.) | Public mirrors of the proprietary `android.hardware.bluetooth@1.0-service-qti` sources; local `artifacts/ksrc/tmp/refs/`. Exact OnePlus 7 blob = UNVERIFIED (see §5/§7) |
| S4 | Mainline 7.0.0-sm8150: `artifacts/src/kernel-7.0.0-sm8150`, live DTB `artifacts/bt-investigation/20261121-live/bt3-appended.dtb` | Running kernel |
| S5 | Android kernels: IKCONFIG extracted from the slot boot images and the OTA `boot.img` | `artifacts/ksrc/tmp/ikconfig/{boot_a,boot_b,lineageos_24_boot}.config` |
| S6 | Firmware partition dump `artifacts/phase3-wireless/20261121-103253/bluetooth-fw-contents.txt` | `bluetooth_a` = sde5, 1 MiB FAT, sha256 `365d8902…12c5`, identical a/b |

OBSERVED Android boot environment on this unit before the port: `getprop-baseline.txt`
`ro.boot.prj_version=18857` (line 356), `ro.boot.dtbo_idx=1` (line 342) — the stock
bootloader DID apply DTBO entry 1; Android mounted the BT firmware partition
(`dev.mnt.blk.vendor.bt_firmware=sde33`, line 114).

## 1. Exact stock GM1901 WCN3990 nodes (OBSERVED, merged S1)

### 1.1 Bluetooth power node — `/vendor/bt_wcn3990`

| Property | Value (decoded) |
| --- | --- |
| `compatible` | `qca,wcn3990` |
| `qca,bt-vdd-core-supply` | → `pm8150_l7` (rpmh-regulator-ldoa7), 1 800 000–1 800 000 µV |
| `qca,bt-vdd-pa-supply` | → `pm8150l_l2` (ldoc2), 1 304 000–1 304 000 µV |
| `qca,bt-vdd-ldo-supply` | → `pm8150l_l11` (ldoc11), 3 000 000–3 312 000 µV |
| `qca,bt-vdd-core-voltage-level` | `<1800000 1800000>` |
| `qca,bt-vdd-pa-voltage-level` | `<1304000 1304000>` |
| `qca,bt-vdd-ldo-voltage-level` | `<3312000 3312000>` |
| `qca,bt-vdd-*-current-level` | `<0>` for all three (dt comment: LPM/PFM) |
| `clocks` / `clock-names` | **absent** |
| `qca,bt-reset-gpio`, `qca,bt-3P3-en-gpio`, `qca,bt-1P3-en-gpio` | **absent** |
| `pinctrl-*`, `enable-gpios`, interrupt | **absent** |

Evidence: `merged-bt-full.txt:149-160`; `stock-bt-wiring.txt:62-78`; source copy
`sm8150-mtp.dtsi:34-46` (S2). **No GPIO, reset line, enable line or clock is modelled
for this board's WCN3990** — the vendor-side module control is supplies + UART pulses only.

### 1.2 Serial engine — `/soc/qcom,qup_uart@0xc8c000` (SE13, QUPv3 wrap2 SE3)

| Property | Value |
| --- | --- |
| `compatible` | `qcom,msm-geni-serial-hs` |
| `reg` / `reg-names` | `0xc8c000` len `0x4000` / `se_phys` |
| `clocks` | `<&clock_gcc GCC_QUPV3_WRAP2_S3_CLK>, <GCC_QUPV3_WRAP_2_M_AHB_CLK>, <GCC_QUPV3_WRAP_2_S_AHB_CLK>`; names `se-clk`, `m-ahb`, `s-ahb` |
| `pinctrl-names` | `default`, `active`, `sleep` |
| `pinctrl-0` (default) | `qupv3_se13_default_ctsrtsrx` + `qupv3_se13_default_tx` = **function `gpio`**, drive 2; gpio43/44/46 pull-down, gpio45 **pull-up** |
| `pinctrl-1` (active) | `qupv3_se13_ctsrx` (gpio43/46, `qup13`, bias-disable), `qupv3_se13_rts` (gpio44, `qup13`, **pull-down**), `qupv3_se13_tx` (gpio45, `qup13`, **pull-up**) |
| `pinctrl-2` (sleep) | **same as active** (all three `qup13` groups) — see correction C1 |
| `interrupts-extended` | `<&pdc … 585 …>, <&tlmm 46 0>` (PDC-routed SPI 585 + TLMM 46 wake) |
| `qcom,wrapper-core` | → `qupv3_2` |
| `qcom,wakeup-byte` | **`<0xfd>`** (vendor GENI driver property) |
| `status` | `ok` |

Evidence: `merged-bt-full.txt:133-147`; `stock-bt-wiring.txt:92-101`, pinctrl groups
`stock-bt-wiring.txt:195-241`; source `sm8150-qupv3.dtsi:435-455` (S2).

**C1 (correction).** `gm1901-dt-comparison.md` §2.2 states the stock sleep pinctrl state is
"GPIO + pulls". The merged overlay proves `pinctrl-2` is the **same `qup13` triple as
`active`**; only `default` is GPIO. The earlier reader printed only `pinctrl-0/1`.

### 1.3 What the stock DT does *not* contain (avoids inventing hardware)

- `bt_en_active` (`pinctrl@03000000/bt_en_active`, gpio172) exists in the base DTB but is
  consumed only by `bluetooth: bt_qca6174` in `sa8155-cnss.dtsi` (external SA8155/SA6155
  automotive node) — it is **not** referenced by `/vendor/bt_wcn3990` and is not a
  GM1901 WCN3990 enable line (code search, S2).
- No DT node carries `qca,bt-reset-gpio`, `qca,bt-3P3-en-gpio` or `qca,bt-1P3-en-gpio`
  for this board (`merged-bt-full.txt:162-182` scans every property name).
- No `clocks`/`clock-names`, no `qcom,sw-ctrl-gpios`, no `32.768`/`susclk` property on any
  BT node. If the module needs a sleep clock it is an always-on hardware clock that no
  software component votes (INFERRED from absence; UNVERIFIED electrically).

## 2. Vendor kernel stack (OBSERVED/UPSTREAM, S2/S5)

Extracted configs of the **actual boot images** (S5) — identical in both slots and the
LineageOS 24.0 OTA:

```
4.14.355-openela (boot_a) / 4.14.356-openela-rc1 (boot_b) / 4.14.357-openela (OTA)
CONFIG_BT=y
# CONFIG_BT_HCIUART is not set        <- no in-kernel HCI transport
CONFIG_MSM_BT_POWER=y                <- /dev/btpower, drivers/bluetooth/bluetooth-power.c
CONFIG_BTFM_SLIM=y / CONFIG_BTFM_SLIM_WCN3990=y
CONFIG_RFKILL=y
CONFIG_SERIAL_MSM_GENI=y / CONFIG_QCOM_GENI_SE=y
```

So on Android the kernel does **not** drive HCI: `drivers/bluetooth/btqca.c` in this tree
only knows ROME (`qca_uart_setup_rome`); the WCN3990 is owned by the userspace QTI HAL
over `/dev/ttyHS0` (driver `msm_geni_serial.c`, compatible `qcom,msm-geni-serial-hs`).

### 2.1 `bluetooth-power.c` — the only kernel power control (UPSTREAM, S2)

- Platform driver matches `qca,wcn3990` (`:46-52`); exposes `/dev/btpower`, ioctl
  `BT_CMD_PWR_CTRL = 0xbfad` (`include/linux/bluetooth-power.h:78-80`;
  `bluetooth-power.c:779-791`).
- rfkill is **soft-blocked at init** (`rfkill_init_sw_state(rfkill, 1)`, `:462`); Android
  userspace unblocks and powers through the ioctl.
- Rail table (`:54-66`) and enable loop (`:607-627`): for each *present* supply
  (`bt_dt_parse_vreg_info`, `:491-533`) it calls `regulator_set_voltage(low,high)`
  (`:114-123`), `regulator_set_load(load_uA)` (`:125-133`, here **0 µA = LPM/PFM**),
  then `regulator_enable` (`:135-141`). **No delay between rails.**
- For this board's DT only three rails exist and are enabled in table order:
  **core (1.8 V) → pa (1.304 V) → ldo (3.312 V)** (`:62-64` order; L1A 0.75 V is not
  modelled at all).
- Optional `clocks` (`:535-580`, `:352-358`) and GPIOs (`qca,bt-reset-gpio` `:359-365`,
  `qca,bt-3P3/1P3-en-gpio` `:366-374`) are parsed but **this DT has none**, so the
  vendor kernel performs: *3 rails only, no clock vote, no GPIO toggling, no delay*.

### 2.2 Vendor userspace HAL sequence (UPSTREAM-QTI source mirror S3)

Flow from `uart_controller.cpp`: power **off** then **on** through `/dev/btpower`
(`:283-287`), then `uart_transport->Init(soc_type, need_reload=true)` (`:317`); after that
it reads back SW_CTRL (`:326-330`, comment: *"For CHE SW_CTRL is set by SoC after C0 and
FC bytes are processed"*), then the patch/NVM manager runs. First command: `SocInit()`
calls `PatchVerReq()` (`patch_dl_manager.cpp:1800`) → `FrameHciPkt(cmd,
EDL_PATCH_VER_REQ_CMD, …)` with vendor OGF/OCF pack ⇒ opcode **0xFC00**, `plen = 1`,
param `0x19` (`:370-395`, `:2895-2911`; constants `patch_dl_manager.h:110,120,131`) — i.e.
the same `01 00 fc 01 19` mainline sends from `btqca.c`.

Cherokee boot sequence, two independent HAL generations:

| Step | Older gen. (S3 `…tadiphone…/hci_uart_transport.cpp`) | Newer gen. (S3 `…comprehensive9…/hci_uart_transport.cpp`) |
| --- | --- | --- |
| wake module UART | none | **2× `0x00` at 38400 baud**, 2 ms apart (`:1025-1034`), drain, **98 ms** (`:1042`) |
| OFF pulse | open 2400 8N1 no flow (`:873`), **20 ms** (`:881`), write **`0xC0`** (`:885`), `tcdrain`, close | open 2400 (`:876`), 200 µs (`:884`), write **`0xC0`** (`:888`), `tcdrain`, close |
| after OFF | **100 ms** (`:894`) | **50 ms** (`:898`) |
| ON pulse | open 115200 8N1 no flow (`:767`), 200 µs (`:779`), write **`0xFC`** (`:783`), `tcdrain`, close | same, **100 ms** after the byte (`:762`) |
| operational port | open 115200 **CRTSCTS** (`userial_init_cfg` `:46-50`), then `USERIAL_OP_CLK_OFF` (TIOCPMPUT) | open 115200 **CRTSCTS** (`userial_init_cfg` `:47-51`), then clock off (`:796-837`) |

Flow control: pulses are sent with flow control **off**; the HCI port is reopened with
CRTSCTS (`userial_init_cfg` includes `USERIAL_CTSRTS`) only after the 0xFC pulse, and the
first HCI command is sent only ≥100 ms after the ON pulse (older gen. waits *after* the
reopen; newer gen. waits immediately after the byte). UART power is managed by vendor-only TTY ioctls: `USERIAL_OP_CLK_ON =
TIOCPMGET`, `USERIAL_OP_CLK_OFF = TIOCPMPUT` (`uart_utils.h`), implemented by
`msm_geni_serial.c:548-620` (`vote_clock_on/off` → SE power on/off). The kernel also
synthesizes the `0xFD` wake byte on a TLMM-46 wake edge (`msm_geni_serial.c:2126-2143`,
`qcom,wakeup-byte` parsed `:3255-3261`).

### 2.3 Mainline equivalent (UPSTREAM, S4)

`qca_regulator_init()` (`hci_qca.c:1764-1836`): close port → `regulator_bulk_enable`
in array order **vddio(L1A 0.752 V) → vddxo(L7 1.8 V) → vddrf(L2 1.304 V) →
vddch0(L11 3.3 V)** with loads 15/80/300/450 mA (`:2298-2323`, `:2100-2130`,
`:2344-2372`) → open → 2400 baud → **`0xC0`** → `usleep_range(1000, 10000)` i.e. **1–10 ms**
(`:1428-1432`) → 115200 → **`0xFC`** → `msleep(100)` → reopen + flow on (`:1743-1762`).
No wake bytes, no per-step close/reopen, no clock vote (susclk NULL), no SW_CTRL read.

## 3. Semantic differences vendor-vs-mainline that can affect electrical behaviour

| # | Difference (vendor → mainline) | Electrical/sequence relevance | Confidence |
| --- | --- | --- | --- |
| V1 | OFF-pulse settling **50–100 ms** → **1–10 ms** | The 0xC0 shutdown pulse must be *processed* before the 0xFC boot pulse; mainline's gap is ≥10× shorter. Mainline's own 2019 fix was intended as 10 ms; it is now a ≥1 ms range | OBSERVED source, INFERRED effect |
| V2 | **Pre-OFF delay**: vendor opens at 2400 and waits **20 ms** (older) before 0xC0; newer waits ~200 µs but first runs a ~100 ms wake/settle sequence. Mainline sends 0xC0 within a few ms of rails-on | Chip POR/decoder may not be ready; mainline pulse train is ~150 ms earlier after power application | OBSERVED source, INFERRED effect |
| V3 | **Wake pattern 0x00×2 @38400 before the pulses** (newer HAL only) | Wakes the module's UART before the 0xC0/0xFC decoder; absent in mainline and in older HAL | OBSERVED source, effect UNVERIFIED |
| V4 | **UART closed/reopened between every step** (2400 → OFF → 115200 → ON → operational with CRTSCTS) vs one open in mainline | Re-applies termios/baud and re-votes SE power per step; mainline changes baud on an open port | OBSERVED source, effect UNVERIFIED |
| V5 | **Explicit SE clock votes** (`TIOCPMGET`/`TIOCPMPUT`) before/after each step; vendor releases the vote after init | Mainline keeps runtime-PM clocks on while the port is open — no missing clock, opposite policy | OBSERVED source, benign |
| V6 | Vendor **never enables L1A 0.752 V** for BT; mainline does (`vddio-supply`) | Same rail model that works on flame/vayu/hotdog; extra enable should be harmless | OBSERVED source, benign |
| V7 | Vendor rail load = **0 µA (LPM/PFM)**; mainline requests **15/80/300/450 mA** | Different regulator operating mode (slew/ripple), voltage identical; unlikely to cause silence | OBSERVED source, benign/INFERRED |
| V8 | Vendor `qcom,wakeup-byte=<0xFD>` + TLMM-46 wake IRQ synthesis; mainline bt3 DT lacks the property and mainline driver ignores it | Runtime in-band sleep only, not boot | OBSERVED, benign |
| V9 | Vendor **active** pinctrl sets TX pull-up, RTS pull-down; mainline default is bias-disable on all four | Idle-line bias during/after pulses; pulses themselves are driven | OBSERVED, low risk (prior doc D2) |
| V10 | Vendor keeps pins as **GPIO with pulls** until first port open (default state); mainline muxes `qup13` at probe | Mux verified live on mainline; directions differ only before open | OBSERVED, benign |
| V11 | Vendor `sleep` pinctrl = same `qup13` groups; mainline has no sleep state | Cosmetic (pinctrl core accepts absence) — with correction C1 | OBSERVED, benign |
| V12 | Vendor patches NVM at runtime (BD addr tag 2, UART baud tag 17, wake config tag 17, tag 27); mainline downloads `crnv21.bin` unmodified and uses HCI 0xFC48 for baud | Only matters **after** the first response; the failure is before firmware download | OBSERVED source, NOT a factor now |

**Negative finding (important):** the vendor DT and kernel prove there is **no
software-controlled BT enable/reset GPIO, no BT clock vote, no power domain vote** on
this board. Therefore no such step can be "missing from mainline" — any remaining
module-side deficiency is electrical, not a missing vendor GPIO/clock.

## 4. Did Bluetooth work under Android on this exact unit?

**UNVERIFIED — no direct evidence exists locally.** What was searched: all
`docs/**`, `artifacts/**` text captures, the phase-0 device dump and the OTA zip.
No logcat, bugreport, `dumpsys bluetooth*`, HCI snoop, paired-device list, BD address or
owner statement was found. `getprop-baseline.txt` (621 lines, only two
`persist.vendor.*` entries) contains no BT runtime state; the
`persist.vendor.qcom.bluetooth.soc=cherokee` default property configured in the current
LineageOS device tree (`vendor.prop` at pinned device commit `c52753a7`) is absent from
that capture, consistent with the unit running an older build (its kernel
`4.14.356-…g3adc1447c96f` ≠ the 2026-11-15 OTA's `4.14.357-…g9f007fac27dc`).

Indirect (INFERRED, not proof): the Android stack was structurally complete for this
chip and board — `CONFIG_MSM_BT_POWER=y` + user-space QTI HAL blobs
(`vendor/bin/hw/android.hardware.bluetooth@1.0-service-qti`, `-impl-qti.so`,
`libbtnv.so`, `proprietary-files.txt`), `persist.vendor.qcom.bluetooth.soc=cherokee`,
A2DP-offload props, the BT firmware partition (rev 21) and 4-wire SE13 DT node.

What would have proven it (future evidence requests, all read-only):
`adb shell dumpsys bluetooth_manager` (adapter state/BD address), `logcat -b all` around
BT init, `dumpsys activity service BluetoothManagerService`, paired-device settings
entry, HCI snoop `btsnoop_hci.log` showing 0xFC00 → VSE and patch/NVM download, or an
owner statement. Under project rules, device access is owner-gated; none was performed.

## 5. Kernel / config / firmware revision match (OBSERVED S5/S6 + UNVERIFIED blob)

| Item | Value |
| --- | --- |
| Device as-received (`proc-version.txt:4`) | `4.14.356-openela-rc1-perf-g3adc1447c96f`, clang 19 |
| Slot A boot image (S1) | `4.14.355-openela-perf-g72f362c27a8f` |
| Slot B boot image (S1) | `4.14.356-openela-rc1-perf-g3adc1447c96f` (matches as-received) |
| OTA artifact `lineage-24.0-20261115/boot.img` | `4.14.357-openela-perf-g9f007fac27dc`; kernel commit pinned = `9f007fac27dce21d29d8230753b71d5634b8a00e` |
| Build config (`BoardConfigCommon.mk` @ `c52753a7`) | `vendor/sm8150-perf_defconfig` + `vendor/oplus.config` |
| BT kernel config (all three images) | `CONFIG_BT=y`, `# CONFIG_BT_HCIUART is not set`, `CONFIG_MSM_BT_POWER=y`, `CONFIG_BTFM_SLIM_WCN3990=y`, `CONFIG_SERIAL_MSM_GENI=y` |
| Firmware partition (S6) | `CRBTFW21.TLV` 229 812 B sha256 `46a09f53…a6f7`; `CRNV21.BIN` 4 710 B sha256 `148255b1…057c`; plus `CRBTFW11/20`, `CRNV11/20`, and `CRNV21.B44/.B46/.B47/.B55/.B71` (all 4 814 B, **identical** sha256 `d615985e…3770`), and `AP*` files for other modules |
| Mainline `firmware-name` (bt3 DTB) | `crnv21.bin`, `crbtfw21.tlv` |

Conclusion: the **revision-21 names match** and the exact files exist on the unit's
partition (OBSERVED). Difference: the vendor HAL would patch NVM at runtime (BD address,
UART baud/wake tags, tag 27) while mainline requests the unmodified `crnv21.bin`; the
per-PCB `CRNV21.B*` variants are byte-identical to each other and differ from
`CRNV21.BIN` (likely runtime-patched copies), so no per-board NVM selection is proven.
This whole layer is **after** the failing 0xFC00 read and cannot explain the current
silence. Exact vendor HAL binary for OOS 11/12 on this unit: UNVERIFIED (OTA is
`payload.bin`; no payload extractor used).

## 6. Software-fixable candidates vs not

Within the project's hardware policy (no new hardware experiment without owner
authorisation; one variable per iteration):

**Software-fixable, vendor-proven ordering/timing gaps (ranked):**
1. **V1** — raise the post-0xC0 OFF-pulse delay to the vendor's 50–100 ms
   (`hci_qca.c:1431-1432` patch). Cheapest single-variable test; falsifiable: first VSE
   to 0xFC00 within 2 s.
2. **V2** — add a settle delay of ~20–100 ms after rail enable before the 0xC0 pulse
   (vendor opens at 2400 and waits 20 ms; the newer HAL waits ~100 ms in the wake stage).
3. **V3** — optionally emit the vendor wake pattern (2× 0x00 @38400) before the pulses,
   as a separate experiment only (unproven need; older vendor HAL does not do it).
4. **V9/V10** — DT pinctrl: set TX pull-up and RTS pull-down in the default state
   (matches vendor active state); low risk, but the pulses are driver-driven so expect
   no change.
5. **V4** — reopen the serdev around the ON pulse (emulating vendor per-step reopen);
   more invasive, only after 1–3 are refuted.

**Not software-fixable from vendor evidence:**
- There is no vendor BT enable/reset GPIO, BT clock vote, power domain or SW_CTRL line
  described for GM1901 (§1.3, §2.1); inventing one is unsupported.
- If the module still ignores 0xC0/0xFC after the timing fixes, the remaining causes are
  electrical: rail delivery at the module pins, the always-on 32.768 kHz sleep clock /
  pulse-decoder supply, module damage, or a bootloader-only initialisation. Those need
  measurement (scope/logic analyser at TP), not DT/driver edits. `FAILED` marks any
  claim that software alone fixes such a fault.

## 7. Residual unknowns

1. Exact OOS 11/12 `android.hardware.bluetooth@1.0-service-qti` binary behaviour on this
   unit (mirrors only; both generations agree on 0xC0@2400/0xFC@115200 + 100 ms, differ
   in wake byte and minimum gaps).
2. Whether the WCN3990's 32.768 kHz / pulse-decoder supply is always-on on this board
   (no DT/source evidence either way).
3. Whether the stock bootloader (DTBO entry 1 applied, `ro.boot.dtbo_idx=1`) performs any
   early BT-rail/clock setup; no evidence, and mainline boots with DTBO erased.
4. Whether Android BT was ever exercised on this unit (§4).
