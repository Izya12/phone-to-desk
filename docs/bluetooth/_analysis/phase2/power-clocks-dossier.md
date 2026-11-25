# Phase 2 — WCN3990 power & clock dossier (GM1901 / SM8150, pinned v7.0.0-sm8150)

Read-only source/DT/evidence analysis; no device touched. Kernel root = `artifacts/ksrc/linux-8e126db/` (pinned `8e126dbc`, tag `v7.0.0-sm8150`); full tree = `/root/ksrc-full` inside `pmos-build:2026-11-20`.

Labels: **OBSERVED** = printed on this unit or read verbatim from pinned files; **UPSTREAM** = source/DT convention shared by several boards; **INFERRED** = deduction with stated basis; **UNVERIFIED** = not established. "Provider" = `drivers/power/sequencing/pwrseq-qcom-wcn.c`.

## 0. Decision-relevant summary

1. `vddio = <&vreg_l1a_0p75>` @ 752 mV is the **standard SM8150 mainline convention** for the WCN3990 logic/CX-MX rail, not a GM1901 anomaly: flame and vayu use the identical four supplies, and the live DTB makes it the same phandle as the Wi-Fi node's `vdd-0.8-cx-mx`. The BT binding defines supply *names* only, no voltages, so 752 mV cannot be called a binding violation.
2. **New finding:** in the pinned 7.0.0 tree `regulator_bulk_enable()` is **asynchronous/parallel**, not sequential (`drivers/regulator/core.c:5391-5426`). The legacy hci_qca path therefore does **not** guarantee `vddio → vddxo → vddrf → vddch0`; the prior project claim "legacy path already enables VDD_IO first" (`docs/bluetooth/proposed-fix.md:142`) is false for this build. Whether the electrical order is actually violated is UNVERIFIED (needs kprobe timestamps).
3. The driver adds **no** delay between rail-enable and the 0xC0/0xFC pulses. The pwrseq provider's sequence is `vddio → other rails → optional clock → 50 ms`, also with **no inter-rail delay**.
4. Rails can be silently "already on": `regulator_enable()` returns 0 without any electrical re-sequence when the rail is already enabled or another consumer holds the vote (`core.c:3140-3164`). Pre-enable by bootloader/RPMh is possible but unproven; the 81 s rebind (rails driver-owned off beforehand) failed identically, so pre-enable alone is not sufficient.
5. **No BT clock is software-gateable on this DT.** `susclk` is NULL (`clk_prepare_enable(NULL)` is a no-op, `drivers/clk/clk.c:1172-1178, 1394-1400`), no 32.768 kHz reference is described anywhere, and no RPMh 32 kHz clock exists on SM8150 (`drivers/clk/qcom/clk-rpmh.c:501-518`). The `sync_state() pending` messages are a *holding*, not a gating, condition.
6. Software can prove **software votes only**; it cannot read back PMIC output voltage/current, bootloader pre-state, RSC execution beyond ACK, the 32.768 kHz clock, pulse decode, or chip boot.

## 1. What hci_qca.c actually does

### 1.1 Functions, lines, behaviour

| Site | Lines | Behaviour |
|---|---|---|
| `qca_soc_data_wcn3990` | `hci_qca.c:2121-2130` | vregs `{vddio 15 mA, vddxo 80 mA, vddrf 300 mA, vddch0 450 mA}` |
| `qca_init_regulators` | `2344-2372` | `devm_regulator_bulk_get()` + `regulator_set_load()`; stores bulk + count; array order = DT order |
| `qca_serdev_probe` WCN399x | `2450-2492` | `vregs_on = false` (`2463`); **no** `devm_pwrseq_get()` (only WCN6750/6855/7850 `2435`, QCA6390 `2496`); `bt_en` optional (absent here); `susclk = devm_clk_get_optional(...,NULL)` (`2487`) |
| `qca_regulator_enable` | `2298-2323` | pwrseq path only if `power->pwrseq`; `if (power->vregs_on) return 0;` (`2306-2308`); `regulator_bulk_enable()` (`2312`); `vregs_on = true`; `clk_prepare_enable(susclk)` (`2318`) |
| `qca_regulator_disable` | `2325-2342` | void; `regulator_bulk_disable()` return ignored; clears `vregs_on`; `clk_disable_unprepare()` |
| `qca_regulator_init` | `1764-1836` | if `!vregs_on`: close serdev → enable rails → open serdev (`1776-1787`); 2400 baud (`1796`); OFF pulse 0xC0 (`1797`); `qca_set_speed(INIT)` → host 115200 (`1818`); ON pulse 0xFC (`1826`); `qca_port_reopen()` (`1835`) |
| `qca_power_on` | `1838-1876` | WCN399x → `qca_regulator_init()` (`1862`); clears `QCA_BT_OFF` unconditionally even on failure (`1874`) |
| `qca_power_shutdown` | `2214-2273` | pwrseq path only if `power->pwrseq` (`2241-2245`); else 2400 baud, OFF pulse (`2252-2253`), `qca_regulator_disable()` (`2254`) |
| `qca_send_power_pulse` | `1399-1435` | flush; flow control on; write 1 byte; `wait_until_sent(100 ms)`; OFF `usleep_range(1,10) ms`; ON `msleep(100)` (`1429-1432`) |
| `qca_set_baudrate` | `1337-1389` | only used for speed change; WCN399x then `usleep_range(1,10) ms` (`1381`) |
| `qca_setup` | `1906-2082` | retry `1965`; `qca_power_on()` `1966`; `qca_read_soc_version()` `1986`; on error `qca_power_shutdown()` + retry, `MAX_INIT_RETRIES` = 3 (`:66`) at `2048-2065` |
| `qca_proto` | `2084-2097` | `init_speed = 115200`, `oper_speed = 3000000` |
| of_match | `2756-2775` (WCN3990 `:2763`) | `qcom,wcn3990-bt → qca_soc_data_wcn3990` |

Verbatim (`hci_qca.c:2298-2323`):

```c
	if (power->pwrseq)
		return pwrseq_power_on(power->pwrseq);
	/* Already enabled */
	if (power->vregs_on)
		return 0;
	ret = regulator_bulk_enable(power->num_vregs, power->vreg_bulk);
	if (ret)
		return ret;
	power->vregs_on = true;
	ret = clk_prepare_enable(qcadev->susclk);
	if (ret)
		qca_regulator_disable(qcadev);
```

### 1.2 Implemented ordering and delays

OBSERVED (`hci_qca.c:1764-1836, 1399-1435, 2312-2318`): (1) close serdev; `regulator_bulk_enable(4)`; `clk_prepare_enable(NULL)`; open serdev. (2) host 2400 baud (return ignored); OFF pulse 0xC0; `wait_until_sent`; `usleep_range(1,10) ms`. (3) host 115200 (`qca_set_speed` return ignored at `:1818`); ON pulse 0xFC; `wait_until_sent`; `msleep(100)`. (4) `qca_port_reopen()`; HCI `0xfc00` ~143.5 ms after "setting up wcn399x" (OBSERVED, `docs/bluetooth/wcn3990-initialization-analysis.md:141-149`).

There is **no** explicit delay between rail enable and the OFF pulse and no extra settling delay beyond `_regulator_do_enable()`'s `enable_time`/`off_on_delay` sleep (`core.c:2967-3048`); no WCN3990 rail supplies `off_on_delay`, and RPMh provides no `enable_time`.

**Pulse semantics (important):** the driver comment says the rails do not enable the module — the ON pulse does (`hci_qca.c:1405-1413`: "Powering up the power sources will not enable BT, until we send a power on pulse at 115200 bps"). INFERRED: pre-energised shared rails are a *designed* input to this protocol; the OFF/ON pulse pair is the actual chip power cycle.

## 2. Bulk / single enable semantics in the pinned 7.0.0 tree

### 2.1 Bulk enable is asynchronous — array order is not honoured

OBSERVED, `core.c:5391-5426`:

```c
	for (i = 0; i < num_consumers; i++)
		async_schedule_domain(regulator_bulk_enable_async, &consumers[i], &async_domain);
	async_synchronize_full_domain(&async_domain);
	/* If any consumer failed we need to unwind any that succeeded */
	for (i = 0; i < num_consumers; i++)
		if (consumers[i].ret != 0) { ret = consumers[i].ret; goto err; }
	...
err:
	for (i = 0; i < num_consumers; i++)
		if (consumers[i].ret < 0) pr_err(...);
		else regulator_disable(consumers[i].consumer);
```

- Each consumer is scheduled on the async workqueue and may run **in parallel on different CPUs** (`struct async_domain` has no serialising field: `include/linux/async.h:28-38`).
- Rollback on any failure disables the consumers that succeeded, in **array order**; failures only logged. A pre-enabled shared rail is de-voted on failure (refcount stays balanced).
- `regulator_bulk_disable()` is still **sequential in reverse array order** (`core.c:5441-5466`, loop at `5447`).
- Consequence (INFERRED): the four WCN3990 rails are requested concurrently; `vddio` is not guaranteed first. Prior docs asserting array order (`docs/bluetooth/wcn3990-initialization-analysis.md:119-121,254`) describe the historical sequential implementation, not this tree. v6.16 was sequential (UNVERIFIED here; that is the kernel where the sibling hotdog BT works, `docs/bluetooth/_analysis/hotdog-working-bt-dt.md:1-5`).

### 2.2 `regulator_enable()` can be a silent no-op

OBSERVED, `core.c:3116-3179`:

```c
	if (rdev->use_count == 0) {
		ret = _regulator_is_enabled(rdev);
		if (ret == -EINVAL || ret == 0) { ... _regulator_do_enable(rdev); }
		else if (ret < 0) { ... }
		/* Fallthrough on positive return values - already enabled */
	}
	if (regulator->enable_count == 1) rdev->use_count++;
```

- Another consumer already holds a vote (`use_count != 0`): whole block skipped, return 0, no electrical action.
- Rail already enabled (`is_enabled() > 0`): `_regulator_do_enable()` skipped, return 0, no off/on re-sequence.
- `is_enabled()` unknown (`-EINVAL`, the RPMh initial value): treated as off, enable request sent.
- RPMh OBSERVED (`drivers/regulator/qcom-rpmh-regulator.c`): `is_enabled()` returns cached `vreg->enabled` (`256-261`), initialised `-EINVAL` (`493`); enable first sends the cached voltage selector, then the enable command, both as `RPMH_ACTIVE_ONLY_STATE`, waiting for ACK (`263-286`, `197-209`). No PMIC output readback exists.

### 2.3 always-on / boot-on / late cleanup

OBSERVED (`core.c`): `always_on || boot_on` triggers `_regulator_do_enable()` unconditionally at registration and `always_on` increments `use_count` (`1644-1682`); `regulator_disable()` refuses to power down an `always_on` rail (`3251-3252`). DT systems get `has_full_constraints = true` and a **30 s delayed work** (`6863-6889`) that disables zero-use, non-always-on rails (`6788-6830`). Blind spot: if `_regulator_is_enabled()` is `<= 0` the cleanup assumes off and skips (`6805-6807`), so a never-touched RPMh (`-EINVAL`) bootloader-on rail survives.

## 3. Is `vddio = 0.752 V` correct for WCN3990 on mainline?

### 3.1 Binding facts

OBSERVED (`Documentation/devicetree/bindings/net/bluetooth/qcom,wcn3990-bt.yaml`): `vddch0/vddch1/vddio/vddrf/vddxo` are described only as handles ("VDD_IO", "VDD_RF", "VDD_XO", "chain 0/1 supply"); `required:` lists the four supplies (lines 39-44); `clocks:` is one optional "External low-power 32.768 kHz clock input" (lines 20-22). **No voltage, current or sequencing is specified.** The PMU binding (`.../regulator/qcom,wcn3990-pmu.yaml:26-49`) also names `vddio/vddxo/vddrf/vddch0`, `clocks`, `swctrl-gpios` without values.

### 3.2 Board comparison (pinned full tree, `grep -rl qcom,wcn3990-bt`)

| Board / DT | vddio | vddxo | vddrf | vddch0 | ch1 |
|---|---|---|---|---|---|
| sm8150-google-flame.dts:1186-1192 | `vreg_l1a_0p75` **752 mV** | l7a 1.8 V | l2c 1.304 V | l11c 3.0–3.312 V | — |
| sm8150-xiaomi-vayu-common.dtsi:1050-1057 | `vreg_l1a_0p75` **752 mV** | l7a | l2c | l11c | — |
| sdm845-* (db845c:1038-1046, oneplus-common, google-common, polaris, beryllium, shift, sdm850 yoga/w737/matebook) and msm8998-* | `vreg_s4a_1p8` 1.8 V | l7a | l17a | l25a | some `l23a` |
| qcs404-evb.dtsi | l6_1p8 | l5_1p8 | l1_1p3 | `vdd_ch0_3p3` | — |
| sda660-inforce-ifc6560.dts | l13a_1p8 | l9a_1p8 | l6a_1p3 | l19a_3p3 | — |
| sc7180-idp.dts | l10a_1p8 | l1c_1p8 | l2c_1p3 | l10c_3p3 | — |
| sm8150-hdk / sm8150-mtp / sm8150-microsoft-surface-duo | **no `qcom,wcn3990-bt` node at all**; only `&wifi` (hdk:711-720 uses the identical l1a/l7a/l2c/l11c rails; mtp:453-459 and duo:538-541 use board-specific WLAN rails) | | | | |
| GM1901 (local, live DTB `bt3-appended.dtb`) | `pm8150 ldo1` 752000/752000 | `pm8150 ldo7` 1800000 | `pm8150l ldo2` 1304000 | `pm8150l ldo11` 3000000–3312000 | — |
| hotdog r15 (working 6.16 reference, external) | `vreg_l1a_0p75` | l7a | l2c | l11c | — (`docs/bluetooth/_analysis/hotdog-working-bt-dt.md:71-79`) |

OBSERVED live DTB: BT child has exactly `compatible="qcom,wcn3990-bt"`, `firmware-name="crnv21.bin","crbtfw21.tlv"`, `max-speed=3200000`, four supply phandles, **no** `clocks`/`enable-gpios`/`pinctrl`. Phandles: `0xe2=pm8150/ldo1`, `0xe3=pm8150/ldo7`, `0xe4=pm8150l/ldo2`, `0xe5=pm8150l/ldo11`; the Wi-Fi node uses the **same four phandles** as `vdd-0.8-cx-mx`, `vdd-1.8-xo`, `vdd-1.3-rfa`, `vdd-3.3-ch0`.

**Verdict.** UPSTREAM: on SM8150 the WCN3990 logic rail is the 0.752 V CX-MX rail (`l1a`); 1.8 V `vddio` is the sdm845/msm8998-generation mapping (PM8150 S4). The GM1901 node is property-for-property flame/vayu/hotdog and matches live Wi-Fi rail sharing. INFERRED: **not** a plausible root cause; no evidence in tree, binding, or live DTB suggests a wrong rail. Electrical adequacy of 752 mV on this PCB remains UNVERIFIED without a schematic.

## 4. The 2026 pwrseq provider: sequence, delays, availability

OBSERVED (`pwrseq-qcom-wcn.c`):
- Units: `vddio-enable` enables the PMU VDD_IO *input* (`59-77`); `regulators-enable` `regulator_bulk_enable()`s the PMU LDO outputs (`79-97`, `329-335`: `vddxo,vddrf,vddch0,vddch1` — VDDIO excluded); `clock-enable` = `clk_prepare_enable(ctx->clk)` (`99-119`).
- WCN3990 target = `clock-enable` with deps `[vddio-enable, regulators-enable]` (`121-132`), so the core enables deps **in list order** (`core.c:756-772, 792-827`) → VDD_IO first, then other rails, then clock. Then `post_enable` = `msleep(50)` (`235-243`, `340-347`). **No delay between vddio and the other rails**; the only delay is 50 ms after the chain.
- `pwup_delay_ms = 50`, `has_vddio = true`; PMU `clocks` is `devm_clk_get_optional` (`526-529`). The provider never sends 0xC0/0xFC; pulses stay in hci_qca.

Availability OBSERVED:
- Config (`docs/evidence/2026-11-20-phase2-forensics/kernel-config.txt`): `CONFIG_POWER_SEQUENCING=y` (3768), `CONFIG_POWER_SEQUENCING_QCOM_WCN=m` (3769). Not loaded live (no pwrseq device, no dmesg line).
- `grep qcom,wcn3990-pmu` over the pinned DTS: **no user at all**. PMU nodes exist only for `qca6390-pmu` (sm8250 elish/qrb5165) and `wcn6855-pmu` families; none sets `clocks`.
- WCN3990 always takes the **legacy regulator path** (`hci_qca.c:2424-2501, 2450-2492, 2298-2318`); `devm_pwrseq_get()` exists only in WCN6750/6855/7850 and QCA6390 branches. `qca_power_shutdown()` uses pwrseq only if `power->pwrseq` (`2241-2245`).
- Wi-Fi in this tree *does* try pwrseq (`ath10k/snoc.c:1019-1042, 1790-1812`, `devm_pwrseq_get(...,"wlan")`); with no PMU node it falls back to its five direct supplies. Not a BT path.

INFERRED: enabling the provider would not change BT on GM1901 without a new PMU DT node; the legacy path already does "rails, then pulses" but on this kernel it does **not** guarantee VDD_IO-first (§2.1).

## 5. Shared rails / pre-enable scenario

- OBSERVED sharing: all four BT rails use the same phandles as the Wi-Fi node (§3.2). Post-failure `regulator_summary` (`artifacts/bt-investigation/20261121-live/regulator-summary.txt:18-19, 28-30, 46-48, 57-59`) shows each rail `use 0  open 2` with consumers `serial0-0-vdd*` and `18800000.wifi-vdd-*`. `use` = `rdev->use_count` (enable votes), `open` = `rdev->open_count` (handles) (`core.c:2501, 6554-6558`) → at dump time **no** consumer held an enable vote.
- OBSERVED: bootloader/ABL warm state is retained by RPMh until Linux votes and is unreadable from Linux → **UNVERIFIED** whether these rails were on at boot.
- OBSERVED: Wi-Fi only `regulator_bulk_get()`s at probe; rails are enabled in `ath10k_hw_power_on()` at WLAN start (`snoc.c:1019-1042`), which requires MPSS/QMI and was not observed (only the probe-time "supply vdd-3.3-ch1 not found", `artifacts/pmos/2026-11-21-bt/wlan-probe-diag.txt:21`). Wi-Fi did not enable them.
- OBSERVED: `regulator-always-on`/`regulator-boot-on` are **absent** for all four rails (live DTB nodes carry only min/max/initial-mode; the only always-on in the sm8150 board files is the fixed PM8150 S4 on MTP, `sm8150-mtp.dts:40-51`). Not a mechanism here.
- OBSERVED: the ~30 s late cleanup cannot see a never-voted RPMh rail (`-EINVAL` → assumes off, `core.c:6805-6807`); `dmesg-full.txt` has no `regulator ... disabling` lines, consistent with nothing known-on at 30 s.
- OBSERVED: first attempt at 6.0 s, retries at 8/10/12/14 s, and a manual unbind/rebind at 81 s reproduce the identical `0xfc00` timeout (`docs/bluetooth/wcn3990-initialization-analysis.md:141-182`; `artifacts/pmos/2026-11-21-bt/bt-rebind-trace.txt`). At 81 s the rails had been explicitly enabled then disabled by the driver, i.e. a clean software-controlled power-up was attempted, and the controller still answered nothing. INFERRED: pre-enabled rails / a reversed order cannot by themselves explain the 81 s failure (at most a first-boot contributor); the electrical order is still not proven legal.
- Settling it needs kprobe/tracepoint timestamps of `regulator_enable` (or `rpmh_write` per rail) plus `qca_send_power_pulse`, on cold boot **and** rebind; electrical confirmation needs a scope on the four rails.

## 6. Clocks, reset and `sync_state`

- OBSERVED binding: optional external **32.768 kHz** clock input (`qcom,wcn3990-bt.yaml:20-22`); `vddxo` is a supply rail, not a clock. No reset GPIO in the binding; chip enable is the 0xFC pulse (`hci_qca.c:1405-1413`).
- OBSERVED `susclk`: WCN399x branch uses plain `devm_clk_get_optional(..., NULL)` (`2487`) then `clk_prepare_enable(susclk)` (`2318`) — **no rate is set**. `SUSCLK_RATE_32KHZ` (=32768, `:60`) is used only in the non-WCN399x `default` branch via `devm_clk_get_optional_enabled_with_rate` (`2515-2516`). GM1901 has no `clocks`, so `susclk == NULL`; `clk_prepare(NULL)`/`clk_enable(NULL)` return 0 (`drivers/clk/clk.c:1172-1178, 1394-1400`), so this is a **silent no-op**. Even if a clock were added to DT it would only be prepared/enabled, never rate-checked.
- OBSERVED source of 32 kHz: not RPMh — the SM8150 RPMh clock provider exposes only `CXO`, `LN_BB_CLK2/3`, `RF_CLK1/2/3`, `IPA` (`clk-rpmh.c:501-518`); the Wi-Fi `cxo_ref_clk_pin` is `RPMH_RF_CLK2` (`sm8150.dtsi:4744-4745`); no 32 kHz RPMh clock exists. The provider's `clocks` unit (`pwrseq-qcom-wcn.c:99-119, 526-529`) could gate a board clock, but **no board supplies one** and no `qcom,wcn3990-pmu` node exists. INFERRED: the 32.768 kHz input must be PMIC/always-on (PM8150 XO/RTC-derived) or unused; UNVERIFIED which. `clk_disable_unused` (`dmesg-full.txt:411`, 0.5945 s) cannot touch a clock never registered/claimed.
- OBSERVED `sync_state` pending (`dmesg-full.txt:572-573`): `gcc-sm8150 ... sync_state() pending due to ad00000.clock-controller` and `qcom-rpmhpd ... same`. `ad00000` = camcc (`sm8150.dtsi:3838`); the live DTB camcc node has no `status` (enabled) but `CONFIG_SM_CAMCC_8150 is not set` (kernel-config.txt:6976) → it never probes. `CONFIG_FW_DEVLINK_SYNC_STATE_TIMEOUT is not set` (kernel-config.txt:1952) → strict fw_devlink, message printed, sync_state **not** forced (`drivers/base/core.c:1776-1796`). Effect: `rpmhpd_aggregate_corner()` clamps every PD to its highest corner while `state_synced == false` (`rpmhpd.c:879-885`), fixed only in `rpmhpd_sync_state()` (`1096-1124`). INFERRED: this **holds** boot votes / keeps domains high; it does not remove power, is conservative, and is not a WCN3990 gate or a cause of the no-response failure.

## 7. Observability: what software can and cannot prove

- `debugfs regulator_summary` prints `use_count` (votes), `open_count` (handles), `bypass_count`, cached opmode/voltage/current (`core.c:6541-6578`); per-rdev `debugfs .../use_count`, `open_count` (`5766-5769`).
- `/sys/class/regulator/*/state` calls `_regulator_is_enabled()` (`686-690`), which for RPMh is cached `vreg->enabled` (`qcom-rpmh-regulator.c:256-261`) — `unknown` until the first vote.
- `regulator_get_voltage()` for RPMh returns the cached selector (`231-254`), i.e. the requested setting, not a measured output. `rpmh_write()` ACK means the RSC accepted the command (`197-209`), nothing about the PMIC output.
- `/sys/kernel/debug/clk/clk_summary` and `pm_genpd` show software counts/states only; `trace_regulator_enable*` tracepoints (`core.c:2980, 3012, 3046`) and kprobes prove software call order/timing, not electrical state.
- **Cannot be proven by this kernel:** actual rail voltage/current/ramp; pre-Linux rail state; that an "enabled" rail is within spec; 32.768 kHz presence; that 0xC0/0xFC were decoded; the chip's internal reset/boot state. `dmesg-full.txt:374-401` "ldoX: Setting ...uV" lines are constraint application at registration; for RPMh the voltage is only *sent* on first enable.
- Those need board-level measurement; no software readback exists on this platform.

## 8. Silent failure paths (regulator/clock-related) in WCN3990 BT init

| # | Site | Silent behaviour |
|---|---|---|
| 1 | `hci_qca.c:2306-2308` | `if (power->vregs_on) return 0;` — skips enabling entirely if the driver believes rails on |
| 2 | `hci_qca.c:2318` + `2487` | `clk_prepare_enable(NULL)` when DT omits `clocks` returns 0 — no warning that the 32.768 kHz clock is unmanaged |
| 3 | `hci_qca.c:2325-2342` | `qca_regulator_disable()` void; `regulator_bulk_disable()` errors ignored; `vregs_on` cleared regardless |
| 4 | `hci_qca.c:2247-2255` | shutdown ignores OFF-pulse return and `host_set_baudrate()`; only "no error printed" |
| 5 | `hci_qca.c:1818` | `qca_set_speed(INIT)` return ignored in regulator-init path |
| 6 | `hci_qca.c:1417-1426` | pulse: short write not checked, `wait_until_sent()` return ignored, `hci_uart_set_flow_control()` return ignored |
| 7 | `hci_qca.c:1874` | `clear_bit(QCA_BT_OFF)` even when `qca_regulator_init()` failed |
| 8 | `hci_qca.c:2048-2065` | on failure: shutdown + 3 retries, final `-110`; hci0 stays registered (upper layers see failed setup, not power failure) |
| 9 | `hci_qca.c:2035-2046` | `-ENOENT`/`-EAGAIN` from firmware setup treated as success (ROM FW) — not reached here, but a mute path |
| 10 | `core.c:3140-3179` | `regulator_enable()` returns 0 for already-enabled rails without re-sequence and without any log |
| 11 | `core.c:5398-5403` | bulk enable loses array ordering; no consumer-visible indication |
| 12 | `qcom-rpmh-regulator.c:256-261, 273-283` | `is_enabled` is a cached vote; `-EINVAL` interpreted as "off" by core (`core.c:3145`), so a boot-on rail is re-voted silently |

## 9. Conclusions and falsifiable next checks

- **vddio 752 mV:** correct/standard SM8150 mainline mapping (UPSTREAM), matches Wi-Fi CX-MX sharing; not an anomaly, not a root cause.
- **Requirement vs driver:** provider models `VDD_IO → other rails → clock`, 50 ms, no inter-rail delay; legacy driver does `all four rails (async in 7.0.0) → port reopen → 0xC0 @2400 → 0xFC @115200 → 100 ms → reopen`, with no guaranteed VDD_IO-first and no post-rail settling before pulses.
- **Pre-enabled rails can violate order** in principle (silent no-op enables, unknown RPMh state, shared WLAN rails), but there is no evidence it happened; the 81 s clean rebind failed identically. **UNVERIFIED.**
- **Gatable clocks:** none for BT on this DT (`susclk` NULL, no 32.768 kHz description, no RPMh 32 kHz clock, provider unused); `sync_state` pending is a hold, not a gate.
- **Software cannot prove:** delivered voltage/current/ramp, pre-boot rail state, PMIC/RSC execution beyond ACK, 32.768 kHz, pulse decode, chip boot.

Cheapest discriminating software checks (no hardware change): (1) kprobe/trace `regulator_enable`/`rpmh_write` for `serial0-0-vdd*` plus `qca_send_power_pulse` on cold boot and rebind — is VDD_IO actually first, and how long between last rail and ON pulse? (2) capture `regulator_summary` **before** `qca_setup` to record the pre-state (software view only). (3) Run the same 7.0.0 build with a known-good flame/hotdog DT to isolate the async bulk change.

## Appendix — evidence index

- Pinned tree `artifacts/ksrc/linux-8e126db/`: `drivers/bluetooth/{hci_qca.c,btqca.c}`, `drivers/regulator/{core.c,qcom-rpmh-regulator.c}`, `drivers/power/sequencing/*`, `drivers/clk/qcom/clk-rpmh.c`, `drivers/pmdomain/qcom/rpmhpd.c`, `arch/arm64/boot/dts/qcom/{sm8150.dtsi,sdm845-db845c.dts,sm8150-*.dts}`.
- Full tree `/root/ksrc-full` (Docker): `sm8150-google-flame.dts`, `sm8150-xiaomi-vayu-common.dtsi`, `sm8250-xiaomi-elish-common.dtsi`, `Documentation/devicetree/bindings/net/bluetooth/qcom,wcn3990-bt.yaml`, `.../bindings/regulator/qcom,wcn3990-pmu.yaml`.
- Live evidence: `artifacts/bt-investigation/20261121-live/{bt3-appended.dtb,regulator-summary.txt,sysfs-state.txt,dmesg-full.txt}`, `artifacts/pmos/2026-11-21-bt/{bt-power-diag.txt,bt-rebind-trace.txt,wlan-probe-diag.txt}`, `docs/evidence/2026-11-20-phase2-forensics/kernel-config.txt`.
- Prior docs: `docs/bluetooth/{wcn3990-initialization-analysis.md,gm1901-dt-comparison.md,proposed-fix.md}`, `_analysis/hotdog-working-bt-dt.md`.
