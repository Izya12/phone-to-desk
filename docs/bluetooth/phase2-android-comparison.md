# Phase 2 — stock Android / vendor baseline versus mainline (GM1901)

Prepared 2026-11-21. Offline comparison, read-only. Sources: this unit's own
stock artifacts (`docs/evidence/2026-11-20-phase0/`), the vendor kernel/blobs
fetched read-only by the analysis subagent (LineageOS
`android_kernel_oneplus_sm8150` @ `9f007fac27dce21d29d8230753b71d5634b8a00e`,
QTI Bluetooth HAL source mirrors), the pinned mainline tree, and two public
community ports the owner pointed out:

- `TheDankMan94/oneplus7pro-postmarketos` @ `621a307d16a7a20987b31bf2e70273df23019635`
  (OnePlus 7 Pro, guacamole).
- `regueiroangel/oneplus7-postmarketos` @ `ca85c2a02549be25db542186e1cb4ee3bd7a12d7`
  (OnePlus 7, guacamoleb — this project's port source).

Detailed dossier: `_analysis/phase2/android-baseline-dossier.md`.
Labels: **OBSERVED**, **UPSTREAM**, **INFERRED**, **UNVERIFIED**.

---

## 1. What the vendor stack actually does

The stock GM1901 DT (merged base DTB #19 + DTBO entry 1, this unit) contains:

| Item | Vendor value |
| --- | --- |
| Serial engine | `/soc/qcom,qup_uart@0xc8c000` (SE13), `qcom,msm-geni-serial-hs`, `status=ok` |
| Pins / function | gpio43 CTS, gpio44 RTS, gpio45 TX, gpio46 RX, function `qup13`, drive 2 |
| BT power node | `/vendor/bt_wcn3990`, `qca,wcn3990` |
| Supplies | `qca,bt-vdd-core` = PM8150 L7 1.8 V; `qca,bt-vdd-pa` = PM8150L L2 1.304 V; `qca,bt-vdd-ldo` = PM8150L L11 3.0–3.312 V (level set to **3.312 V**) |
| GPIO / reset / clock | **none** (no enable GPIO, no clock, no reset line) |
| Wake IRQ | `qcom,wakeup-byte = <0xfd>`; GIC SPI 585 + TLDC/TLMM wake on GPIO46 |
| Firmware | `bluetooth` partition (FAT): `CRBTFW21.TLV`, `CRNV21.BIN` (+ per-PCB NVM variants) |

Vendor software split (UPSTREAM):

- **Kernel**: `CONFIG_BT_HCIUART is not set` — the vendor kernel has no HCI
  transport at all. Its only BT power driver is `bluetooth-power.c`
  (`/dev/btpower`), which enables the **three** rails with
  `regulator_set_voltage()` + `set_load(0, LPM/PFM)` + `enable`, **no delays,
  no order enforcement beyond the call order**.
- **Userspace**: the QTI Bluetooth HAL owns the UART and performs the whole
  cold-boot handshake itself, then hands the `fd` to the framework. Two
  generations of the HAL are attested in public QTI source mirrors:

| Step | Older HAL generation | Newer HAL generation |
| --- | --- | --- |
| Wake module UART | none | **2 × `0x00` @ 38400**, 2 ms apart, drain, then **98 ms** |
| OFF pulse | open 2400 8N1 no flow, wait **20 ms**, write **0xC0**, drain, close | open 2400, wait ~200 µs, write **0xC0**, drain, close |
| After OFF | wait **100 ms** | wait **50 ms** |
| ON pulse | open 115200 8N1 no flow, wait 200 µs, write **0xFC**, drain, close | same, then wait **100 ms** |
| Flow control | CRTSCTS enabled only after the ON pulse | same |
| First HCI command | ≥ 100 ms after the ON pulse | same; first command `0xFC00`, plen 1, `0x19` — identical to mainline |

So Android reaches the same first command as mainline, but through a userspace
UART driver with **much longer settling** around the two pulses.

---

## 2. Mainline sequence and measured timing

`hci_qca.c:1764-1836,1399-1435` (pinned tree): enable 4 rails
(`regulator_bulk_enable`, asynchronous) → `serdev_device_open` → 2400 baud →
**0xC0 immediately** → `usleep_range(1000,10000)` (measured end-of-byte →
next-byte: 9.45 / 11.00 / 11.03 / 11.03 ms) → 115200 → **0xFC** →
`msleep(100)` → reopen with CRTSCTS → `0xFC00`.

| # | Difference (vendor working Android → mainline) | Assessment |
| --- | --- | --- |
| V1 | OFF→ON settling 50–100 ms → 9.4–11 ms | mainline gap 5–10× shorter; candidate, UNVERIFIED (working 6.17 sibling also uses the short gap) |
| V2 | ~20 ms (older HAL) or ~100 ms wake stage (newer) after rail/power application before 0xC0 | mainline sends 0xC0 a few ms after rail enable; candidate, UNVERIFIED |
| V3 | Wake pattern `0x00`×2 @38400 (newer HAL only) | absent in mainline (and in the older HAL); effect UNVERIFIED, not first-order |
| V4 | Per-step UART open/close; mainline keeps one port open with a single reopen at the end | likely benign; SE is active during pulses in mainline |
| V5 | Vendor sets `vddch0` = 3.312 V; mainline leaves 3.0 V | real set-point difference, low probability |
| V6 | Vendor kernel sets load `0 µA` LPM; mainline requests 15/80/300/450 mA | current-limit only, no expected boot effect |
| V7 | Vendor HAL never uses the mainline QUP driver; it drives the SE with the vendor `msm_geni_serial` driver | different UART driver generation, but the ON-pulse byte and baud are identical |
| V8 | Vendor synthesises the `0xFD` wake byte on GPIO46 edges | runtime sleep only, not boot |
| V9 | Vendor patches NVM at runtime (BD address, UART/wake tags) | after the failing version read, not a factor now |
| V10 | Vendor kernel has no in-kernel HCI; BlueZ/address setup differs | userspace only, after firmware |

**Nothing in the vendor evidence shows a missing enable GPIO, clock, reset line
or power-domain step.** The only vendor-only *software* behaviours that can
affect electrical timing are V1/V2/V3/V5.

---

## 3. Did Bluetooth work on Android on this exact unit?

**UNVERIFIED.** No logcat/bugreport/dumpsys/btsnoop/paired-device record exists
in the preserved artifacts, and the owner's statement was not recorded. What
exists is only structural: a complete vendor BT stack, the rev-21 firmware
partition, and the by-default BT profiles in `getprop`. This matters: a unit
that never worked under Android would make a board/module fault (hypothesis J)
much more likely, and it is the one fact that would most cheaply re-rank the
hypotheses. Obtaining it requires either a preserved Android userdata/bugreport
(not present) or a future restore of Android — out of scope for this phase.

---

## 4. The community working reference (owner-provided) and what it proves

`TheDankMan94/oneplus7pro-postmarketos` reports in its README (UPSTREAM):
Bluetooth `hci_qca` (WCN3990) on UART13 **working** — scanning, HID and A2DP
verified; factory-MAC-derived BD address; `docs/PLAN.md:167` dates the
verification to **2026-10-12** and `:169-172` gives the recipe.

Its Bluetooth/UART devicetree is functionally the same as ours:

- `base_guacamole_working.dts:1749-1770` = `serial@c8c000`,
  `qcom,geni-uart`, `pinctrl-names = "default"`, one `pinctrl-0` state
  `qup-uart13-default-state` = gpio43-46, `qup13`, drive 2, `bias-disable`;
  child `qcom,wcn3990-bt` with the same four supplies, `max-speed = 3200000`,
  `firmware-name = "crnv21.bin", "crbtfw21.tlv"`.
- Same regulator constraints (L1 752 mV, L7 1.8 V, L2c 1.304 V,
  L11c 3.0–3.312 V), no clock, no enable GPIO.
- Differences from ours: **no wake IRQ** (`interrupts` only, no
  `interrupts-extended` second entry), and `serial1` alias instead of
  `hsuart0`/none. Both install the BT firmware from the LineageOS `bluetooth`
  partition and need BlueZ + `btmgmt` to assign the address.

Caveats that must not be papered over:

- The repo's kernel package declares **`pkgver=6.17.0`**
  (`device/testing/linux-postmarketos-qcom-sm8150/APKBUILD`); its README text
  mentions "linux-postmarketos-qcom-sm8150 7.0". The verified BT success date
  (2026-10-12) and the documented "mainline 6.17" context in the same file
  make **6.17 the best-attested version**, but the exact version of the BT run
  is **UNVERIFIED**.
- The repo is a single squashed commit; logs of the BT success are not in it.
- Our kernel is 7.0.0. A 6.17→7.0 GENI/hci_qca delta exists (GENI serial
  rewrite of port allocation, `set_rate` clock selection, SE firmware load,
  minor hci_qca refactors; the RX/TX data paths themselves are unchanged).
  See `_analysis/phase2/upstream-history-dossier.md`.

**What it proves:** the same SoC, same module type, same four-rail DT contract
and the same mainline `hci_qca` can bring the WCN3990 up on this hardware
family. **What it does not prove:** that our 7.0.0 kernel, or our specific
GM1901 unit, does.

`regueiroangel/oneplus7-postmarketos` (our port's origin, README): BT is listed
as **"Not tested / not configured"**; only Wi-Fi/charging/reboot were done for
guacamoleb. It confirms our 0004 DT patch lineage and the "dtbo must be erased"
boot rule; it contains no BT fix.

---

## 5. Differences that are genuinely software-fixable (ranked, one variable each)

1. **Increase the OFF→ON settling** from 1–10 ms to the vendor's 50–100 ms
   (`hci_qca.c:1428-1432`), and optionally add a 20–100 ms post-rail-enable
   settle before the OFF pulse (`:1778-1797`). Cheapest falsifiable test: the
   first `0xFC00` response within 2 s. **Not deployed; prepared only.**
2. **Emit the vendor wake pattern** (2 × `0x00` @ 38400 before the pulses).
   Unproven need (older HAL does not do it); test only after (1).
3. **DT pinctrl pulls** to match stock exactly (TX pull-up, RTS pull-down,
   CTS/RX bias-disable). The working 7 Pro DT uses our current bias-disable
   configuration, so this is not expected to matter.
4. **Remove the wake-IRQ second interrupt** (a DT variable only, matching the
   working reference). The live pinmux dump and `geni_se_resources_on()`
   re-applying the default state argue against a persisting mux defect, so this
   is a low-expectation variable, but it is a zero-risk A/B if a DTB test is
   ever authorized.
5. **Install `crnv21.bin`/`crbtfw21.tlv`** — our firmware package currently
   installs none; mandatory for any test that gets past the version read, not a
   cause of the current timeout.

Not software-fixable from vendor evidence: rail delivery at the module pins,
32.768 kHz/always-on domain, module fault, bootloader-only initialisation.

---

## 6. Corrections to earlier statements

- Earlier DT comparison said the working reference lacked a sleep pinctrl state
  and that stock keeps UART pins as GPIO until the vendor driver muxes them.
  The merged stock data show the stock **sleep** state is still `qup13`
  (function preserved), and the working 7 Pro DT has a single `default` state.
  These are not material differences (both sidings drive `qup13` during
  operation).
- Earlier drafts implied "the validated hotdog configuration" is an in-workspace
  fact. It is not: that evidence lives in another project. The verifiable
  sibling reference is the OnePlus 7 Pro port above, and its attested kernel is
  6.17, not 7.0.
- The vendor "3 rails only" fact is confirmed, and it is **not** a defect in the
  mainline 4-rail mapping: mainline must enable the shared 0.752 V rail because
  in Android the WLAN side owns it.

---

## 7. Bottom line

Android and the community 7 Pro port both reach the same first HCI command as
we do, with the same pulse bytes and baud rates, but with longer settling and
(non-deterministically) on a different UART driver generation. The vendor
evidence offers **no** missing hardware-enable step. Therefore the most likely
remaining causes are (i) a timing/settling-sensitive power-up that our fast
mainline sequence misses on this unit, or (ii) a module/board-level power
delivery fault on GM1901, or (iii) a 7.0-side receive-path defect that hides a
real response. These are exactly the three classes the next experiment
distinguishes.
