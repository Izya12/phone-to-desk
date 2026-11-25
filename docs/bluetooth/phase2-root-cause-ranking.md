# Phase 2 — ranked root-cause hypotheses (GM1901 / WCN3990)

Prepared 2026-11-21. Offline, evidence-based ranking. Inputs: the critical
evidence audit (`phase2-evidence-audit.md`), power (`phase2-power-analysis.md`),
RX path (`phase2-rx-path-analysis.md`), Android comparison
(`phase2-android-comparison.md`), shared dependencies
(`phase2-shared-wireless-dependencies.md`), and the four analysis dossiers in
`docs/bluetooth/_analysis/phase2/`.

Labels: **CONFIRMED / STRONGLY SUPPORTED / INFERRED / UNVERIFIED /
CONTRADICTED**. No hypothesis is marked CONFIRMED: the current evidence does not
distinguish them at the module boundary.

> **RESOLVED AND CONFIRMED BY REPAIR 2026-11-21.** The executed measurement
> session showed that none of the classes below is the primary cause: the UART
> **RX pad (GPIO46) was muxed to GPIO**, not to `qup13`, by the wake-IRQ
> request in our own DTB, so the host could never receive. RX DMA was armed and
> error-free, `SE_DMA_RX_LEN_IN=0`, zero GENI interrupts for 2.03 s per attempt,
> and the hardware pin registers read GPIO43/44/45 = `qup13` (0x4) but GPIO46 =
> GPIO (0x0). The prepared one-variable fix (remove the wake interrupt) was
> flashed and **Bluetooth now works: firmware loads, `QCA setup on UART is
> completed`, `hciconfig` UP RUNNING, LE scan finds devices** — see
> [`phase2-fix1-results.md`](phase2-fix1-results.md) and
> [`phase2-padrx-results.md`](phase2-padrx-results.md). The ranking below is
> retained as the pre-experiment record; the new primary entry is
> **F0 — host RX pad mux defect (device tree), CONFIRMED**.

---

## 0. Established facts that constrain every hypothesis

1. The host submits and serializes all bytes: 16/16 writes completed at
   line-rate-consistent timing; pinmux is `qup13`; flow-control sequence is
   correct. (STRONGLY SUPPORTED)
2. RX DMA arming works at open/close (12 unpreps prove successful arms); no RX
   DMA completion and no zero-byte warning occurred during four 2 s waits.
   (OBSERVED, with proxy caveats)
3. No chip-side or pad-level electrical evidence exists. Software observability
   ends at the SE serializer/DMA-status boundary.
4. The DT contract (rails, pins, UART, wake IRQ) matches the board and the
   working community reference except for the wake-IRQ entry and the UART alias.
   (OBSERVED / UPSTREAM)
5. The verified-working community reference for this hardware family runs the
   **6.17** kernel (README/PLAN dates its BT success 2026-10-12; repo APKBUILD
   `pkgver=6.17.0`); its BT DT is functionally identical to ours.
6. Android's vendor stack reaches the same first command with the same pulse
   bytes/baud but 5–10× longer settling around the pulses; no vendor enable
   GPIO/clock/reset exists.
7. Bluetooth has no functional software dependency on MPSS/WLAN.
8. Failures are deterministic: four identical timeouts every cycle, across
   boots and an 81 s-displaced manual rebind.

---

## A. WCN3990 supply voltage incorrect or absent

- **Supporting:** rails are only *software-enabled*; actual PMIC output/ramp and
  board delivery are unmeasured. The mainline PA rail is at 3.0 V while Android
  sets 3.312 V; `vddio` is the shared 0.752 V CX/MX rail whose steady state is
  not proven. Vendor/community references do not prove this unit.
- **Contradicting:** the same four rails are used by the working 7 Pro port and
  by all SM8150 mainline references; post-failure summary shows the rails
  software-enabled during the attempt and correctly disabled afterwards; an
  absent rail would be a hard failure of the module's UART pads (untested).
- **Missing:** PMIC output voltage at the module; pad-level evidence.
- **Source:** `hci_qca.c:2298-2323,2344-2372`; RPMh regulator driver
  (`qcom-rpmh-regulator.c`); live DTB regulators.
- **Software-fixable:** only the 3.0→3.312 V set point via a DT constraint (or
  a vendor-style `regulator_set_voltage` in the driver); rail delivery is not.
- **Lowest-risk verification:** read-only pad/register snapshot (next
  experiment) + owner multimeter on the module (only with owner participation).
- **Confidence:** 10–15 % that a *set-point/absence* problem alone explains the
  failure; higher as a component of D.
- **Regression risk:** none for measurement; a voltage change is low risk but
  needs its own validation boot.

## B. Rails enabled in the wrong effective sequence

- **Supporting:** `regulator_bulk_enable()` is asynchronous in this kernel
  (`regulator/core.c:5371-5403`) and does not enforce the documented
  "VDD_IO first" requirement; a pre-enabled rail makes BT's enable a silent
  no-op (`core.c:3116-3179`). Bootloader state before the first attempt is
  unobserved; the four rails are shared with Wi-Fi.
- **Contradicting:** the same async implementation is present in v6.14–v7.0 and
  in the reported-working 6.17 reference; the driver's own disable/enable cycle
  was repeated in the manual rebind with the same failure; Wi-Fi is not powered
  and holds no votes in the observed state.
- **Missing:** rail-enable timestamps and RPMh write ordering in the first
  attempt; pre-Linux rail state.
- **Source:** `drivers/regulator/core.c:5371-5403,3116-3179`;
  `hci_qca.c:2312`.
- **Software-fixable:** yes in principle (enable `vddio` alone, delay, then the
  rest), but this is a *speculative* fix without evidence and would deviate
  from upstream.
- **Lowest-risk verification:** kprobe timestamps of the four
  `regulator_enable()` calls (part of the next experiment).
- **Confidence:** 5–10 % as the primary cause; UNVERIFIED, not rejected.
- **Regression risk:** low; ordering changes are local to WCN3990.

## C. A required low-frequency / XO clock is missing

- **Supporting:** WCN3990 has an optional 32.768 kHz sleep-clock input; it is
  not described on this board, on the working community reference, or on any
  upstream WCN3990 BT node. The boot chain, not Linux, owns it.
- **Contradicting:** no board describes it; the binding marks it optional;
  `susclk` is a no-op (`hci_qca.c:2487-2493`); no RPMh 32 kHz resource exists
  on SM8150; the 7 Pro unit works without it.
- **Missing:** any measurement of the clock at the module; the datasheet
  requirement is not public.
- **Software-fixable:** no (Linux cannot gate/ungate a PMIC always-on clock);
  only a DT description could document it, not create it.
- **Lowest-risk verification:** electrical measurement at the module (owner).
- **Confidence:** ≤5 %; effectively a hardware-only residual.
- **Regression risk:** n/a.

## D. The controller does not recognise / does not start from the UART power-on sequence

- **Supporting:** everything up to the SE serializer works; no RX completion;
  the chip may never leave power-off. The vendor HAL uses 50–100 ms OFF→ON and
  a ~20–100 ms pre-OFF settle vs mainline's 9.4–11 ms and ~ms; the 7.0 kernel
  differs from the attested-working 6.17 reference in GENI rate/clock selection
  and PM ordering; a module revision/board variant can require different
  settling. The 2019 upstream history shows this exact failure class existed
  for WCN3990 and that a "power-off pulse processing" delay was needed.
- **Contradicting:** the 6.17 working reference uses the same short mainline
  delays; pulse bytes and baud are identical to the vendor; pulse delivery at
  the pad is inferred, not proven.
- **Missing:** pad-level pulse observation; chip-side state; module rails
  current draw; response evidence.
- **Source:** `hci_qca.c:1399-1435,1764-1836`; vendor HAL sequence (Android
  comparison §1); upstream 2019 delay fix history.
- **Software-fixable:** possibly (increase settling, wake pattern) — candidate
  patch prepared but not deployed.
- **Lowest-risk verification:** next experiment first (separates D from F/G);
  then, if D is confirmed and the module is powered, a single module-level
  timing test (prepared, owner-authorized) — or the electrical procedure.
- **Confidence:** **35–45 %** as the leading class. It is a class, not one
  mechanism: supply delivery (A), ordering (B), clock (C), pulse timing, board
  wiring and module fault (J) all sit inside it.
- **Regression risk:** a delay-only patch is low risk and reversible (module
  reload) but must be validated on hardware.

## E. UART TX DMA completes but the physical TX waveform is invalid

- **Supporting:** no scope measurement; pad drive strength (2 mA) and bias
  configuration differ slightly from stock (TX pull-up in stock, bias-disable
  in mainline).
- **Contradicting:** line-rate-gated completion proves the SE serializer ran;
  live pinctrl shows the correct function and owner; the working community DT
  uses the identical bias-disable configuration; a 2 mA push-pull pad at 1.8 V
  is a normal UART drive.
- **Missing:** electrical waveform at the pad.
- **Software-fixable:** pinconfig only (bias/drive), no evidence it matters.
- **Lowest-risk verification:** pad-level sampling (next experiment can see the
  TX pad's idle level and, with a sampler, the pulse low period).
- **Confidence:** ≤5 %; CONTRADICTED as a *DMA/serializer* failure, UNVERIFIED
  as an electrical one.
- **Regression risk:** very low for measurement.

## F. WCN3990 responds electrically but GENI RX fails to capture it

- **Supporting:** the RX-completion proxy has silent-loss paths (ISR
  `RX_RESET_DONE` early return; `secondary_active`/`rx_dma_addr` guards);
  post-7.0 upstream fixed a GENI RX stall class (`b93062b6d8a1`, v7.2);
  the exact arming in the 2 s window and the ISR were never observed.
- **Contradicting:** a normal short response should produce `RX_EOT` within
  ~1.4 ms and reach `geni_se_rx_dma_unprep`; no zero-byte warning was logged;
  RX was armed at the two pre-command opens in the same boot.
- **Missing:** in-window `geni_se_rx_dma_prep` return, ISR events,
  `SE_DMA_RX_LEN_IN`, pad activity.
- **Source:** `qcom_geni_serial.c:872-922,1046-1130`;
  `qcom-geni-se.c:822-863,891-898`; upstream `b93062b6d8a1`.
- **Software-fixable:** yes if confirmed (backport/explicit re-arm of RX).
- **Lowest-risk verification:** next experiment directly (LEN_IN/ISR/pad).
- **Confidence:** **15–25 %**.
- **Regression risk:** a backport would be kernel-level; moderate; only after
  evidence.

## G. RX DMA not armed or not completing correctly

- **Supporting:** earlier reports themselves suspected `start_rx_dma` failure;
  the run never probed arming; `port->setup` caching and reopen sequences are
  subtle.
- **Contradicting:** 12 `geni_se_rx_dma_unprep` events prove successful arms at
  every close; `startup()` re-arms on every open; no `"unable to start RX SE
  DMA"` error in dmesg; the reopening immediately precedes the command.
- **Missing:** `rx_prep` return values in the exact window.
- **Source:** `qcom_geni_serial.c:872-889,1234-1250,1161-1176`.
- **Software-fixable:** yes if confirmed.
- **Lowest-risk verification:** `r:geni_se_rx_dma_prep ret=$retval` (next
  experiment).
- **Confidence:** 5–10 % (subsumed by F in practice).
- **Regression risk:** low.

## H. UART pinctrl / electrical bias / sleep state differs from Android

- **Supporting:** the only DT differences to the working reference are the
  wake-IRQ entry and the UART alias; stock has TX pull-up/RTS pull-down where
  mainline uses bias-disable.
- **Contradicting:** the working 7 Pro DT uses exactly our mainline pin
  configuration; live pinmux/pinconf show `qup13`, drive 2, bias-disable on all
  four pins; the wake-IRQ GPIO-request mux side effect is reverted by
  `geni_se_resources_on()` at every open (live dump confirms).
- **Missing:** pad-level bias/level measurement.
- **Software-fixable:** yes, DT-only.
- **Lowest-risk verification:** same as E (pad sampling); a no-wake-IRQ DTB
  variant is a zero-risk A/B if a DTB test is ever authorized.
- **Confidence:** ≤5 %.
- **Regression risk:** very low.

## I. A shared Wi-Fi/Bluetooth power dependency prevents startup

- **Supporting:** the same rails, the same module, and both radios fail on this
  unit; the working 7 Pro reference had Wi-Fi functional, so a module-level
  precondition established through the WLAN path cannot be excluded.
- **Contradicting:** BT enables its own rails and has no functional dependency
  on MPSS/WLAN; the Wi-Fi failure is MPSS/WLAN-firmware/userspace; post-failure
  rail state shows Wi-Fi holding nothing; the 81 s rebind reproduced the failure
  after full system up-time.
- **Missing:** module-level rail/precondition measurement.
- **Software-fixable:** not as a BT fix; fixing Wi-Fi might change module state
  but that is a separate project.
- **Lowest-risk verification:** pad/rail evidence (next experiment + owner
  meter).
- **Confidence:** 2–3 % as a *software* dependency; up to ~10 % as a hidden
  module-level precondition.
- **Regression risk:** n/a.

## J. Physical WCN3990 / board connection defect

- **Supporting:** everything software-side matches a working sibling; Bluetooth
  has never been observed working on this exact unit under Android (UNVERIFIED);
  deterministic, identical failure across boots and a full power cycle of the
  rails; the module's I/O pads have never been observed driving.
- **Contradicting:** a defective module would be unusual on a phone that was a
  daily driver; nothing else on the board fails; the 4-rail DT is enforced by
  the driver, so a fully dead chip would look exactly like this — no evidence
  either way.
- **Missing:** pad-level activity (chip TX/RTS), current draw, Android
  functional history.
- **Software-fixable:** no.
- **Lowest-risk verification:** pad/register snapshot first (cheap), then the
  owner-facing electrical procedure.
- **Confidence:** **10–15 %**; cannot be excluded and must not be declared.
- **Regression risk:** n/a.

## K. Other evidence-supported mechanisms

**K1 — 7.0-side GENI/hci_qca regression relative to the attested 6.17 working
reference.** The 6.17→7.0 delta includes GENI UART port allocation, `set_rate`
clock-source selection (`geni_se_clk_freq_match` + `SE_GENI_CLK_SEL`), SE
firmware-load staging and PM ordering; the RX/TX data paths are otherwise
unchanged. TX timings argue against a gross baud error, but the RX path was
never validated on 7.0 hardware in this family. Confidence 5–10 % as a
mechanism inside F/G.

**K2 — A board-level precondition that Android's WLAN bring-up establishes
(clock/rail steady state) and that neither mainline BT nor the broken Wi-Fi
bring-up establishes on this unit.** Technically identical to A/C/I; kept
separate only to make the working-vs-failing asymmetry explicit. Confidence
low, UNVERIFIED.

**K3 — Bootloader/ABL environment difference (erased DTBO).** Both our port and
the community 7 Pro port zero the active slot's DTBO to stop ABL overlays, and
the 7 Pro works; no evidence this affects BT. Rejected as a cause, kept as
environment parity note.

---

## Ranking (current evidence)

| Rank | Class | Confidence | Why |
| --- | --- | --- | --- |
| 1 | **D — controller does not start from the pulse/power sequence** (contains A/B/C/timing/board wiring) | 35–45 % | all host steps proven; no RX completion; vendor/Android timing differs; chip state unobservable |
| 2 | **F/G — controller answers, host RX loses it** | 20–30 % | RX completion proxy is weak, silent-loss paths exist, post-7.0 RX fix exists; unmeasured |
| 3 | **J — unit/board hardware fault** | 10–15 % | everything software matches a working sibling; Android functional history unverified |
| 4 | **A — rail voltage/absence (as distinct primary)** | 10–15 % | software enable proven, electrical delivery not; 3.0 V vs 3.312 V set point |
| 5 | **K1 — 7.0-side regression (inside F/G)** | 5–10 % | 6.17 is the attested-working version; RX path never validated on 7.0 |
| 6 | **B — effective rail order** | 5–10 % | async bulk enable removes the guarantee; same on 6.x, so weakly differentiating |
| 7 | **C — 32.768 kHz/XO clock absent** | ≤5 % | no board describes it; not software-gateable |
| 8 | **E/H — pad electrical/pinctrl** | ≤5 % | pin function/bias match the working reference; no scope data |
| 9 | **I — shared Wi-Fi dependency (software)** | 2–3 % | BT is functionally independent; Wi-Fi not enabled |

These probabilities are subjective weightings, not frequencies. The honest
statement required by the task is:

> **The current evidence cannot distinguish between a missing supply/rail
> delivery problem, an incorrect effective sequencing, a missing always-on
> clock, a controller that does not decode the pulse, and a defective module —
> because all of them live beyond the software observability boundary. It can,
> however, distinguish this whole class from a host-side receive-path loss, and
> that is the first thing the next experiment must settle.**

---

## Which hypothesis is software-fixable (summary)

| Fixable in software | Not fixable in software |
| --- | --- |
| F, G (RX re-arm/backport), D-timing (settling delays, wake pattern), B (explicit ordering), E/H (pin bias/drive), A set-point (3.312 V) | A actual delivery, C clock presence, J module/board fault, bootloader-only initialisation |

---

## Hypothesis-level success criteria (what would move each)

- D confirmed: no RX bytes *and* the module's RX/CTS pads are not being driven
  (chip off/unpowered) or are driven but no response after a corrected settling
  sequence.
- D with powered pads and a valid pulse → remaining sub-cause is chip-internal
  (clock/reset/fault) → electrical.
- F/G confirmed: `SE_DMA_RX_LEN_IN > 0`, or an ISR/handle_rx event inside the
  wait window, or pad toggling correlated with the command.
- J confirmed only by electrical/board evidence or by establishing that
  Bluetooth never worked under Android on this unit.
