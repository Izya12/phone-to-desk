# Phase 2 — WCN3990 power, regulator and clock analysis (GM1901 / guacamoleb)

Prepared 2026-11-21. Offline analysis of the pinned kernel
`8e126dbc4044ef2cec3ebe5754ddb05faa554af6` (`v7.0.0-sm8150`), the live bt3
device tree and the board's own stock artifacts. No device access.
Line-level dossier: `_analysis/phase2/power-clocks-dossier.md`.

Labels: **OBSERVED**, **UPSTREAM**, **INFERRED**, **UNVERIFIED**.

---

## 1. The four supplies on this board (verified against board data)

Live bt3 DTB (`artifacts/bt-investigation/20261121-live/bt3-appended.dtb`),
decoded phandles, and the constraints actually programmed by the RPMh
regulator driver:

| Supply | DT label / PMIC | Voltage constraint in DT | Same phandle as Wi-Fi? |
| --- | --- | --- | --- |
| `vddio` | `vreg_l1a_0p75` (PM8150 LDO1) | 752 000 µV fixed | yes — `vdd-0.8-cx-mx` |
| `vddxo` | `vreg_l7a_1p8` (PM8150 LDO7) | 1 800 000 µV fixed | yes — `vdd-1.8-xo` |
| `vddrf` | `vreg_l2c_1p3` (PM8150L LDO2) | 1 304 000 µV fixed | yes — `vdd-1.3-rfa` |
| `vddch0` | `vreg_l11c_3p3` (PM8150L LDO11) | 3 000 000–3 312 000 µV (run at 3.0 V) | yes — `vdd-3.3-ch0` |

This is exactly the mapping used by the pinned tree's SM8150 boards
(`sm8150-google-flame.dts:1186-1192`, `sm8150-xiaomi-vayu-common.dtsi:1050-1057`)
and by the 6.16–6.17 community OnePlus bring-ups. 1.8 V `vddio` only appears on
sdm845/msm8998 generations; on SM8150 `vddio` is the shared 0.8 V CX/MX rail
(752 mV). **No voltage anomaly is present.**

Vendor comparison: the stock Android BT power node is the same three "core"
rails (1.8 V / 1.304 V / 3.0–3.312 V); the 0.752 V rail is *not* in the vendor
BT node because the WLAN driver owns it. The vendor kernel BT driver explicitly
calls `regulator_set_voltage()` with the DT `*-voltage-level` values
(core 1.8 V, PA 1.304 V, LDO **3.312 V**) plus `set_load(0, LPM)`; mainline's
`hci_qca` only calls `regulator_set_load()` (15/80/300/450 mA) and never sets a
voltage, so **the PA/CH0 rail runs at 3.0 V on Linux (the minimum of the
allowed window) instead of the 3.312 V Android uses**. This is the only
electrical set-point difference found; whether a WCN3990 PA rail at 3.0 V can
prevent the controller from booting is unknown (the datasheet is not public and
the sibling mainline references run the same 3.0 V). Keep as low-probability,
measurement-resolvable.

---

## 2. What the driver actually does (pinned source)

`drivers/bluetooth/hci_qca.c`:

- `qca_regulator_init()` `:1764-1836`: if rails are off — `serdev_device_close()`
  → `qca_regulator_enable()` → `serdev_device_open()`; then 2400 baud; OFF
  pulse 0xC0; `qca_set_speed(115200)`; ON pulse 0xFC; `qca_port_reopen()`.
- `qca_regulator_enable()` `:2298-2323`: `regulator_bulk_enable(4)`;
  `clk_prepare_enable(qcadev->susclk)`; no delay before the pulses.
- `qca_send_power_pulse()` `:1399-1435`: flush, flow control off, write 1 byte,
  `wait_until_sent`, flow control on; OFF → `usleep_range(1000, 10000)`,
  ON → `msleep(100)`.
- `qca_power_shutdown()` `:2214-2273`: 2400 baud, OFF pulse, then
  `regulator_bulk_disable()`.
- `qca_init_regulators()` `:2344-2372`: `devm_regulator_bulk_get()` then
  `regulator_set_load()` per rail; no voltage programming.

Measured timing from the November trace (OBSERVED): rail-enable timestamps were
**not** probed, so the rail-on→OFF gap is unknown; the OFF-tx-done→ON-write gap
is 9.45 / 11.00 / 11.03 / 11.03 ms; the ON→command gap is ~143 ms nominal.

---

## 3. Corrected regulator-core semantics (important)

- **`regulator_bulk_enable()` is asynchronous in this tree and does not honour
  array order.** `drivers/regulator/core.c:5371-5403` schedules one async worker
  per supply and then waits for the whole domain:
  ```c
  for (i = 0; i < num_consumers; i++)
      async_schedule_domain(regulator_bulk_enable_async, &consumers[i], &async_domain);
  async_synchronize_full_domain(&async_domain);
  ```
  Therefore the legacy WCN3990 path does **not** guarantee that the
  `vddio` (VDD_IO/CX-MX) rail is electrically first, which is a documented
  WCN399x requirement (`pwrseq-qcom-wcn` enforces it through unit
  dependencies; the 2026 v4 cover letter states "first bring up VDD_IO, then
  bring up other voltages"). This contradicts earlier project statements that
  "bulk_enable array order = electrical order".
- **But it is not a 7.0 regression:** the same asynchronous implementation is
  present in `v6.14.0-sm8150` … `v7.0.0-sm8150` (verified with `git show` on
  the pinned repo tags). The 6.16/6.17 community references that are reported
  working use it too. So async order is a **general caveat**, not a
  differentiator between our unit and the working sibling.
- `regulator_enable()` is a silent no-op when another consumer already holds a
  vote or when the rail reports enabled (`core.c:3116-3179`); for RPMh the
  `is_enabled()` value is a cached software vote initialised to `-EINVAL`
  (`qcom-rpmh-regulator.c:256-261,493`). Nothing can re-sequence a rail that is
  already up.
- The four rails are **not** `regulator-always-on`/`regulator-boot-on` in the
  live DTB (verified by decoding the DTB); the core's 30 s "disable unused
  regulators" work can therefore power down bootloader-enabled rails whose
  enable state reads as unknown (`core.c:6805-6807`).

### Pre-enabled-rails scenario — assessment

Mechanism is *possible*: Wi-Fi and BT share the exact same four rail phandles,
and if anything (bootloader, WLAN power-up, another consumer) turned
VDDXO/VDDRF/VDDCH0 on before BT enabled VDD_IO, the intended order would be
violated and BT's "enable" would perform no electrical re-sequencing.

Evidence available:

- Wi-Fi (`ath10k_snoc`) only acquires regulator handles at probe
  (`drivers/net/wireless/ath/ath10k/snoc.c:1796-1823`); it enables them in
  `ath10k_snoc_power_up()`. On this unit WLAN never powers up (MPSS/WLFW path
  fails), and the post-failure regulator summary shows `use=0` for all four
  rails — so **Wi-Fi was not holding them** at the observed times.
- The 81 s-displaced manual unbind/bind reproduced the identical timeout after
  the driver itself had cycled the rails off/on (`bt-rebind-trace.txt`,
  `regulator state=enabled` for all four during the attempt). A bootloader-only
  pre-enable would not survive repeated driver-owned off/on cycles.
- Therefore the pre-enable scenario is **not supported by evidence**, but it is
  also not excluded for the *first* attempt after boot (bootloader state before
  the first `regulator_bulk_enable` was never captured). Marked UNVERIFIED.

---

## 4. Clocks and reset

- The `qcom,wcn3990-bt` binding lists **one optional** 32.768 kHz clock
  (`clocks` is not in `required:`). Our DT does not describe it;
  `qcadev->susclk = devm_clk_get_optional()` → NULL, and
  `clk_prepare_enable(NULL)` is a no-op (`hci_qca.c:2487-2493`). The WCN399x
  branch never sets a susclk rate.
- No upstream board describes a 32.768 kHz clock for a WCN3990 BT node; the one
  board with `clocks` uses a 19.2 MHz XO buffer. The clock is therefore
  assumed to be PMIC/always-on (INFERRED). Linux has no code that can gate or
  remove it on this board; no RPMh 32 kHz resource exists on SM8150
  (`clk-rpmh.c` offers CXO/LN_BB/RF clocks).
- `qcom-rpmhpd … sync_state() pending due to ad00000.clock-controller` in the
  live dmesg is caused by the camera clock controller never probing (config
  lacks SM_CAMCC_8150) and only clamps power-domain corners at max until sync;
  it does **not** remove power from the wireless rails.
- The only software-gated clock on the path is the QUP SE clock. The trace
  proves the SE was clocked and serialized bytes; see §2 of
  `phase2-evidence-audit.md` for the baud-accuracy caveat.
- **No enable/reset GPIO exists** for the WCN3990 on this board: the stock
  Android BT node has only three supplies and the vendor `bluetooth-power.c`
  driver has no GPIO/clock path for GM1901. Mainline correctly defines none.
  Any "missing board-level enable line" hypothesis would contradict the vendor
  DT and has no evidence.

---

## 5. Upstream power-sequencing state versus the pin

- The **provider** `drivers/power/sequencing/pwrseq-qcom-wcn.c` is merged in
  v7.0 (commit `0eb85f468ef5`, "power: sequencing: qcom-wcn: add support for
  WCN39xx", D. Baryshkov; binding `a5fae429ec2a`) and is in our kernel
  (`CONFIG_POWER_SEQUENCING=y`, `CONFIG_POWER_SEQUENCING_QCOM_WCN=m`).
  Its WCN3990 data: `vddio` handled as its own unit, then
  `vddxo/vddrf/vddch0/vddch1` bulk, then optional clock; `pwup_delay_ms = 50`
  is applied only as a target post-enable for the non-3990 targets — the
  WCN3990 BT/WLAN targets have **no** post-enable delay (`:270-278,340-347`).
- The **consumer** patch, `9f168e4de5fd` "Bluetooth: qca: enable pwrseq
  support for WCN39xx devices", is *not* in our kernel: it first appears in
  v7.1 and is present in this repo's 7.4 branches, where the WCN3990 case
  labels try `devm_pwrseq_get("bluetooth")` and fall back to the legacy path.
- Even with the consumer patch, our DT has no `qcom,wcn3990-pmu` node, so the
  driver would fall back to the legacy regulator path. Converting the DT would
  require a PMU node with `vddio/vddxo/vddrf/vddch0/vddch1` (the provider's
  bulk get requires **all** of them; GM1901 wires only `ch0`). A backport is
  therefore **not** justified as a fix: it models ordering that the legacy path
  already intends, and it adds a `vddch1` requirement this board does not have.
- The 7.1…7.4 releases contain no commit demonstrated to fix a silent WCN3990
  on a legacy-regulator/no-clock/no-enable-GPIO board (full list in
  `_analysis/phase2/upstream-history-dossier.md`). Do not propose a backport
  without a measurement that points at it.

---

## 6. What software can and cannot prove

Can prove (with the linux regulator/pwrpc APIs): which rails the driver
requested, when, in which call order, the programmed voltage selector, the
software enable/use counts, and the return codes.

Cannot prove: the actual PMIC output voltage/current and ramp, the state before
Linux took over, whether the module's pads are powered, whether the 32.768 kHz
clock is present, whether the ON pulse was decoded, or the chip's internal
power state. `regulator_summary` "use/open" are software counts
(`core.c:2501,6554-6558`); the RPMh `rpmh_write` ACK proves the RSC accepted a
command, not that a rail is at its set point.

---

## 7. Silent software failure paths found

1. `host_set_baudrate()` return values are ignored at `hci_qca.c:1796,1818` —
   a failed rate change would not abort the sequence (the trace shows ret=0).
2. `regulator_bulk_enable()` failures are returned (fine), but on rollback
   only per-supply failures are logged (`core.c:5406-5428`).
3. `qca_regulator_disable()` ignores `regulator_bulk_disable()`'s return
   (`:2325-2342`), so a stuck rail is never reported.
4. `qca_power_on()` clears `QCA_BT_OFF` even when `qca_regulator_init()`
   failed (`:1874`).
5. The retry loop re-runs the whole power cycle, so a hard electrical fault
   repeats identically — which is what the trace shows.
6. Our kernel's `hci_qca` never calls `regulator_set_voltage()` and never
   touches `susclk` (no DT clock), so the 3.0 V vs 3.312 V difference and the
   absent sleep clock are both silent by design.

---

## 8. Conclusions

- The **rail set, mapping and supply voltages of the DT are correct** for this
  board family; the only set-point difference to Android is `vddch0` at 3.0 V
  instead of 3.312 V (low-probability, unproven).
- The **legacy sequencing path matches what the working reference uses**
  (same async bulk enable, same 1–10 ms OFF-settle, no rail-settle delay), so
  software sequencing is not a *differentiating* defect between GM1901 and the
  working sibling. It remains UNVERIFIED for the first attempt when the
  bootloader's pre-Linux rail state is unknown.
- **No software-gateable clock or missing devicetree clock/enable line exists.**
  A 32.768 kHz-clock fault would be board-level and is UNVERIFIED; nothing in
  software can fix it.
- **Actual rail delivery to the module cannot be proven from software.**
  The decisive next measurement is the register/pad snapshot described in
  `phase2-next-experiment.md`, and, if that shows an unpowered module, the
  owner-level electrical procedure in the same document.
