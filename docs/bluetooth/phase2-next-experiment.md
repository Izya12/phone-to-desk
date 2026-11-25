# Phase 2 — the one next experiment: RX-engine / pad / rail-timing snapshot

> **EXECUTED 2026-11-21 (owner-authorized, one unbind/bind, runtime only).**
> Results, root cause and prepared fix: [`phase2-padrx-results.md`](phase2-padrx-results.md).
> Summary: RX was armed and error-free for 2.03 s per attempt (`SE_DMA_RX_LEN_IN=0`,
> zero GENI interrupts); hardware pin registers show GPIO46 (UART RX) muxed to
> **GPIO** (CFG=0x0) while GPIO43/44/45 are `qup13` (CFG=0x4) — the wake-IRQ
> request in our DTB steals the RX pad and, without a `sleep` pinctrl state, it
> is never restored. The text below is the pre-run specification, kept as the
> record of what was authorised and executed.

Prepared 2026-11-21. **Not executed.** Requires the owner's explicit
authorization for exactly this session (see §10). No flash, no reboot, no new
boot image, no system modification.

---

## 1. Question and falsifiable hypothesis

> **Q:** Is the WCN3990 silent at the module/pad boundary, or did it answer and
> the host lose the answer in the GENI RX path? And, in either case, is the
> module's I/O powered and was the RX engine armed during the 2 s window?

This is the single discriminator that the existing evidence cannot resolve
(`phase2-root-cause-ranking.md`, classes D vs F/G). It is a **measurement**
session, not another bring-up attempt: one unbind/bind cycle of the existing,
known-failing path, with new instrumentation and no behavioural change.

Falsification contract (pre-registered):

- If `SE_DMA_RX_LEN_IN > 0` at any timeout, or the GENI ISR/`handle_rx_uart`
  fires inside a wait window, or the RX pad (GPIO46) shows activity correlated
  with the command → **the controller answered; the failure is host RX**
  (class F/G), and the next step is a kernel-side RX fix candidate
  (`b93062b6d8a1` first).
- If RX DMA is proven armed, the ISR is silent, `SE_DMA_RX_LEN_IN == 0` for all
  four attempts, and the module-side pads show no activity/drive → **the
  controller never transmitted** (class S: power/pulse/module).
- If the module-side pads are floating/low while rails report enabled → the
  module's I/O is **not powered** (class A/J), which sends the investigation to
  the owner-level electrical check.
- If RX DMA was not armed after the reopen (`geni_se_rx_dma_prep` ret ≠ 0 or no
  prep call) → class G, software, immediately fixable.

---

## 2. What is measured (all read-only)

**Channel A — kprobe timeline (tracefs only).** Existing probes plus the
missing ones:

| Probe | Symbol | New value |
| --- | --- | --- |
| `rx_prep` / `rx_prep_ret` | `geni_se_rx_dma_prep` (exported, present) | proves arm/re-arm and return code |
| `rx_arm` (optional) | `qcom_geni_serial_start_rx_dma` | direct arming event (may be inlined; `add_opt`) |
| `isr` (optional) | `qcom_geni_serial_isr` | **the decisive missing datum**: any GENI interrupt inside the wait |
| `rx_unprep` | `geni_se_rx_dma_unprep` | completion/teardown as before |
| `rx_deliver` (optional) | `handle_rx_uart` | delivered byte count (`bytes=$arg2`) |
| `reg_en` / `reg_en_ret` | `regulator_enable` | four rail enables: order, concurrency, timestamps vs pulses |
| `opp_rate` | `dev_pm_opp_set_rate` | actual SE clock rate (`rate=$arg2`) → baud check |
| `tx_empty`, `set_rate`, `set_mctrl`, `tx_prep_ret`, `tx_done`, `qca_pulse`, `ver_req*`, `pm_resume/suspend`, `res_on/off` | as before | reference timeline |

**Channel B — four register/pad snapshots at each `qca_read_soc_version`
return (the `-110` moment, port still open, SE active).** Implemented with
kprobe `@ADDR` fetches (read-only, no `/dev/mem`, no writes):

1. Resolve the runtime virtual addresses of the SE13 ioremap (phys `0xc8c000`,
   16 KiB) and of the TLMM (phys `0x3100000`) from `/proc/vmallocinfo`
   (root-readable; lines carry `phys=0x…` and the vaddr range). **Abort if not
   found** — do not guess.
2. Add to `r:ver_req_ret` (all `:u32`):

| Field | Address (vaddr + offset) | Expected / meaning |
| --- | --- | --- |
| `jif` | `&jiffies_64` (control) | nonzero → RAM fetch works |
| `gstatus` | SE + `0x40` | bit12 `S_GENI_CMD_ACTIVE` should be 1 → S-cmd (RX) active |
| `dmamode` | SE + `0x258` | bit0 = 1 (DMA mode) |
| `sirq` | SE + `0x640` | S IRQ status (0 expected in a quiet window) |
| `mirq` | SE + `0x610` | M IRQ status |
| `rxirq` | SE + `0xd40` | DMA RX IRQ status (`RX_EOT`, `RX_DMA_DONE`, `AHB_ERR`, `RX_RESET_DONE`) |
| **`rxlen`** | SE + `0xd54` | **`SE_DMA_RX_LEN_IN` — bytes captured by the current RX DMA** |
| `mclk` | SE + `0x48` | `GENI_SER_M_CLK_CFG`: divider → actual baud |
| `clksel` | SE + `0x7c` | `SE_GENI_CLK_SEL` |
| `stale` | SE + `0x294` | `SE_UART_RX_STALE_CNT` (expected 160) |
| `cfg43..cfg46` | TLMM + `n*0x1000` | pad config; expected ≈ `0x84` (func `qup13`, ds2, bias-disable) → **fetch-validity check** |
| `lv43..lv46` | TLMM + `n*0x1000 + 0x4` | pad register: bit0 = input level of GPIO43(CTS)/44(RTS)/45(TX)/46(RX) |

3. The fetches happen in atomic kprobe context via
   `copy_from_kernel_nofault()`; a bad address produces a recorded `0`, not a
   crash. The `cfg4x ≈ 0x84` and `jif ≠ 0` fields validate the mechanism; if
   they are zero, Channel B is declared failed and only Channel A is used.

Baud check (offline): `sampling_rate = 16` for QUP ≥ 2.5,
`baud = clk_rate / (clk_div * sampling_rate)` with `clk_div` from `mclk` and
`clk_rate` from `opp_rate`. ±2 % is normal UART tolerance; > 5 % would be a new
finding (7.0 rewrote this path relative to the attested-working 6.17).

---

## 3. Exact procedure (outline; owner-run, one session)

Preflight (all read-only, stop on any mismatch):

1. `hostname` = gm1901; `/proc/device-tree/model` = "OnePlus 7";
   `/proc/version` contains `7.0.0-sm8150`; capacity ≥ 50 %; `/proc/uptime`
   recorded.
2. `boot_a` hash equals the known bt3 image `cd8e37cd9785…6ccb` and
   `/home/pmos/boot_a-rollback.img` is present with the first
   27,566,080 bytes hashing to `f94d801f8e17…4442` (do not write; just verify).
3. `ls /sys/kernel/tracing/kprobe_events`, `kprobes` in
   `/sys/kernel/debug/kprobes/list` empty, `tracing_on=0`,
   `events/kprobes/enable=0`, no stale probes.
4. Baseline captures: `dmesg`, `/proc/interrupts`, `regulator_summary`,
   `c8c000.serial/power/runtime_status`, `pinctrl-pins`, `pinconf-pins`.
5. Resolve `SE_VA`/`TLMM_VA` from `/proc/vmallocinfo` **on the host**, compute
   `VA + offset` values, substitute into the script; abort if missing.
6. Arm probes, enable events, verify with the safe `vfs_read` sanity event, then
   remove the sanity probe **before** reading the trace (the run-2 deadlock
   lesson).
7. Trigger exactly one `echo serial0-0 > …/hci_uart_qca/unbind` + `bind` as in
   run 3. Wait 14 s (four attempts take ≈8.7 s).
8. Capture: filtered trace, full trace, `dmesg`, `/proc/interrupts`,
   `regulator_summary`, `runtime_status`, pinctrl dumps.
9. Cleanup: `tracing_on=0`, `events/kprobes/enable=0`, clear
   `kprobe_events`, clear trace; verify `hci0` present and no WARN/oops in
   dmesg. **No reboot, no flash, no module load.**

Expected duration ≤ 3 min of phone time. The session is otherwise identical in
risk to the already-approved run 3.

---

## 4. Interpretation matrix (pre-registered, exhaustive)

| # | Condition | Conclusion |
| --- | --- | --- |
| 1 | `rxlen > 0` at any timeout | controller transmitted; host RX lost it → F/G; inspect `rxirq`/`sirq`/ISR for why; candidate `b93062b6d8a1` |
| 2 | ISR or `rx_deliver` between command TX and timeout, no bytes at HCI | F (delivery/parse layer), inspect status bits |
| 3 | `rx_prep_ret=0` after reopen, ISR silent, `rxlen=0`, `S_GENI_CMD_ACTIVE=1` | RX armed and idle → controller silent; go to pad rows |
| 4 | Pad GPIO46 (RX) input level is stable/driven (e.g. 1) and CTS GPIO43 shows a change after ON pulse | module I/O powered and at least partly alive → class S, chip-internal (pulse decode/clock/fault) |
| 5 | Pads GPIO43/46 read 0/floating, varying between samples, while rails report enabled | module I/O not driven → rail delivery/board class A/J → electrical check |
| 6 | `rx_prep_ret≠0` or no prep after reopen or `S_GENI_CMD_ACTIVE=0` | class G, software; fix and retest |
| 7 | `tx` pad GPIO45 reads 0 persistently between pulses | TX pad problem (E) — investigate GPIO/pin state |
| 8 | actual baud off > 5 % | new candidate: 7.0 rate programming; fix divider/source |
| 9 | rail `reg_en` entries are concurrent/interleaved and rail→ON gap is ~20 ms | documents B and the timing delta to vendor (V1/V2), no verdict alone |
| 10 | all fields zero (fetch failed) | Channel B failed; stay with Channel A and proceed to the electrical path |

Failure of the whole session (no trace, oops, probe reject): stop, clean up,
report; no retry without a new decision. This respects the "no repeated
experiment without new instrumentation" rule — there is new instrumentation.

---

## 5. Risks and mitigations

| Risk | Level | Mitigation |
| --- | --- | --- |
| kprobe on a wrong address (MMIO read) | low | fetched via `copy_from_kernel_nofault` (fault-tolerant, read only); validity gate `cfg≈0x84`/`jiffies` |
| Reading a suspended SE | low | all MMIO fetches occur at `ver_req_ret` while the port is demonstrably open/active; no `/dev/mem`, no asynchronous sampling |
| kprobe/trace overhead disturbing timing | low | 19+ probes are cheap; the failure is a 2 s HCI timeout, not a race; no behavioral change |
| Trace deadlock from reading `trace` while a probe is enabled | known | sanity probe removed before reads (run-3 procedure) |
| Unbind/bind cycle | same as approved run | runtime-only; `hci0` restored; no persistent change |
| USB SSH interruption | low | no power/reboot/GPIO actions; if lost, owner recovery = existing production boot image |
| Information-only result | medium | that is an acceptable outcome; the electrical path is pre-prepared (§9) |

**Rollback:** nothing persistent is written; cleanup is the kprobe/tracefs clear
above. Recovery path if the kernel misbehaves: owner-authorized reboot into the
existing `boot_a` (bt3) or the protected production image; both hashes are in
`AGENTS.md` context. No partition write is part of this experiment.

---

## 6. What this experiment deliberately does NOT do

No patch, no delay change, no wake pattern, no DT change, no firmware change,
no rail/GPIO manipulation, no second unbind/bind, no reboot, no flash, no
electrical probing, no Wi-Fi work.

---

## 7. Why this is the right single experiment

- It is the **only** available step that separates the two leading classes
  (module silent vs host RX loss) and it also produces the first pad-level
  evidence about whether the module is powered.
- It is cheaper and lower-risk than the alternatives: a timing-patch boot image
  (needs flash/reboot and tests one hypothesis only), a 6.17-kernel A/B
  (large, needs a new image), or immediate electrical probing (owner
  participation, disassembly).
- It has a pre-registered, exhaustive interpretation matrix: every outcome
  moves the ranking, including a "fetch failed" outcome.

---

## 8. Candidate fix (prepared, **not deployed**)

Only if Channel B proves the controller answered (row 1/2) or the pad rows
prove the pulse never left the host:

```diff
--- a/drivers/bluetooth/hci_qca.c
+++ b/drivers/bluetooth/hci_qca.c
@@ static int qca_send_power_pulse(struct hci_uart *hu, bool on)
 	/* Give to controller time to boot/shutdown */
 	if (on)
 		msleep(100);
 	else
-		usleep_range(1000, 10000);
+		msleep(50);	/* vendor HAL: 50-100 ms after 0xC0 */
```
plus, if the rail-timing channel shows a short rail-on→pulse gap, an optional
20 ms settle after `serdev_device_open()` in `qca_regulator_init()` before the
OFF pulse. Deployment options, in increasing risk: (a) rebuild `hci_uart.ko`
from the pinned source/defconfig and `insmod` it from `/tmp` at runtime
(no flash, reversible by unloading; requires a matching build, prepared
offline); (b) a new appended-DTB-only boot image (cannot carry this change —
it is driver code, so this would need a kernel image). Option (a) is preferred
if a timing test is ever authorized.

**Firmware precondition for any later-stage test:** our
`firmware-oneplus-guacamoleb` package installs no `crnv21.bin`/`crbtfw21.tlv`.
The extracted files exist in
`artifacts/phase3-wireless/20261121-103253/bluetooth_fw/`; installing them is a
file copy (owner-authorized, reversible), mandatory before a test that can pass
the version read.

---

## 9. If the answer is "module not powered / not driving" — electrical procedure (owner-facing)

This is the fallback, **not** executed and **not** prepared at test-point level.

- **Prefer a professional board-repair technician.** The WCN3990 is under an
  RF shield on a battery-connected board; fine-pitch probing is required and a
  slip can short a rail.
- **Required:** a boardview/schematic for GM1901 (not present in this
  workspace), a DMM, ideally a ≥100 MHz scope with a fine probe, ESD
  precautions. The phone must be opened and the battery disconnected for
  probing; the board must never be probed while powered on a bench without
  validated points and a safe method.
- **Measurements in order:** (1) the four rails at the PMIC output and at the
  module side (boardview points only) — expect 0.752 / 1.8 / 1.304 / 3.3 V;
  (2) the 32.768 kHz clock if a test point exists; (3) the UART TX pulse at the
  module's RX pin (0xC0 at 2400 baud and 0xFC at 115200 — a distinct low
  period; the ON pulse is ≈87 µs of byte time); (4) the module's TX line idle
  level and any activity after the ON pulse.
- **Stop conditions:** any uncertainty about a test point, any sign of board
  damage or heating, no boardview → stop and hand to a technician.
- **We do not provide pad coordinates, component designators or boardview
  data** — inventing them could destroy the phone.

---

## 10. Owner authorization gate (required, explicit)

> Approve exactly this: **one runtime-only, read-only-in-effect measurement
> session** on the running GM1901 (`boot_a` = bt3 image `cd8e37cd…`): arm 19–26
> kprobe events (including four read-only register/pad snapshots via kprobe
> `@ADDR`), perform **one** unbind/bind of serdev `serial0-0`, capture the
> trace and counters, then remove all probes; **no reboot, no flash, no module
> load, no DT change, no firmware change, no electrical probing**; evidence
> copied to `artifacts/bt-investigation/2026-11-22-padrx/`. Stop after this one
> session; no retry without a new decision.

The current session policy ("never ask for approval") does **not** substitute
for the project's hardware-authorization rule. Until this approval is recorded,
nothing in this document is executed.
