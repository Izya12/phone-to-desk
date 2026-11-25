# MPSS / WLFW root cause — what fails, when, and why

Scope: locate the **earliest** failing subsystem on the path MPSS → WLFW → `ath10k_snoc` → `wlan0`
for OnePlus 7 GM1901, and separate "the modem failed" from "the Wi-Fi protection domain was
never created".

Evidence base (all this unit):
- HISTORICAL-OBSERVED session `artifacts/pmos/2026-11-21-bt/` — the only time MPSS was actually started.
- OBSERVED read-only state `artifacts/wifi/20261121-151417/` — current boot, MPSS never started.
- UPSTREAM sources pinned to the exact kernel: `artifacts/ksrc/v7.0.0/` (mainline v7.0.0;
  the postmarketOS fork adds only UFS/libbpf/vayu-OTG/guacamoleb-DT/SMB5 patches, none touching
  `ath10k`, `qrtr`, `remoteproc`).

## 1. The one experiment that was actually run (HISTORICAL-OBSERVED)

`artifacts/pmos/2026-11-21-bt/wlan-dyndbg.txt`, monotonic dmesg timestamps:

```
[ 135.045752] remoteproc remoteproc0: powering up modem
[ 135.045939] remoteproc remoteproc0: Booting fw image qcom/sm8150/oneplus7/modem.mdt, size 9260
[ 135.448385] remoteproc remoteproc0: remote processor modem is now up
   ...
[ 149.841718] ath10k_snoc 18800000.wifi: supply vdd-3.3-ch1 not found, using dummy regulator
   ...
[ 175.435798] qcom_q6v5_pas 4080000.remoteproc: fatal error without message
[ 175.435843] remoteproc remoteproc0: crash detected in modem: type fatal error
[ 175.436611] remoteproc remoteproc0: handling crash #1 in modem
[ 175.436618] remoteproc remoteproc0: recovering modem
[ 175.462978] remoteproc remoteproc0: stopped remote processor modem
[ 175.901977] remoteproc remoteproc0: remote processor modem is now up
```

State during that session (same directory):
- `mpss-start.txt`: `__START__ state=running`, `remoteproc0` firmware `qcom/sm8150/oneplus7/modem.mdt`;
  `lsmod` showed `qcom_q6v5_pas, qcom_pil_info, qcom_q6v5, qcom_sysmon, qcom_common, qcom_glink_smem`.
- `wlan-rebind-after-mpss.txt`: `qrtr`, `qrtr_smd`, `ath10k_snoc`, `ath10k_core`, `mac80211`,
  `cfg80211` loaded; driver symlink `18800000.wifi → ath10k_snoc` exists (bound).
- `wlan-probe-diag.txt` / `wlan-deferred-check.txt`: **no** `/sys/class/ieee80211/*`, **no** `phy0`,
  no `wlan0`; the only ath10k output is the optional-supply warning.
- **Not running during that session:** `rmtfs`; **not loaded:** `qcom_pd_mapper`.
- `wlan-force-rebind.txt` and `wlan-rebind-after-mpss.txt` show the operator manually
  `unbind`/`bind`-ing `ath10k_snoc` between 11:38 and 11:44 (same boot).

## 2. Stage classification (A … I from the task)

| Stage | Description | Verdict | Evidence |
| --- | --- | --- | --- |
| A | Before firmware loading | **PASS** | PAS request issued by `qcom_q6v5_pas`; `Booting fw image … size 9260` printed. Upstream: `qcom_q6v5_pas.c:769` allocates rproc with `desc->firmware_name`; DT `firmware-name` resolves (OBSERVED via sysfs). |
| B | During remoteproc authentication/loading | **PASS** (no error) | `remote processor modem is now up` at +0.40 s; no `qcom_scm`/PAS error. Segments fit `mpss_mem` (75 885 395 B of 157 286 400 B). |
| C | During remote processor startup | **PASS** | `remoteproc0/state = running`; ready + handover IRQs handled (no "Handover signaled" error). |
| D | Communication over QRTR (modem ↔ userspace) | **FAIL** | `rmtfs` absent → no EFS service on QRTR; `qcom_pd_mapper` absent → no SERVREG locator. Both are required for the modem to bring up its sub-systems. |
| E | WLFW protection-domain initialisation | **NEVER REACHED** | No WLFW QMI service; `ath10k_qmi` lookup (`qcom/kernel drivers/net/wireless/ath/ath10k/qmi.c:1108`) never resolves; no `ath10k: qmi …`/`firmware ready` output at all. |
| F | Modem-side firmware requests (TFTP) | **NEVER REACHED** | tqftpserv running but no client: no `/readonly/firmware/image/wlanmdsp.mbn` request logged, because the PD that would issue it was never started. |
| G | WCN3990 board-data selection | **NEVER REACHED** | `ath10k_qmi_bdf_dnld_send_sync()` runs only from `ath10k_qmi_event_msa_ready()` (`qmi.c:911-919`), i.e. after WLFW. |
| H | ath10k firmware init | **NEVER REACHED** | `firmware-5.bin`/`board-2.bin` are only fetched after `ath10k_snoc_fw_indication()` → `ath10k_core_register()` (`snoc.c:1367-1395`). |
| I | After firmware start, before netdev | **NEVER REACHED** | — |

**Conclusion: the earliest failure is stage D — the modem never received its EFS store and its
protection-domain map, so the `wlan_pd` was never created and WLFW never existed.** Everything
after that (no `wlan0`) is a consequence. The `fatal error without message` at t=175 s is a
*secondary* symptom, not the initial defect (see §3).

## 3. Interpreting `fatal error without message`

UPSTREAM: `drivers/remoteproc/qcom_q6v5.c:115-131`:

```c
msg = qcom_smem_get(QCOM_SMEM_HOST_ANY, q6v5->crash_reason, &len);
if (!IS_ERR_OR_NULL(msg) && len > 0)
	dev_err(q6v5->dev, "fatal error received: %s\n", msg);
else
	dev_err(q6v5->dev, "fatal error without message\n");
rproc_report_crash(q6v5->rproc, RPROC_FATAL_ERROR);
```

`crash_reason_smem = 421` for `qcom,sm8150-mpss-pas` (`qcom_q6v5_pas.c:1253-1257`). "without
message" = the modem raised its fatal SMP2P interrupt while SMEM id 421 was empty, i.e. the
modem firmware died **very early in its own boot**, before it wrote a crash reason. That is the
signature of "modem started, but one of its mandatory startup services is missing", not of a
rejected PAS image (which fails *before* `is now up`).

Two candidate triggers are consistent with the single available log; both are eliminated by the
correct bring-up procedure:

- **H-A (primary, INFERRED):** no `rmtfs` → the modem cannot open its EFS store (`modemst1/2`,
  `fsg`, `fsc`) and no `qcom_pd_mapper` → no SERVREG answer for `msm/modem/wlan_pd`; the modem
  retries and eventually self-terminates. Basis: UPSTREAM
  `drivers/soc/qcom/qcom_pd_mapper.c:510-517` (`sm8150_domains` includes `mpss_wlan_pd`,
  `domain = "msm/modem/wlan_pd"`, services `{"wlan/fw"}`), and the OnePlus 7 Pro port's documented
  statement that "the modem does not start without rmtfs" (`docs/PORTING.md:115`).
- **H-B (secondary, INFERRED):** the operator manually unbound/rebound `ath10k_snoc` twice while
  the modem was running (t≈149 s), which re-runs `qcom_scm` MSA assignment against a modem that
  owns the MSA region. The community port documents this exact hazard: "Do not test Wi-Fi by
  unbinding/rebinding `ath10k_snoc` or by stopping/starting `remoteproc0` at runtime: the MSA
  region stays assigned to the modem, and a reboot from that state has dropped the phone into
  Qualcomm crashdump mode" (`oneplus7pro-postmarketos/CLAUDE.md`, `docs/PLAN.md:157`).

Note the crash happened 26 s after the rebind and 40 s after modem start, and the remoteproc
recovered automatically (`handling crash #1`, `recovering`, back up in 0.5 s). No reboot, no USB
loss and no BT regression were recorded — consistent with a modem-side crash, not an AP crash.

## 4. What this rules out

| Rejected hypothesis | Why |
| --- | --- |
| Missing `ath10k_snoc` / wrong DT node | Driver binds `18800000.wifi`; node complete (`current-state.md §4`). |
| Missing WLAN firmware files | All three files present with expected hashes (`firmware-audit.md`). |
| MPSS image too large for `mpss_mem` | 75 885 395 B vs 157 286 400 B; PAS loaded and processor ran. |
| WLAN firmware (WLAN.HL.3.0.c8) rejected by ath10k | ath10k never reached the WMI layer; no evidence either way for this unit. |
| Regulatory/calibration problem | `regulatory.db` present; `wlan0` never existed, so regulatory cannot be involved. |
| GPIO46 / UART13 / BT regression causing this | Different subsystem; BT is fully functional this boot. |

## 5. What must be proven next (falsifiable)

Single experiment, one variable: **provide the two missing prerequisites and start the modem
through the intended path**, changing nothing else.

- Hypothesis: with `qcom_pd_mapper` bound and `rmtfs -P -r -s` running (tqftpserv already up,
  no `ath10k_snoc` rebinds), MPSS reaches `running`, the `wlan_pd` is created, WLFW appears, and
  `ath10k_snoc` proceeds to board-data download and `wlan0`.
- Success criteria (all observed in dmesg/sysfs, in order):
  1. `remoteproc0/state = running` and stays running ≥ 120 s;
  2. an auxiliary `qcom_common.pd-mapper` device bound to `qcom_pdm_mapper`;
  3. ath10k QMI output: WLFW server arrive / `firmware ready` / `board-2.bin` fetch;
  4. `wlan0` and `/sys/class/ieee80211/phy0` exist;
  5. no `fatal error without message`, no `crash detected`.
- Falsification: modem `fatal error` again *without* any ath10k rebind and with both services
  present → then the root cause moves to firmware/NV compatibility and the investigation stops
  for an evidence review (anti-loop policy: max 2 hardware experiments per unresolved cause).
- Do **not**: rebind `ath10k_snoc`, restart `remoteproc0` repeatedly, or reboot with the modem
  running beyond what the plan states.

## 6. Residual unknowns

- Whether this unit's modem NV (`modemst*`/`fsg`/`fsc`) is intact — UNVERIFIED (read-only; no
  process has opened it). A corrupt EFS would also produce an early modem crash; that is the
  first thing to suspect if the corrected experiment fails identically.
- Whether the OOS12 `wlanmdsp.mbn` is accepted by this specific modem firmware build — UNTESTED;
  it is the same combination the OnePlus 7 Pro port ships.
- Whether WLAN.HL.3.0 needs the ath10k quiet-mode skip that our v7.0 kernel lacks — UNTESTED;
  see `qualcomm-dependency-chain.md §8` and `deployment-plan.md` risk R4.
