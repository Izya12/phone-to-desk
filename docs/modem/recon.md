# Modem / cellular data — recon for OnePlus 7 (guacamoleb, GM1901, SM8150)

Scope: what it takes to get from the current state (MPSS already boots because
Wi-Fi needs it) to a **cellular data path**: IPA v4.1 -> `rmnet_ipa0` -> QRTR/QMI
-> ModemManager -> registration -> APN session. No hardware was touched and no
kernel/Docker build was run for this document. Kernel sources were read from
`build/kernel-src` (Linux **7.0.0**, tag `v7.0.0-sm8150`) and are never modified.

Labels: **OBSERVED** (this unit / this repository), **UPSTREAM** (source + board),
**INFERRED** (basis given), **UNTESTED**, **FAILED** (attempted).

Companion artifacts:
- DT fragment: [`dts/drafts/modem.dtsi`](../../dts/drafts/modem.dtsi)
- Kernel patches + dry-run report: [`patches/kernel/modem/`](../../patches/kernel/modem/)
- Hardware validation plan: [`hardware-plan.md`](hardware-plan.md)

---

## 1. TL;DR

| Item | State in our 7.0.0 tree | What is missing |
|---|---|---|
| MPSS remoteproc (PAS) | **UPSTREAM complete**: `qcom,sm8150-mpss-pas` -> `mpss_resource_init`, DT node enabled with the OOS11 firmware name. It is the Wi-Fi dependency that already runs. | nothing |
| GLINK / SMP2P / QRTR | **UPSTREAM complete**: `glink-edge` child consumed by `qcom_add_glink_subdev()`, `qrtr-smd` binds rpmsg `IPCRTR`, name service in kernel. | nothing |
| IPA v4.1 | **UPSTREAM present** (`ipa_data-v4.1.c`, `ipa_reg-v4.1.c`, `qcom,sm8150-ipa` match). Was *not* present in the 6.17 tree the reference port patched. | DT enable of `ipa@1e00000` (4 properties), `ipa_fws.mbn`, one robustness patch, and an RFC fix in the platform data |
| `rmnet_ipa0` | created by `ipa_modem_start()` only after the IPA QMI handshake with a running modem (`ipa_qmi.c:143-148`) | depends on the two lines above |
| firmware | `modem.mdt` + 31 `modem.bNN` (+jsn) + `wlanmdsp.mbn` present and hashed; **`ipa_fws.mbn` now extracted** — 41 280 B, sha256 `492fac9524f37f92…`, from the LineageOS OTA `vendor` `/firmware/ipa_fws.elf`, packaged by `firmware-oneplus-guacamoleb`; UNTESTED boot | install the firmware package (done offline) |
| userspace | rmtfs/tqftpserv/in-kernel pd-mapper already required for Wi-Fi; ModemManager absent from the current pmOS image | ModemManager (+ QMI tools), ordering, pre-online gating |

**The mainline-7.0 gap is no longer "IPA v4.1 does not exist" — it is DT +
firmware + userspace + one real driver robustness gap + one likely upstream
platform-data bug.**

---

## 2. Reference implementations (what they did and why)

### 2.1 nura / OnePlus 7 Pro port — IPA patches 0013–0016, verified 2026-10-13

`artifacts/ksrc/tmp/github/guacamole_nura/docs/PLAN.md:212-220`
(OBSERVED reference-repo document). On a 6.17 kernel that had **no** IPA v4.1:

| Patch | Purpose |
|---|---|
| `0013-net-ipa-add-ipa-v4.1-platform-data.patch` | new `ipa_data-v4.1.c` (QSB limits, 8 endpoints, resource tables, 24 IPA-local memory regions, interconnects/power), `IPA_DATA_VERSIONS += 4.1`, `extern ipa_data_v4_1`, `qcom,sm8150-ipa` match |
| `0014-...register-definitions.patch` | `reg/ipa_reg-v4.1.c` derived from v4.2 with five entries reverted to v4.0 values; `ipa_regs()`+`gsi_regs()` cases |
| `0015-...bound-gsi-trans-commit-wait.patch` | bounded `wait_for_completion_timeout()` in `gsi_trans_commit_wait()`, because the modem SSR notifier reaches it while the rproc lock is held |
| `0016-...v4.1-endp-init-ctrl.patch` | `ENDP_INIT_CTRL` (0x800, stride 0x70) for v4.1, used by `ipa_endpoint_program_delay()` below v4.2 |

Their DT and result (same file):
- `ipa@1e40000`/1e00000 with `qcom,sm8150-ipa`, SIDs, SPI 311/432, `RPMH_IPA_CLK`,
  interconnects memory/imem/config, `qcom,qmp`, `ipa-ap-to-modem`/`ipa-modem-to-ap`
  under `smp2p-mpss`, `qcom,gsi-loader = "self"`, `memory-region` = `pil_ipa_fw_region`
  (0x98b00000, 64 KiB), `firmware-name = "qcom/sm8150/oneplus7/ipa_fws.mbn"`.
- `ipa_fws.mbn` came from the LineageOS `vendor` partition `/firmware/ipa_fws.elf`,
  merged into one file (same shape as `pil-squasher`), packaged by
  `firmware-oneplus-guacamole`.
- Result: `IPA driver setup completed successfully`, modem starting/running
  events, **`rmnet_ipa0` created**, ModemManager creates the modem (`qcom-soc`,
  ports `qrtr0` and `rmnet_ipa0`), reads IMEI + MPSS revision; state
  `failed: sim-missing` (no SIM fitted). Cellular data itself **UNTESTED**.

### 2.2 hotdog-linux-bringup (OnePlus 7T Pro) — the same work, earlier and deeper

`artifacts/ksrc/tmp/github/hotdog-linux-bringup/work/ipa-v4.1/README.md`
(OBSERVED reference-repo document) records the bring-up history:
- r161–r164: probe reached IPA firmware load; `qcom,gsi-loader = "modem"` was
  proven wrong (modem never raises `ipa-setup-ready`; the SM8150 Echo firmware
  expects the AP to load IPA firmware like OxygenOS does).
- r165: merged single-file `ipa_fws.mbn` (41 280 B) from `vendor_a.img`
  `/firmware/ipa_fws.mdt + .b00..b04` via `debugfs`; `qcom,gsi-loader = "self"`;
  **setup completed and `rmnet_ipa0` appeared**.
- `docs/evidence/2026-08-12-ipa-v41-memory-map.md` extracts downstream
  `ipa3_ep_mapping[IPA_4_1]` (client -> endpoint/channel/TLV/AOS/EE), the two
  resource tables, QSB limits and the 24-region memory map. A no-SIM radio test
  (`qmicli -d qrtr://0 --dms-set-operating-mode=online`, NAS scan) reached
  `not-registered-searching` and camped on a real network — QMI/NAS work with
  no card.
- `docs/evidence/2026-08-18-ipa-ssr-notifier-deadlock.md` is the basis of patch
  0015: `ipa_modem_crashed()` runs from the rproc recovery notifier and issues
  command-channel transactions; an unbounded wait there wedges modem recovery.
- `docs/status.md:62` (hotdog): with a SIM and no PDC/MCFG bootstrap, DMS was
  exposed too early and **the modem restarted**; their answer was a gated
  pre-online owner with ModemManager removed from runlevels/D-Bus activation
  (`docs/evidence/2026-08-25-modemmanager-preonline-gate.md`). Treat as the
  primary SIM-stage hazard for us too.

`artifacts/ksrc/tmp/github/oneplus7pro-postmarketos` is near-identical to nura
(same `PLAN.md` rows, same patch behaviour).

---

## 3. Mainline 7.0.0 state — exact evidence

All paths below are relative to `build/kernel-src`.

### 3.1 IPA driver and platform data — already supports SM8150

| Fact | Evidence |
|---|---|
| `qcom,sm8150-ipa` is matched and gets `ipa_data_v4_1` | `drivers/net/ipa/ipa_main.c:648-651` |
| v4.1 platform data exists upstream | `drivers/net/ipa/data/ipa_data-v4.1.c` (483 lines, © 2025 Andrew Gigena); `IPA_DATA_VERSIONS := 3.1 3.5.1 4.1 4.2 ...` in `drivers/net/ipa/Makefile:9`; `ipa_data.h:245` |
| v4.1 register set exists upstream, including `ENDP_INIT_CTRL` | `drivers/net/ipa/reg/ipa_reg-v4.1.c:242,447`; `ipa_reg.c:117`; `gsi_reg.c:99-100` (v4.1 reuses `gsi_regs_v4_0`, i.e. GSI 2.0) |
| IPA firmware loader contracts | `ipa_main.c:71-72` `IPA_FW_PATH_DEFAULT "ipa_fws.mdt"`, `IPA_PAS_ID 15`; `:587-631` uses DT `memory-region` + `firmware-name` and `qcom_mdt_load()` + `qcom_scm_pas_auth_and_reset(15)`; `:731-760` `qcom,gsi-loader` = `self`|`modem`|`skip` (self requires SCM + `memory-region`) |
| `self` loads firmware and runs setup during probe | `ipa_main.c:886-909` -> `ipa_firmware_load()` -> `ipa_setup()`; `ipa_setup():111-166` ends with `ipa_qmi_setup()` |
| `rmnet_ipa0` is created by the IPA driver, after QMI handshake | `ipa_modem.c:22` `IPA_NETDEV_NAME "rmnet_ipa%d"`; `ipa_modem_start():298`; called from `ipa_qmi_ready()` -> `ipa_qmi.c:143-148`; requires the modem to be up and its IPA QMI service present (`ipa_qmi.c:504` lookup) |
| in-tree DT user of v4.1 | `arch/arm64/boot/dts/qcom/sm8150-xiaomi-raphael.dts:552-557` — exactly `status=okay`, `qcom,gsi-loader="self"`, `memory-region=<&ipa_fw_mem>`, `firmware-name=.../ipa_fws.mbn` |
| binding | `Documentation/devicetree/bindings/net/qcom,ipa.yaml:135-166` — `qcom,gsi-loader` enum self/modem/skip, `memory-region` maxItems 1, `firmware-name`; **there is no `qcom,ipa-fws` property in mainline** (that is a downstream name; the stock node `qcom,ipa_fws` maps to these three properties) |

### 3.2 IPA v4.1 platform data — cross-check against downstream

Compared `ipa_data-v4.1.c` against the downstream extraction in
hotdog `docs/evidence/2026-08-12-ipa-v41-memory-map.md`:

- **Memory regions: match** (same 24 offsets/sizes/canaries. Upstream adds
  `IPA_MEM_END_MARKER` at 0x2400, size 0, canary 1, which is harmless —
  `ipa_mem.c:220-253` accepts it and it duplicates the uc-ring canary write).
- **QSB limits: match** (`DDR 8/12`, `PCIe 4/12` read/write).
- **Resource groups: numerically equivalent** (upstream renames downstream's
  "unused"/"uC"/"fourth" rows as `MHI_DMA`/`UC`/`UNUSED_2`, same min/max).
- **`imem_addr = 0x146bd000`: correct for SM8150.** Stock OEM evidence:
  `artifacts/displayport/20261121-1640/stock-fdt4.txt:4441`
  `ipa_smmu_ap` => `qcom,additional-mapping = <0x146bd000 0x146bd000 0x2000>`.
  hotdog's hand-derived 0x146a8000 was flagged as an estimate; upstream is right.
- **`core_clock_rate = 125 MHz`** vs hotdog's 100 MHz estimate. Neither is
  hardware-verified here; no action.
- **One functional mismatch — `AP_MODEM_TX`:**
  upstream has `channel_id = 2, endpoint_id = 3`; downstream
  `ipa3_ep_mapping[IPA_4_1]` says `IPA_CLIENT_APPS_WAN_PROD = ep 2, chan 3`,
  and mainline sdm845 (`ipa_data-v3.5.1.c:103-106`) also uses ch3/ep2.
  Endpoint 3 is also used by `MODEM_AP_TX`, so `ENDP_INIT_*` for endpoint 3
  would be programmed twice. All other 13 endpoint rows match downstream.
  -> `patches/kernel/modem/0002-...` (RFC, INFERRED-STRONG; must be confirmed
  by the data test, can be dropped independently).

### 3.3 MPSS remoteproc, GLINK and QRTR — no DT changes needed

| Fact | Evidence |
|---|---|
| `qcom,sm8150-mpss-pas` matched to `mpss_resource_init` | `drivers/remoteproc/qcom_q6v5_pas.c:1584` |
| resource matches the stock OEM node exactly | `qcom_q6v5_pas.c:1253-1266`: `crash_reason_smem 421`, `pas_id 4`, `minidump_id 3`, `auto_boot false`, proxy PDs `cx`/`mss`, `ssr_name "mpss"`, `sysmon_name "modem"`, `ssctl_id 0x12`. Stock FDT `qcom,mss@4080000` (`stock-fdt4.txt:2567-2592`) has pas-id 4, smem-id 0x1a5 (421), sysmon-id 0, ssctl 0x12, minidump 3. |
| DT needs nothing beyond what base-working already has | `qcom_q6v5_pas.c:752-820` reads only `firmware-name`, `memory-region`, `iommus`, proxy PDs, `qcom,qmp`. No `qcom,halt-regs` (that is the MSS PIL driver, not PAS) and no `qcom,smem-dump` are read by this driver. |
| GLINK is created from the `glink-edge` child | `drivers/remoteproc/qcom_common.c:204-236` `of_get_child_by_name(..., "glink-edge")` -> `qcom_glink_smem_register()`; `sm8150.dtsi:2823` provides it |
| QRTR over GLINK is complete | `net/qrtr/smd.c` rpmsg driver matches channel `"IPCRTR"`, `MODULE_ALIAS("rpmsg:IPCRTR")`; the name service is in-kernel (`net/qrtr/ns.c`, called from `af_qrtr.c`), so no userspace `qrtr-ns` is needed (also OBSERVED on the device: `docs/wifi/qualcomm-dependency-chain.md:72-79`) |
| PD mapper (SERVREG) is in-kernel | `qcom_common.c` creates the `qcom_common.pd-mapper` auxiliary device on rproc prepare; `CONFIG_QCOM_PD_MAPPER=m` OBSERVED bound on the device (`docs/debian-migration/qualcomm-services.md:254-266`) |

### 3.4 Current DT / board state (installed DTB = `dts/guacamoleb/base-working.dtsi`)

OBSERVED (`dts/guacamoleb/inventory-*.txt`, dumps):
- `/soc@0/remoteproc@4080000` — `qcom,sm8150-mpss-pas`, **status=okay**,
  `firmware-name = "qcom/sm8150/oneplus7/modem.mdt"`, `memory-region` =
  memory@8d800000 (0x8dc00000 + 0x9600000 = 150 MiB), `qcom,qmp`, cx/mss PDs,
  modem SMP2P interrupts, `glink-edge`.
- `/soc@0/ipa@1e00000` — `qcom,sm8150-ipa`, **status=disabled**, with
  `reg` ipa-reg 0x1e40000+0x7000 / ipa-shared 0x1e47000+0x2800 /
  gsi 0x1e04000+0x28000, `iommus` = SIDs 0x520 and 0x521,
  interrupts SPI 311 + 432 + `ipa_smp2p_in` 0/1, interconnects
  memory/imem/config, `RPMH_IPA_CLK`, smem-states. Missing vs the in-tree
  raphael user: `status`, `qcom,gsi-loader`, `memory-region`, `firmware-name`.
- `/smp2p-mpss` has `ipa-ap-to-modem` (smem-state) and `ipa-modem-to-ap`
  (interrupt controller) — both referenced by the IPA node.
- `/reserved-memory/memory@98700000` = 0x98b00000 + 0x10000 (ipa_fw, correct
  for the OOS11 layout), `memory@98710000` = 0x98b10000 + 0x5000 (ipa_gsi).
- remark: node *unit addresses* in base-working are the upstream ones
  (`memory@987…`, `memory@8d8…`) while the `reg` values are the OnePlus common
  overrides (0x98b…, 0x8dc…). Fragments must reference the unit address, not
  the reg value.

The only required DT change is therefore the four IPA properties — see
`dts/drafts/modem.dtsi` (compiled OBSERVED with the project's `dtc:local`
container: ipa node ends up `status="okay"`, `memory-region` resolving to
phandle of memory@98700000, `firmware-name` set).

### 3.5 Kernel config

OBSERVED `build/kernel-src/.config` (and the pmaports config artifact
`artifacts/ksrc/pmaports-kernel-pkg/config-postmarketos-qcom-sm8150.aarch64`,
identical for these symbols): `CONFIG_QCOM_IPA=m`, `CONFIG_RMNET=m`,
`CONFIG_QRTR=m`, `CONFIG_QRTR_SMD=m`, `CONFIG_QCOM_Q6V5_PAS=m`,
`CONFIG_QCOM_PD_MAPPER=m`, `CONFIG_QCOM_RMTFS_MEM=y`,
`CONFIG_RPMSG_QCOM_GLINK_SMEM=m`, `CONFIG_QCOM_QMI_HELPERS=y`,
`CONFIG_QCOM_PDR_HELPERS=y`. **No config change is needed.**

---

## 4. GM1901 OEM board evidence

Sources: `artifacts/displayport/20261121-1640/stock-fdt4.txt` (OOS stock base
FDT, sha256 `1821fe1b…`) and `stock-dtbo1.txt` (OOS12 DTBO overlay, sha256
`c33df0d3…`). All OBSERVED read-only dumps.

### 4.1 Stock IPA node (`stock-fdt4.txt:4400-4432`)

- `compatible = "qcom,ipa"`, `reg` = **ipa-base 0x1e00000 + 0x34000**,
  **gsi-base 0x1e04000 + 0x28000**; interrupts 311 (ipa), 432 (gsi).
  Mainline re-splits this into ipa-reg/ipa-shared/gsi (the 7.0 ranges are
  already in the installed DTB and match the other mainline IPA generations).
- `qcom,ipa-hw-ver = 0xf`, `qcom,ipa-hw-mode = 0`, `qcom,ee = 0`;
  legacy properties: `qcom,use-ipa-tethering-bridge`,
  `qcom,modem-cfg-emb-pipe-flt`, `qcom,ipa-wdi2`, `qcom,use-64-bit-dma-mask`,
  `qcom,arm-smmu`, `qcom,smmu-fast-map`, `qcom,use-ipa-pm`,
  `qcom,bandwidth-vote-for-ipa`, `qcom,msm-bus,...` (5 cases / 4 paths).
  Only the mainline binding properties are portable; the rest is downstream-only.
- Child `qcom,smp2p_map_ipa_1_out/in` with `qcom,smem-states` /
  `interrupts-extended` and names `ipa-smp2p-out/in` — mainline equivalent is
  the `ipa_smp2p_out`/`ipa_smp2p_in` children of `/smp2p-mpss`, which the
  installed DTB already has.
- Sibling nodes: `ipa_smmu_ap` (SID 0x520, `iova-mapping`, and
  `additional-mapping` = 0x146bd000/0x2000 — this is the IMEM range that gives
  `imem_addr`), `ipa_smmu_wlan` (0x521, additional mapping 0x1e60000/0x80000),
  `ipa_smmu_uc` (0x522). **Discrepancy to keep in mind:** mainline dtsi and our
  DTB use SIDs `0x520/0x521`, hotdog's port used `0x520/0x522` (AP + uC). If
  IPA probe fails on IOMMU/uC setup, changing the second SID to 0x522 is the
  first falsifiable alternative (INFERRED; upstream raphael uses 0x520/0x521).
- `qcom,ipa_fws` (`:4451`): `compatible "qcom,pil-tz-generic"`,
  `qcom,pas-id = 15`, `qcom,firmware-name = "ipa_fws"`, `memory-region`.
  Mainline replaces this with `qcom,gsi-loader="self"` + `firmware-name` +
  `memory-region` on the IPA node.

### 4.2 Memory (150 MiB vs 160 MiB — the OOS11/OOS12 layout split)

| Region | Stock base FDT (OOS11 layout) | OOS12 DTBO overlay |
|---|---|---|
| modem (`modem_region`) | **0x8d800000 + 0x9600000 (150 MiB)** | fragment@82: **0x8dc00000 + 0xa000000 (160 MiB)** |
| pil_ipa_fw_region | **0x98b00000 + 0x10000** | fragment@85: 0x99500000 + 0x10000 |
| pil_ipa_gsi_region | 0x98b10000 + 0x5000 | fragment@86: 0x99510000 + 0x5000 |
| pil_video / slpi (shifted) | 0x96e00000 / 0x97300000 | 0x97c00000 / 0x98100000 |

Our working DTB follows the **OOS11 layout moved +4 MiB** (mainline OnePlus
common DT: adsp enlarged by 4 MiB, `mpss_mem 0x8dc00000 + 150 MiB`,
`ipa_fw_mem 0x98b00000`). That is exactly what the shipped OOS11 modem set
needs (firmware span computed below). The OOS12 160 MiB modem is a different,
bigger file set (LineageOS `modem` partition 157 790 208 B > 150 MiB) and is
**not** usable without reworking all following reserved regions — matches the
nura note "segment outside memory range" and is out of scope for this task.

### 4.3 GLINK / SMP2P / QRTR OEM names

- `soc/qcom,glink/modem`: `qcom,remote-pid = 1`, `mboxes`, `label="modem"`,
  `qcom,glink-label="mpss"`; child channels `IPCRTR` (QRTR), `fastrpcglink-apps-dsp`,
  `DS` (AT/modem data), `glink_ssr` (`stock-fdt4.txt:3144-3171`).
  Mainline only needs the edge; all channels are created dynamically and the
  only one QRTR uses is `IPCRTR`.
- `qcom,smp2p-modem@1799000c`: `master-kernel`/`slave-kernel`, plus
  `qcom,smp2p-ipa-1-out/in` (entry name `"ipa"`) and `qcom,smp2p-wlan-1-in`
  (`stock-fdt4.txt:12236-12264`). Mainline's `/smp2p-mpss` carries the same
  `ipa` entries (both endpoints) and modem in/out.
- `qcom,rmtfs_sharedmem@0` (`stock-fdt4.txt:4386`): `qcom,client-id = 1`,
  `guard-memory`; downstream allocates it dynamically. Mainline uses the fixed
  OnePlus address 0xf2901000 + 0x200000 (`base-working.dtsi:840-845`, client-id
  1, vmid 15) — already present and OBSERVED working with `rmtfs` for Wi-Fi.
- `qcom,rmnet-ipa` and `qcom,msm_gsi` nodes are downstream IPC-router/GSI
  glue with no mainline equivalent needed.
- `qmi-tmd-devices/modem0/*` (thermal mitigation) is downstream-only; mainline
  has no QMI TMD client for it. **No modem thermal mitigation exists in our
  stack** — monitor temperature during data tests (INFERRED).

---

## 5. Firmware inventory and requirements

Bundle: `artifacts/firmware/guacamoleb-bundle/qcom/sm8150/oneplus7/`.
OBSERVED, hashed 2026-11-25 (firmware-set sha256 over `name size sha256`
sorted lines = `0910cd1d…`):

| File(s) | Size | sha256 | Purpose |
|---|---|---|---|
| `modem.mdt` | 9 260 B | `a7051126a3442be520609a3d138344a4de8cc9869b4821edf95bfb89bc38be4d` | MPSS PAS header/hash table |
| `modem.b00…b31` (28 non-empty; b16/b22/b32 absent by design) | 75 876 135 B total | per-file hashes in `firmware-oneplus-guacamole/APKBUILD` of the reference repo; our copy is byte-compatible (same mdt) | MPSS segments |
| `modemuw.jsn` | 713 B | `e75d94b6…` | WLAN PD descriptor for the modem |
| `modemr.jsn` | 562 B | `d9fb1cfc…` | modem PD descriptor |
| `wlanmdsp.mbn` | 4 070 084 B | `c3c22b29…` | served to MPSS by tqftpserv (Wi-Fi/WLFW) |
| `ipa_fws.mbn` | **absent** | — | IPA firmware, loaded by the **AP** (`qcom,gsi-loader="self"`, PAS 15) |

`modem.mdt` ELF parse (OBSERVED, offline): 33 program headers — phdr 0 and 1
are `PT_NULL` metadata (filesz 0x454 / 0x1fd8; b01 exists for the second),
31 are `PT_LOAD`, of which three have `p_filesz == 0` (b16/b22/b32) and are
therefore never requested by `qcom_mdt_load()`. Loadable span is
**0x8dc00000 .. 0x97200000 = exactly 157 286 400 B**, i.e. the 150 MiB region
has **zero headroom**; any larger modem image fails with "segment outside
memory range". This confirms the OOS11 set is the correct one for the current
DT and that OOS12 cannot be used without moving regions.

### 5.1 Getting `ipa_fws.mbn`

Source OBSERVED: `artifacts/lineageos/lineage-24.0-20261115/…-signed.zip`
(1 206 107 801 B). Its `payload.bin` manifest (parsed offline) lists 21
partitions incl. **`vendor` = 1 073 741 824 B** and `modem` = 157 790 208 B.
Reference experience: the vendor partition carries `/firmware/ipa_fws.mdt` +
`ipa_fws.bXX` (hotdog) or a single `ipa_fws.elf` (nura) — both are the same
PAS image; a split copy must be merged into one non-split ELF (walk program
headers, write each segment at `p_offset`, the `pil-squasher` shape) because
the single-file loader path in `qcom_mdt_load_no_init()` uses
`qcom_mdt_bins_are_split()` to decide.

Extraction is an **offline, Linux-side step** (not done here; 1 GiB image):

```sh
python3 artifacts/ksrc/tmp/github/oneplus7-postmarketos/tools/payload_extract.py \
    artifacts/lineageos/lineage-24.0-20261115/lineage-24.0-20261115-nightly-guacamoleb-signed.zip \
    /tmp/lineage out/vendor          # full-OTA payload, stdlib-only extractor
debugfs -R 'ls -l /firmware' out/vendor.img        # find ipa_fws.*
debugfs -R 'dump /firmware/ipa_fws.elf /tmp/ipa_fws.elf' out/vendor.img   # or .mdt+.bNN
# split -> merged: write each PT_LOAD segment at p_offset (pil-squasher logic), then
install -Dm644 ipa_fws.mbn /lib/firmware/qcom/sm8150/oneplus7/ipa_fws.mbn
```

`firmware-name` in the DT draft is `qcom/sm8150/oneplus7/ipa_fws.mbn`; this file
is loaded by the **kernel firmware loader**, not tqftpserv. Verify the merged
file parses as a non-split qcom MDT before booting (same ELF check used above
for `modem.mdt`; expected size ≈ 41 KiB for the reference handset, ours must be
measured).

---

## 6. Userspace stack

Existing (already needed and proven for Wi-Fi; OBSERVED device state in
`docs/debian-migration/qualcomm-services.md`): `qrtr` kernel module + in-kernel
name service; in-kernel `qcom_pd_mapper`; `tqftpserv`; `rmtfs -s -P -r`;
udev; `/dev/qcom_rmtfs_mem1`; `/dev/disk/by-partlabel/{modemst1,modemst2,fsg,fsc}`.
Ordering: `pd-mapper` module loaded before modem start; `tqftpserv` before
`rmtfs`; `rmtfs -s` starts MPSS (kernel `auto_boot=false`).

Additions for cellular data (Debian 13 target; INFERRED/UNTESTED on trixie):

| Piece | Why | Notes |
|---|---|---|
| ModemManager (with QMI/`qcom-soc` plugin; Debian package version to confirm in the staged rootfs: `apt-cache policy modemmanager`) | detects the QMI modem over QRTR, needs a **net port** = `rmnet_ipa0`; without IPA it refuses the modem with "Failed to find a net port in the QMI modem" (nura) | Not installed on the current M2 image (OBSERVED: NetworkManager on the reference boot logs `org.freedesktop.ModemManager1 was not provided by any .service files`, `artifacts/m2-preflight/logbookd-analysis.txt:20`). Must be gated (see hazards): start it only after read-only QMI checks, or at least keep D-Bus auto-activation disabled |
| libqmi / `qmicli` | read-only diagnostics and the only safe first SIM probes: `qmicli -d qrtr://0 --uim-get-card-status`, `--dms-get-...`, `--nas-get-serving-system`; hotdog proved `--dms-set-operating-mode=online` + NAS scan work without a card | `--pdc-*` writes are persistent modem-EFS changes — owner decision required |
| `msm-modem`'s `msm-modem-uim-selection` (Alpine/pmOS package; nura device dependency) | selects the correct UIM application/slot on Qualcomm modems | no Debian package identified offline; either port the script or use ModemManager UIM selection — UNVERIFIED |
| `qrtr-lookup` (qrtr tools) | see which QMI services (UIM 0x09? DMS 0x02, NAS 0x03, WDS 0x01, PDC 0x24, IPA 0x31) MPSS published | userspace NS not needed; pure diagnostic |
| rmnet tooling (`ip` with rmnet support, or ModemManager's own QMAP setup) | QMAP mux links over `rmnet_ipa0` (`ip link add link rmnet_ipa0 name rmnet0 type rmnet mux_id 1`) — the APN bearer uses mux_id from WDS | `CONFIG_RMNET=m` already built |
| NetworkManager | picks up the WWAN modem via ModemManager; bearer/APN config | ensure it does not manage `usb0` (existing drop-in) |

Reference outcome to reproduce (nura, OOS11 firmware, no SIM):
"IPA driver setup completed successfully", `rmnet_ipa0` exists, ModemManager
creates the modem with ports `qrtr0` + `rmnet_ipa0`, reads IMEI and MPSS
revision, state `failed: sim-missing`.

---

## 7. Missing pieces (action list)

1. **DT**: enable `ipa@1e00000` with `qcom,gsi-loader="self"`,
   `memory-region` (ipa_fw), `firmware-name` — done in
   `dts/drafts/modem.dtsi`, compiles (OBSERVED dtc).
2. **Firmware**: extract and install `qcom/sm8150/oneplus7/ipa_fws.mbn` (§5.1).
   Without it probe stops at `Direct firmware load ... failed with error -2`.
3. **Kernel patch 0001** (bound `gsi_trans_commit_wait`): real 7.0 gap; protects
   modem recovery and any driver unregistering an SSR notifier.
4. **Kernel patch 0002 (RFC)**: AP_MODEM_TX mapping fix; keep for the first
   data test, drop if proven unnecessary.
5. **Userspace**: ModemManager + libqmi tools, ordered/gated as in §6 and the
   hardware plan; SIM-stage PDC/MCFG bootstrap is an open design gap (hotdog
   built a dedicated pre-online owner; we have none yet).
6. **Validation**: no SIM-first phases, then owner-provided test SIM with
   read-only QMI probes; see `hardware-plan.md`.

---

## 8. Hazards (read before any hardware action)

1. **EFS/NV writes are the main irreversible risk.** `rmtfs` must keep `-r`
   (read-only shadow) — without it the modem's writes go into the shared
   Android NV partitions `modemst1/2`, `fsg`, `fsc`. Those partitions are
   shared with the protected slot-B and are not ours to modify
   (`AGENTS.md` §A/B, `docs/debian-migration/qualcomm-services.md:466-484`).
   PDC/MCFG selection is a *modem EFS* write made over QMI, not via rmtfs; a
   `qmicli --pdc-load-config/--pdc-set-selected-config` (or ModemManager
   bringing DMS online before a config is selected) can persist state into the
   modem's own store. Treat any PDC write as a hardware-mutating step requiring
   separate owner authorization and a recorded before/after state.
2. **Slot B / partitions.** No flashing, no slot switch, no repartition.
   `rmsfs`/`rmtfs` only read `by-partlabel` nodes. Modem firmware comes from
   `/lib/firmware`, never from writing `modem_a/modem_b`.
3. **MPSS is the Wi-Fi firmware host.** `wlanmdsp.mbn` runs inside
   `wlan_pd` hosted by MPSS; a modem crash/SSR takes Wi-Fi down. Never
   rebind `ath10k_snoc` or stop/start `remoteproc0` while the modem is running
   (MSA region stays assigned; community port documents Qualcomm
   crashdump-mode reboots — `docs/wifi/mpss-root-cause.md:196`,
   `docs/wifi/qualcomm-dependency-chain.md:99-100`). Keep the independent
   Wi-Fi SSH channel for recovery; the `qcom,dload-mode` TCSR cookie is
   present in the working DT (`base-working.dtsi:651`).
4. **Modem crash during data bring-up is expected.** Patch 0001 bounds the
   IPA-side wait so recovery cannot wedge; still treat any `crash detected in
   modem` as a stop condition (capture, reboot, review).
5. **ModemManager pre-online race (with SIM).** hotdog's evidence: exposing
   DMS before the PDC/MCFG bootstrap caused a post-PIN modem restart. Our
   image has no MCFG catalog/bootstrap daemon. So: no SIM for phase C/D
   detection; for the SIM phase, first do read-only UIM/PDC queries and capture
   `PDC Get Selected Config`; do not let ModemManager set DMS online/register
   until that state is understood. (D-Bus auto-activation of ModemManager is a
   real bypass — hotdog had to patch the unit file.)
6. **Memory layout is exact.** Modem firmware span == 150 MiB region size, no
   slack. Do not mix OOS11 modem firmware with an OOS12 reserved-memory layout
   or vice versa.
7. **SMMU stream discrepancy** (§4.1): if IPA fails at IOMMU/uC init, the
   candidate alternative is SIDs 0x520/0x522 (hotdog) instead of 0x520/0x521
   (7.0 dtsi/raphael). Change one variable at a time.
8. **Thermal:** no mainline QMI-TMD client for modem rail throttling; watch
   `thermal_zone` temperatures during sustained data traffic (INFERRED).
9. **RF/regulatory:** the radio will only be enabled if the SIM/regulatory
   state permits; do not attempt to bypass. IMEI/NV reads only.

---

## 9. Residual unknowns (falsifiable next checks, all offline until authorized)

| # | Unknown | How to settle |
|---|---|---|
| 1 | Does the shipped `ipa_fws.mbn` match this MPSS build? | hash the extracted file, diff vendor builds (LineageOS vs stock `vendor_b`), keep one |
| 2 | Does upstream IPA v4.1 data (with/without 0002) work on guacamoleb? | hardware plan phase C: `IPA driver setup completed successfully`, `rmnet_ipa0` exists |
| 3 | SID 0x521 vs 0x522 for the IPA uC | phase C log: IOMMU/uC setup errors; try 0x522 |
| 4 | Is PDC/MCFG provisioned in this unit's modem NV? | read-only `qmicli -d qrtr://0 --pdc-get-selected-config` (no writes) before any online/registration step |
| 5 | Does ModemManager need `msm-modem-uim-selection` on this firmware? | phase D: UIM card status for both slots; IMSI/ICCID read |
| 6 | Does data flow need QMAP link creation or does ModemManager wire it? | phase E: inspect `ip link`, ModemManager bearer; manual `rmnet` link as fallback |
