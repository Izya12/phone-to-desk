# Qualcomm wireless dependency chain — SM8150 / WCN3990 on this kernel

Everything below is pinned to the **actual running kernel**: mainline `v7.0.0` plus the
postmarketOS `linux-postmarketos-qcom-sm8150` v7.0.0-sm8150 patch set (UFS, libbpf, vayu OTG,
guacamoleb DT, SMB5 — none touch the wireless stack). Sources used for verification were
downloaded to `artifacts/ksrc/v7.0.0/` and are cited as `path:line`.

Labels: **OBSERVED** (this unit), **UPSTREAM** (source, board-independent), **INFERRED**
(basis stated), **UNVERIFIED**, **FAILED** (attempted here).

## 1. The real graph (verified, not assumed)

```
                    +---------------------------------------------------+
   firmware files   |  /lib/firmware/qcom/sm8150/oneplus7/modem.mdt    |
                    |  + 30 modem.bNN segments                          |
                    +---------------------+-----------------------------+
                                          | PAS by qcom-q6v5-pas (SCM)
                                          v
  [1] qcom_q6v5_pas 4080000.remoteproc ---> MPSS (modem) rproc0  "running"
        |  subdevs at probe (qcom_q6v5_pas.c:830-841):                  |
        |    glink_smem | smd | pd-mapper(aux) | sysmon | ssr            |
        |                                                               |
        |   pd-mapper aux device is created on rproc *prepare*          |
        v                                                               |
  [2] qcom_pd_mapper.ko  (aux driver, "auxiliary:qcom_common.pd-mapper") |
        registers QMI SERVREG locator with sm8150_domains[]             |
        incl. msm/modem/wlan_pd -> services { "wlan/fw", ... }          |
        (qcom_pd_mapper.c:353-361, 510-517)                              |
                                                                        v
  [3] rmtfs (userspace, QRTR)  serves EFS: modemst1/2, fsg, fsc   <-- modem asks
        rmtfs -P -r -s  =>  starts this rproc itself (rmtfs.c run_rmtfs -> rproc_start)
                                                                        |
  [4] tqftpserv (userspace, QRTR TFTP)  serves raw firmware blobs  <-- modem asks
        /readonly/firmware/image/wlanmdsp.mbn
          -> /lib/firmware/qcom/sm8150/oneplus7/wlanmdsp.mbn  (translate.c:68-160)
                                                                        v
        +--------------------------- MPSS brings up WPSS "wlan_pd" ----------------+
        |  (using the PD map from [2] and the image from [4])                      |
        v                                                                          |
  [5] WLFW QMI service  (id 0x2a? hosted by the WLAN firmware inside wlan_pd)  <---+
        ^
        | ath10k_qmi qmi_add_lookup(WLFW_SERVICE_ID_V01)   (ath10k/qmi.c:1108)
        |
  [6] ath10k_snoc 18800000.wifi  (bound at boot; waits for WLFW)
        |  host_cap -> msa_info -> MSA assign -> msa_ready -> bdf download
        |  (qmi.c:121-320, 655-960)
        |  bdf = /lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin
        |        name "bus=snoc,qmi-board-id=ff"  (core.c:1561-1608)
        |  then: ath10k_snoc_fw_indication -> ath10k_core_register (snoc.c:1367-1395)
        v
  [7] mac80211 / cfg80211 -> phy0 -> wlan0 -> NetworkManager
```

Ordering constraint: **[2] and [3] must be in place before the modem's PD request**; [4] must be
serving when `wlan_pd` starts; [6] is already bound before all of it and must **not** be
rebound at any point.

## 2. Node-by-node record

| # | Component | Kind / config | Firmware dependency | Expected order | Observed state (this boot) | First failure | Required correction | Risks |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `qcom_q6v5_pas` (mpss) | module `=m`; OF modalias → udev autoload | — | earliest; provides rproc0 | **loaded**, rproc0 registered `offline` | none — the driver is fine | none | none |
| 2 | `qcom_pd_mapper.ko` | module `=m`; aux driver `auxiliary:qcom_common.pd-mapper` | — | **before** modem PD requests | **not loaded**, no aux device | missing SERVREG map for `wlan_pd` | `modprobe qcom_pd_mapper` before starting the modem (persist via `/etc/modules`) | if the module is missing/does not match root compatible, the modem cannot start `wlan_pd` (it would log `PDM: no support for the platform`) |
| 3 | `rmtfs` 1.3-r0 | userspace, OpenRC unit present, **not enabled** | serves `modemst1/2`, `fsg`, `fsc` (read-only shadow) | **before/at** modem start; `-s` *is* what starts the modem | **not running**, not in a runlevel | modem has no EFS store → early firmware abort (`fatal error without message`) | `rc-service rmtfs start` with `-P -r -s` (already configured: `rmtfs_avoid_writing="true"`) | NOT writable NV (see `deployment-plan.md §5`); a corrupt EFS on the unit would keep failing |
| 4 | `tqftpserv` 1.3-r0 | userspace, OpenRC `boot` runlevel | serves `wlanmdsp.mbn` (+ `modemuw.jsn`) from `/lib/firmware/qcom/sm8150/oneplus7/` | before `wlan_pd` start; already running | **running** (pid 1564) | none | none | serves from `firmware-name` dirname of *any* remoteproc → correct here because mpss `firmware-name = qcom/sm8150/oneplus7/modem.mdt` |
| 5 | `qrtr` | module `=m`, loaded | — | before any QMI | **loaded**, `PF_QIPCRTR` registered | none | none | — |
| 6 | QRTR name service | **in-kernel** `net/qrtr/ns.c`, started by `qrtr_ns_init()` from `af_qrtr.c:1299` | — | with `qrtr` | active | none | none — **do not install userspace `qrtr-ns`** | — |
| 7 | WLFW QMI service | provided by WLAN firmware in `wlan_pd` | `wlanmdsp.mbn` | after 2/3/4 | **absent** | WLAN PD never created | covered by nodes 2-4 | see `mpss-root-cause.md §5` |
| 8 | `ath10k_snoc` | module `=m`, autoload, bound | `board-2.bin`, `firmware-5.bin` (fetched only after WLFW) | bound at boot, acts last | **bound**, probe complete | nothing at probe | none | must not be unbound/rebound while the modem runs (MSA) |
| 9 | `cfg80211` / `mac80211` | `=m`, loaded | `regulatory.db` (+`.p7s`) | loaded | loaded | none | none | — |
| 10 | `NetworkManager` 1.58.1 (+`wpa_supplicant` 2.11) | installed, running | — | after `wlan0` | running, no Wi-Fi device | no `wlan0` | none (will pick up `wlan0` automatically) | per-connection random/stable MAC policy; irrelevant to SSH reachability |

## 3. What is *not* required here (verified against this kernel/board)

| Component often assumed mandatory | Verdict for GM1901 / v7.0 | Why |
| --- | --- | --- |
| userspace `qrtr-ns` (`qrtr` package) | **not required** | in-kernel NS: `net/qrtr/af_qrtr.c:1299` calls `qrtr_ns_init()`; `ns.c` implements lookups locally. Only `qrtr-libs` is installed on the unit and QMI already works that way for other components. |
| userspace `pd-mapper` daemon | **not required** | in-kernel `qcom_pd_mapper` auxiliary driver; `CONFIG_QCOM_PD_MAPPER=m`, alias present (`modules.alias: alias auxiliary:qcom_common.pd-mapper qcom_pd_mapper`). OnePlus 7 Pro port states the same (`docs/PORTING.md:66`). |
| kernel loading `wlanmdsp.mbn` (firmware loader / WCNSS PIL) | **not used** | no `wcnss`/`wpss` DT node on SM8150; the image is served by `tqftpserv` to the modem (`docs/PLAN.md` of the 7 Pro port). The kernel only fetches `board-2.bin`/`firmware-5.bin` via ath10k. |
| `qcom_wcnss_pil` / legacy `qcom,wcnss` | **not applicable** | legacy SoCs only (e.g. MSM8916/8996). |
| IPA (`ipa@1e40000`) / `rmnet_ipa0` / ModemManager | **not required for Wi-Fi** | IPA is the *cellular data path*; WLAN uses the WLFW QMI service and its own data path. No IPA DT node in our production DT. |
| `hexagonrpcd` / FastRPC / SLPI | **not required for Wi-Fi** | sensors/audio only. |
| ModemManager | **not required for Wi-Fi** | may be added later for cellular; not part of this bring-up. |
| `qcom,dload-mode` TCSR | **already present** | prevents reboot-with-Wi-Fi ending in Qualcomm download mode (`0004-…patch:123-134`); no action. |
| Device-tree changes | **none indicated** | node, 4 supplies, MSA `memory-region`, `mpss_mem`, `firmware-name` all present; bluetooth DT must stay untouched. |

## 4. Startup ordering that matters (race conditions)

1. **`pd-mapper` before the modem's PD request.** The auxiliary device exists only from
   `pdm_notify_prepare()` (`qcom_common.c:531-558`), i.e. when the rproc starts preparing.
   Loading `qcom_pd_mapper` *before* `remoteproc0` start is deterministic and costs nothing.
2. **`tqftpserv` before `wlan_pd` start.** Already satisfied (boot runlevel).
3. **`rmtfs` last among the services**, because `rmtfs -s` *starts the modem* itself
   (`rmtfs.c: run_rmtfs()` → `rproc_start()` after publishing the RMTFS QMI service). Do not
   start the modem by hand and then rmtfs; let rmtfs do it.
4. **Never `echo start > …/remoteproc0/state` while `rmtfs -s` is running** — two owners of the
   same rproc state machine. Choose one (the plan uses rmtfs).
5. **Never unbind/rebind `ath10k_snoc`** once the modem owns MSA; community port documents
   crashdump consequences, and our HISTORICAL-OBSERVED log shows a modem fatal error right after
   such rebinds.

## 5. Userspace file-path semantics actually implemented

- `tqftpserv` translates `/readonly/firmware/image/<name>` by scanning `/sys/class/remoteproc/*/firmware`,
  taking `dirname()` of the firmware value, then trying
  `<firmware_class.path>/<dir>/<name>`, `/lib/firmware/<updates>/<dir>/<name>`,
  `/lib/firmware/<dir>/<name>`, each with `.zst` fallback
  (`artifacts/ksrc/aports/tqftpserv-translate.c:68-160`). With `firmware-name =
  qcom/sm8150/oneplus7/modem.mdt` the request for `wlanmdsp.mbn` resolves to
  `/lib/firmware/qcom/sm8150/oneplus7/wlanmdsp.mbn` **OBSERVED to exist**. No `postmarketos/`
  prefix is needed on this distro.
- `rmtfs` 1.3 maps requests by *partition label* when `-P` is used
  (`storage.c:39-53`): `modemst1`, `modemst2`, `fsc`, `fsg` (+ OnePlus NV backups
  `oem_stanvbk`/`oem_dycnvbk` if requested), resolved under `/dev/disk/by-partlabel/`.
  With `-r` it opens the partition read-only and serves a RAM shadow buffer
  (`storage.c:83-110`, `fd_open` → `storage_populate_shadow_buf` → `open(file, O_RDONLY)`),
  so modem writes are **not** persisted.

## 6. MPSS DT/kernel contract verified (no change needed)

UPSTREAM `qcom_q6v5_pas.c:1253-1268` `mpss_resource_init`: `crash_reason_smem = 421`,
`pas_id = 4`, `firmware_name = "modem.mdt"` (overridden by DT `firmware-name`), `ssr_name =
"mpss"`, `sysmon_name = "modem"`, `ssctl_id = 0x12`, proxy PDs from `power-domain-names`.
Our DT supplies `power-domains = <&rpmhpd SM8150_CX>, <&rpmhpd SM8150_MSS>` with names
`"cx"`, `"mss"`, `qcom,qmp = <&aoss_qmp>`, `memory-region = <&mpss_mem>`, `smem-states` "stop"
(`sm8150.dtsi` → `sm8150-oneplus-common.dtsi:78-80`, `:450`). Boot log shows
`remoteproc0: modem is available`, so the contract is satisfied **OBSERVED**.

## 7. The `vdd-3.3-ch1` dummy-regulator message (explained, not a blocker)

UPSTREAM `ath10k/snoc.c:46-53` lists five supplies including `vdd-3.3-ch1`; `:1803` sets
`num_vregs = ARRAY_SIZE(ath10k_regulators)` when no `pwrseq` provider is resolved, so the driver
requests all five. Our DT provides the four rails the board actually has, therefore
`devm_regulator_bulk_get()` substitutes a dummy for CH1 and logs
`supply vdd-3.3-ch1 not found, using dummy regulator` **OBSERVED** every probe.
The WCN3990 on this board has no CH1 rail (OnePlus 7 Pro runs the same four). This is
informational; it does not fail the probe and does not block WLFW. If it ever becomes a
problem, the correct fix is a `pwrseq` node describing the four rails (upstream pattern), not
adding a fake `vdd-3.3-ch1-supply`.

## 8. Firmware/WMI compatibility notes (UNVERIFIED on this unit)

- The ath10k quiet-mode skip for WCN3990 (`QCA_REV_WCN3990` early return in
  `ath10k_thermal_set_throttling`) is **absent** from `v7.0.0`
  (`artifacts/ksrc/v7.0.0/drivers/net/wireless/ath/ath10k/thermal.c:130-155` has no such check).
  The OnePlus 7 Pro port carries it as patch `0009` because `WLAN.HL.3.2` crashed on the
  quiet-mode WMI command; their final firmware is the OOS12 `WLAN.HL.3.0.c8` that we also ship,
  with which the skip was not needed. Treat as a **conditional** follow-up only if the WMI phase
  fails with a quiet-mode trace.
- `WLAN.HL.3.2.0` (OOS11) is reported (UPSTREAM community evidence) to reject station vdev start
  under mainline ath10k. We ship `WLAN.HL.3.0.c8` (OOS12) — the compatible one.

## 9. Bluetooth coexistence (hard constraint)

- The WCN3990 is shared by BT (UART13, GPIO43-46, `qca` firmware, `hci_uart`/`btqca`) and WLAN
  (SNOC + the modem-hosted WLAN firmware). The **rails are shared**: Wi-Fi uses
  `vdd-0.8-cx-mx` L1A, `vdd-1.8-xo` L7A, `vdd-1.3-rfa` L2C, `vdd-3.3-ch0` L11C — the same four
  rails the working BT node votes (BT node supplies: `vddio` L1A, `vddxo` L7A, `vddrf` L2C,
  `vddch0` L11C).
- Each driver holds its own regulator votes; Wi-Fi power-up/down adds/removes only its own
  votes, so BT is not orphaned. **UNVERIFIED on hardware** — must be checked explicitly during
  validation (regulator refcounts in `/sys/kernel/debug/regulator/regulator_summary`, `hci0`
  state, HID connection, key/mouse events while Wi-Fi traffic runs).
- MPSS bring-up does **not** touch UART13, its pinctrl, or the BT supplies; it uses RPMh PDs
  (`cx`, `mss`). No DT change to the Bluetooth node is permitted or needed.
- The working BT configuration (no `&tlmm 46` wake interrupt, `pinctrl-names="default"` only)
  must remain byte-identical. The Wi-Fi path adds no DT change at all, which is the safest
  possible coexistence guarantee.

## 10. Summary of corrections required

| Correction | Type | Needs kernel/DT rebuild? |
| --- | --- | --- |
| Load `qcom_pd_mapper` before modem start (and persist in `/etc/modules`) | userspace/module | no |
| Start `rmtfs` (`-P -r -s`) — this starts MPSS | userspace/service | no |
| Keep `tqftpserv` running at boot (already true) | userspace/service | no |
| Verify WLFW/`wlan0`; then NetworkManager joins the AP | userspace | no |
| *(conditional)* ath10k quiet-mode skip | kernel patch | yes — only if WMI evidence demands it |
| *(conditional)* `ath10k_snoc` power-sequencing node (`pwrseq`) | DT | yes — only if CH1 warning becomes a real fault |
