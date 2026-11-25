# Phase 2 — shared Wi-Fi / Bluetooth dependencies (GM1901)

Prepared 2026-11-21. Offline, read-only. Scope limited to dependencies that
could matter for Bluetooth; this is not a Wi-Fi repair plan.
Labels: **OBSERVED**, **UPSTREAM**, **INFERRED**, **UNVERIFIED**.

---

## 1. Current Wi-Fi state on the unit (OBSERVED)

- `ath10k_snoc` binds `18800000.wifi` (`qcom,wcn3990-wifi`), and the only
  probe-time message is `supply vdd-3.3-ch1 not found, using dummy regulator`
  (the node has no ch1 rail on this phone; the driver treats it as optional).
- `remoteproc0` (modem/MPSS) starts from `qcom/sm8150/oneplus7/modem.mdt` and
  reports `fatal error without message`, then recovers; after recovery the
  same `-110`/crash cycle repeats when the WLAN path is triggered. No `wlan0`
  appears.
- Wi-Fi firmware (OOS12 `wlanmdsp.mbn`, OnePlus `board-2.bin`,
  `firmware-5.bin`) is installed; userspace has `rmtfs`, `tqftpserv`,
  `libqmi`, `qrtr`, NetworkManager — but no `pd-mapper` binary (the kernel
  `qcom_pd_mapper` may substitute).
- In short: the current Wi-Fi failure is **MPSS/WLFW firmware-plus-userspace
  bring-up on the modem subsystem**, not a WCN3990 rail failure.

## 2. What Bluetooth actually depends on (source-level)

WCN3990 Bluetooth is a self-contained host-attached function:

- Data path: QUPv3 SE13 UART (`0xc8c000`) → `hci_qca` → HCI. No MPSS, no ADSP,
  no QRTR, no IPA, no rmtfs.
- Power: four PMIC rails (see `phase2-power-analysis.md`), all shared with the
  Wi-Fi node by **the same DTB phandles**:
  `vdd-0.8-cx-mx`/`vddio` (PM8150 L1), `vdd-1.8-xo`/`vddxo` (L7),
  `vdd-1.3-rfa`/`vddrf` (PM8150L L2), `vdd-3.3-ch0`/`vddch0` (L11).
- Firmware: the BT patch/NVM are loaded by the **host** over the UART after the
  first successful version read; the Wi-Fi firmware is served by the modem
  subsystem. The two firmware paths are independent.
- Clocks: the BT node has no clock; the SE uses the QUP GCC clock. The Wi-Fi
  node uses `cxo_ref_clk_pin` (RPMH RF clock) and `qdss`; Bluetooth does not.
- Coexistence (WLAN/BT antenna sharing, `btcoex`) is a firmware-era feature; it
  cannot matter before the first HCI response.

**Conclusion (INFERRED, well supported by source and by the working 7 Pro
reference): there is no functional host-software dependency of BT bring-up on
MPSS/WLAN.** The Bluetooth failure cannot be "caused" by the MPSS crash through
any code path in this kernel.

## 3. Ways the two failures could still be linked (assessed)

| Possible shared mechanism | Assessment |
| --- | --- |
| Same rail voted/shared by Wi-Fi | Only via the regulator framework; each consumer votes independently. Wi-Fi does not enable rails in the observed state (post-failure `use=0`; `ath10k_snoc` enables in `ath10k_snoc_power_up()` which never runs). No evidence of interference. |
| Rail order/pre-enable by the WLAN path | Wi-Fi is not powered, so it cannot pre-enable anything on this unit. UNVERIFIED for the bootloader/first attempt only. |
| Shared 32.768 kHz / XO / always-on domain | Could be a module-level precondition that *Android* establishes through its WLAN bring-up, and mainline's WLAN never does here. No software evidence; would be board-level. This is the only plausible link and it is **UNVERIFIED**; it is also compatible with the working 7 Pro unit, where Wi-Fi works. |
| RPMh power-domain / `sync_state` interaction | The live `qcom-rpmhpd … sync_state() pending due to ad00000.clock-controller` only clamps corners at max because camcc never probes; it does not power anything down. Not a gate for BT. |
| MPSS firmware crash corrupting shared memory / remoteproc state | MPSS is a separate remoteproc; the BT core runs its own firmware loaded over UART. No shared-memory path exists in the BT boot flow. |
| Bootloader state common to both | Possible in principle (both radios are cold at boot), but no evidence; the 81 s-displaced rebind reproduced the BT failure after the system was fully up. |

**Do the two failures share one root cause? Almost certainly not at the software
level.** They share the same physical module/board, so a board-level power or
clock defect could in principle affect both, but the Wi-Fi failure has a
concrete, independent explanation (MPSS crash + WLAN firmware/userspace
bring-up) and does not require any hardware fault.

**Does the simultaneous failure strengthen any BT hypothesis?** Only mildly:
it strengthens the case that this GM1901 unit has never had a working
WCN3990-side bring-up under Linux, so "unit always cold / never validated" is a
real possibility. It does **not** strengthen a specific power-rail hypothesis,
because the Wi-Fi symptom is upstream of the rails.

## 4. What must not be done here

- Do not expand this investigation into Wi-Fi repair (separate project,
  `docs/phase3-wireless-plan.md`).
- Do not infer a BT root cause from the MPSS crash, and do not use "both radios
  fail" as evidence for a shared power fault without measurement.
- If the next BT experiment shows the module's I/O unpowered, the owner-level
  electrical check will cover the shared rails for both radios; that is the only
  legitimate point of convergence.
