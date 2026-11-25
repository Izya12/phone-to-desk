# Upstream kernel-history dossier — WCN3990 Bluetooth, pinned `v7.0.0-sm8150`

Status date: 2026-11-21. Scope: upstream Linux history for the pinned SM8150 kernel and its
Bluetooth/power-sequencing/GENI-UART content. No device was touched. Existing project docs were
read-only; this file is new.

Labels: **OBSERVED** = read from the local git clone / baked tree in the `pmos-data` volume or
from workspace artifacts. **UPSTREAM** = public source/commit/lore record with URL. **INFERRED** =
deduction with stated basis. **UNVERIFIED** = not established.

Sources used: clone `/root/ksrc-verify` (repo `https://gitlab.postmarketos.org/soc/qualcomm-sm8150/linux`,
redirects to `gitlab.nura.eco`); full pinned tree `/root/ksrc-full` (v7.0.0-sm8150 build tree);
GitLab raw files at `6628e7d4c6b2` (Linux 7.4-rc1); `git archive` of
`arch/arm64/boot/dts/qcom` at that commit; lore.kernel.org via read-only fetch. The clone is
`--filter=blob:none` and the promisor remote refuses unauthenticated blob fetches, so commits/trees
were read with git, and file bodies for other revisions were fetched from GitLab raw URLs.

## 1. What pinned commit `8e126dbc` is (OBSERVED)

- Repo refs (OBSERVED, `git`): HEAD of the working clone is unrelated (`sm8150/6.17`, `6963e3800a8e`);
  the pinned object is independent of that checkout.
- `git log -1 8e126dbc4044ef2cec3ebe5754ddb05faa554af6`:
  - commit `8e126dbc4044ef2cec3ebe5754ddb05faa554af6`
  - Author/Committer: Ali Nasrullayev `<nesrullayev.ali@gmail.com>`, 2026-06-26 11:51:31 +0400
  - Subject: `arch: arm64: dts: qcom: vayu: Update firmware path`
  - Single parent `e79655d722c4`; **not** a merge commit.
- Tag (OBSERVED): `v7.0.0-sm8150` is an **annotated tag** (object `6c8b3f916cff`), tagger
  Pan Ortiz `<panjeoc@proton.me>`, 2026-08-05 18:50:19 +0000, message: **"Release based on 7.0.0"**.
  Tag points at `8e126dbc…` (`git tag --points-at` → `v7.0.0-sm8150`).
- `git describe`: `--tags` → `v7.0.0-sm8150`; `--tags --contains` → `v7.0.0-sm8150^0`;
  `--points-at` → `v7.0.0-sm8150`; `git tag --contains` → only `v7.0.0-sm8150`.
  The clone carries **9 tags, all `*-sm8150`** (v5.16.0-sm8150 … v7.0.0-sm8150); there are **no
  mainline tags** in this clone. Nearest release tag is exact; previous is `v6.17.0-sm8150`
  (2025-10-28).
- Mainline base (OBSERVED): `Linux 7.0` release commit `028ef9c96e96` (2026-04-12) is an ancestor
  of the pin. `git show 8e126dbc:Makefile` = `VERSION 7 / PATCHLEVEL 0 / SUBLEVEL 0`.
  Range `028ef9c96e96..8e126dbc` = 98 commits = 1 merge + 97 non-merge; the only merge is
  `e79655d722c4` "Merge branch 'mr/vayu-charging-dts' into 'sm8150/7.0-wip'" (2026-05-28), i.e.
  **branch-local**. Non-merge authors are SM8150 community developers only (Ali Nasrullayev 16,
  Nicola Guerrera 15, map220v 14, Andrew Gigena 13, Caleb/Casey Connolly 13, …). There is **no
  post-v7.0 mainline merge** in the pinned ancestry.
- Branch topology (OBSERVED): the tag sits on `origin/sm8150/7.0-wip`; the branch tip is
  `3c32d6a95642` (2026-09-12, vayu max design voltage), **2 commits ahead** of the tag
  (`b8e1eea25c09` 2026-08-31 USB OTG; `3c32d6a95642` 2026-09-12). Neither touches Bluetooth.
- Classification: the pin is **the annotated release tag of the SM8150 community kernel tree,
  whose tree is vanilla Linux v7.0 plus SM8150/OnePlus board patches** — not a plain v7.0 tag and
  not an rc.

## 2. WCN399x power-sequencing history (OBSERVED commit ids; UPSTREAM lore links)

`git log --all -- drivers/power/sequencing/pwrseq-qcom-wcn.c` and `--grep` results, with first
mainline release determined by ancestry against release-marker commits in the clone:

| Date | Commit | Author | Subject | First release | In pin |
|---|---|---|---|---|---|
| 2018-08-03 | `fa9ad876b8e0` | Balakrishna Godavarthi | Bluetooth: hci_qca: Add support for Qualcomm Bluetooth chip wcn3990 (legacy regulators; no clock mentioned) | base history (pre-v5.x) | yes (base) |
| 2024-06-05 | `2f1630f437df` | Bartosz Golaszewski | power: pwrseq: add a driver for the PMU module on the QCom WCN chipsets | base history | yes (base) |
| 2026-01-06 | `0eb85f468ef5` | Dmitry Baryshkov | **power: sequencing: qcom-wcn: add support for WCN39xx** | v7.0-rc1 | **yes** |
| 2026-01-06 | `a5fae429ec2a` | Dmitry Baryshkov | regulator: dt-bindings: qcom,wcn3990-pmu: describe PMUs on WCN39xx | v7.0-rc1 | **yes** |
| 2026-01-19 | `afcf3ec615c9` | Dmitry Baryshkov | wifi: ath10k: snoc: support powering on the device via pwrseq | v7.0-rc1 | yes |
| 2026-02-07 | `ecfcae7885f1` | Dmitry Baryshkov | power: sequencing: qcom-wcn: fix error path for VDDIO handling | v7.0-rc1 (pull tip) | **yes** |
| 2026-02-12 | `9ff5ff0b9175` | Hans de Goede | Bluetooth: hci_qca: Fix BT not getting powered-off on rmmod | v7.1-rc1 | **no** |
| 2026-02-12 | `7e2e1e585935` | Hans de Goede | Bluetooth: hci_qca: Fix confusing shutdown()/power_off() naming | v7.1-rc1 | **no** |
| 2026-03-11 | `99b2c531e0e7` | Dmitry Baryshkov | Bluetooth: qca: fix ROM version reading on WCN3998 chips | v7.0-rc5 | **yes** |
| 2026-03-11 | `9f168e4de5fd` | Dmitry Baryshkov | **Bluetooth: qca: enable pwrseq support for WCN39xx devices** (consumer) | **v7.1-rc1** | **no** |
| 2026-08-19 | `4e93c65f8782` | Ibrahim Abdelkader | Bluetooth: hci_qca: Do not write to the serial port after it is closed | v7.3 | no |
| 2026-10-04 | `dbd674ccf30f` | François Roux | power: sequencing: qcom-wcn: power off WLAN at probe | v7.3 | no |
| 2026-09-04 | `295eeaf2c654` | Loic Poulain | power: sequencing: qcom-wcn: Report power controllability | v7.4-rc1 | no |

Provider-side state in the pinned tree (OBSERVED, `/root/ksrc-full`,
`drivers/power/sequencing/pwrseq-qcom-wcn.c`):
- WCN3990 data exists: `pwrseq_wcn3990_vregs[] = { "vddxo","vddrf","vddch0","vddch1" }`,
  `has_vddio = true`, `pwup_delay_ms = 50`, WCN3990-specific `match` (:330-345, :400-440);
  `qcom,wcn3990-pmu` is in the OF match table (:549-581), as are wcn3950/3988/3991/3998.
- Unit dependency order is explicit: `vddio` unit → `vregs` unit → optional `clock-enable` unit
  (:95-128), i.e. the provider models VDD_IO-first, then other rails, then clock.
- WLAN enable GPIO is still requested `GPIOD_ASIS` with the old FIXME (:507-524) — fixed only by
  `dbd674ccf30f` (v7.3, post-pin; WCN7850/PCIe regression, not WCN3990).

Consumer-side state in the pinned tree (OBSERVED, `drivers/bluetooth/hci_qca.c`):
- `qca_serdev_probe()` requests `devm_pwrseq_get(..., "bluetooth")` only for
  QCA_WCN6750/WCN6855/WCN7850 (:2435) and QCA_QCA6390 (:2496). WCN399x (3950/3988/3990/3991/3998)
  fall through to the legacy `qca_init_regulators()` path (:2450-2492); `susclk` is optional
  (:2487). `qca_regulator_enable()` uses `power->pwrseq` only if it was set (:2303), and
  `qca_power_shutdown()`'s pwrseq branch (:2241) is therefore unreachable for WCN3990.
- Legacy rail order is already VDD_IO-first: `qca_soc_data_wcn3990.vregs[]` =
  `vddio, vddxo, vddrf, vddch0` (:2121-2130) and `regulator_bulk_enable()` enables in array
  order (:2312); `clk_prepare_enable(susclk)` follows (:2318).
- The pinned file is identical to upstream v7.0. OBSERVED: blob ids for `drivers/bluetooth/hci_qca.c`,
  `btqca.c`, `drivers/power/sequencing/pwrseq-qcom-wcn.c`, `drivers/tty/serial/qcom_geni_serial.c`,
  `drivers/soc/qcom/qcom-geni-se.c` and `Makefile` are **the same** at `028ef9c96e96` (v7.0) and at the
  pin; no commit in `028ef9c9..pin` touches those paths. Only SM8150 DTS files differ (local board patches).

Post-7.0 branches in this repo (OBSERVED): there is no `origin/main`; the newest mainline base is
**`6628e7d4c6b2` = Linux 7.4-rc1 (2026-11-01)**. `origin/sm8150/7.4-rc1-wip` tip `86acb688ed7d`
(2026-11-12, +101 local commits) and `origin/andrew/7.4-vayu-tianma` tip `ed523ed26be1`
(2026-11-16, +103) both contain `9f168e4de5fd`; `origin/sm8150/7.0-wip` is only +2 commits from
the tag. No branch carries a mainline base newer than v7.4-rc1 (checked release markers up to
`Linux 7.4-rc1`; no 7.5 marker exists in the clone).

Answer to the series question: **provider merged in v7.0 (in pin); the 2026 Bluetooth consumer
patch `9f168e4de5fd` is NOT in the pinned tree, and IS present in the repo's later 7.1+/7.4
branches.**

## 3. Diff pinned vs newest branch (v7.4-rc1) for the relevant files (OBSERVED)

Pinned files from `/root/ksrc-full`; 7.4-rc1 files fetched from GitLab raw at `6628e7d4c6b2`.
`diff -u | grep -c '^[+-]'` (includes the two header lines):

| File | Changed lines | Nature of change |
|---|---:|---|
| `drivers/bluetooth/hci_qca.c` | ~167 | WCN39xx pwrseq hookup; `qca_power_off()` refactor/rename; rmmod power-off; write-after-close guard; memdump fixes; jiffies→ms; 100 ms SSR delay; FW build-version log; `pwrseq_enable/disable` rename |
| `drivers/bluetooth/btqca.c` | ~66 | ROM-version WCN3998 (already in pin); NVM TLV length-underflow fix; `__hci_reset_sync()`; bdaddr wait fix; 100 ms SSR delay; FW name reorder; build-version log |
| `drivers/power/sequencing/pwrseq-qcom-wcn.c` | ~47 | `is_controllable` API; WLAN GPIO `GPIOD_OUT_LOW`; `device_get_match_data()`; renames |
| `drivers/tty/serial/qcom_geni_serial.c` | ~945 | DMA/RX/console/PM refactors and the RX fixes listed below |
| `drivers/soc/qcom/qcom-geni-se.c` | ~358 | resource/PM/tracing helper refactors (mostly I2C/SPI/CDC), optional ICC, firmware-size checks |

`arch/arm64/boot/dts/qcom/sm8150*.dts*` in `v7.0..v7.4-rc1`: 11 commits, none touching `uart13`
or Bluetooth except `8cec14e69003` "sm8150-hdk: describe WiFi/BT properly" (v7.1). `uart13` in
`sm8150.dtsi` remains `serial@c8c000` with `clocks`/`interrupts` only (:1709-1716 in the pinned
tree); board files must add `interrupts-extended`/pinctrl (7.4 `sm8150-hdk.dts:748-773` does).

Commits since the pin that could affect WCN3990 init/power or GENI UART RX (all **not** in the
pin unless noted; release mapping OBSERVED by ancestry):

| Commit | Release | Relevance |
|---|---|---|
| `9f168e4de5fd` Bluetooth: qca: enable pwrseq support for WCN39xx | v7.1-rc1 | consumer hookup; only changes behaviour if DT has a `qcom,wcn3990-pmu` node; fallback stays legacy |
| `7e2e1e585935` + `9ff5ff0b9175` hci_qca rename/rmmod power-off | v7.1-rc1 | unload/reload lifecycle; prevents stale regulator/pwrseq enable counts |
| `f29bc37dfc4a` Bluetooth: qca: refactor on chipset names | v7.1-rc1 | refactor only |
| `7b75867803a8` hci_qca: disable power control for WCN7850 w/o bt_en | v7.1-rc1 | WCN7850 only |
| `fa21e86caba2` hci_qca: 100 ms SSR delay for rampatch/NVM | v7.1 | HMT chip after SSR; message quotes `Opcode 0x0c03 failed: -110`, but different boot path |
| `4e93c65f8782` hci_qca: do not write to closed serial port | v7.3 | UAF/`tty_set_termios` crash on remove after failed setup; not the first-response timeout |
| `0b1837c04d23` serial: qcom-geni: Fix RTS behavior with flow control | v7.1-rc1 | could block peer TX if CRTSCTS active; hci_qca only toggles flow control transiently (:1418/:1426, :1511/:1546) |
| `ca2584d841b6` serial: qcom-geni: fix UART_RX_PAR_EN bit position | v7.1 | parity-enable bit; affects framing only when parity enabled (HCI uses 8N1) |
| `452d6fa37ae9` serial: qcom-geni: kfifo underflow on flush | v7.1 | RX race on flush |
| `b93062b6d8a1` serial: qcom_geni: RX DMA stall when `SE_DMA_RX_LEN_IN` is 0 | v7.2-rc1 | **strongest RX-loss candidate**: zero-length stale-counter completion leaves RX DMA unrearmed, later input lost |
| `7ea38c49e717` serial: qcom-geni: do not advance stale DMA completions; `aee1f94dab13`+`facd005eee65` PM callback remove/revert | v7.2-rc1 | DMA/PM robustness |
| `bafe277d6c5a` pre-map RX DMA at probe; `5a425dcd533b`/`4b3f927b74fd`/`f56b8eef4869` resource/PM refactors; `8200871327d1` FIFO RX during console TX; `63ef71d1474b` console RX after deep idle; `3098c989bd38` runtime-PM resume fix | v7.3 | power/console/DMA refactors; console items affect console port, not BT serdev |
| `16ccb505ff02` drop unsafe `rx_buf` realloc; `d147a15be684` console RX deep idle; `456ce32b60c4` optional IRQ errors; `e95442c31ae6` console resume | v7.4-rc1 | RX/console robustness |

No WCN3990-specific init fix exists in this range (OBSERVED: filtered `git log 028ef9c9..6628e7d4`
over the six paths; every hit is listed above or is a rename/refactor).

Note: UART13 is non-console, so the driver uses `GENI_SE_DMA` mode
(`qcom_geni_serial.c:1994-2000` driver data), even though `uart13` declares no `dmas`; GENI's
internal SE DMA is used. The `b93062b6d8a1` stall is therefore plausibly on-path (**INFERRED**),
but no upstream report ties it to WCN3990.

## 4. Upstream board evidence for `qcom,wcn3990-bt` (OBSERVED/UPSTREAM)

Method: grep the pinned baked tree (`/root/ksrc-full/arch/arm64/boot/dts/qcom/`) and a
`git archive` of the same directory at 7.4-rc1; each `bluetooth { … }` child was parsed for
`compatible`, supplies and optional properties.

7.4-rc1 inventory: 26 WCN399x BT nodes (20× wcn3990, 3× wcn3991, 3× wcn3998). Findings:

- **No** `qcom,wcn3990-bt` node in v7.0 or v7.4-rc1 has `enable-gpios`, an internal `pinctrl-0`,
  or a `pwrseq` property. Enable is regulator/pulse based only (matches `0eb85f468ef5`'s message:
  WCN39xx "don't have separate enable GPIO lines").
- Only one node has `clocks`: `msm8998-sony-xperia-yoshino.dtsi` (v7.0 :240, 7.4 :236) with
  `clocks = <&rpmcc RPM_SMD_RF_CLK2_PIN>`. That is the RPMh/RPM XO **buffer pin** clock defined as
  19.2 MHz (`drivers/clk/qcom/clk-smd-rpm.c:494`, `DEFINE_CLK_SMD_RPM_XO_BUFFER_PINCTRL(rf_clk2, 5, 19200000)`),
  not a 32.768 kHz sleep clock.
- **No** board supplies a 32.768 kHz clock. `vddch1-supply` appears only on 3 sdm850 boards
  (huawei-matebook-e-2019, lenovo-yoga-c630, samsung-w737).
- `qcom,wcn3990-pmu` (the pwrseq provider node) is used by **6 boards in 7.4-rc1**:
  `sda660-inforce-ifc6560.dts:113`, `sdm845-db845c.dts:281`, `sdm845-google-common.dtsi:136`,
  `sdm845-oneplus-common.dtsi:235`, `sdm845-shift-axolotl.dts:110`, and
  `sm8150-hdk.dts:72` (as `qcom,wcn3998-pmu`). In all of them the BT node still has no
  `enable-gpios`/`clocks` and points its four supplies at the PMU's LDO children
  (e.g. 7.4 `sdm845-db845c.dts:1089-1101` uses `vreg_pmu_io/xo/rf/ch0`; `sm8150-hdk.dts:748-773`
  uses `vreg_pmu_io/xo/rf/ch0` for a WCN3998). The pwrseq link is **implicit**: the provider's
  `pwrseq_qcom_wcn3990_match()` compares the consumer's `vddio-supply` phandle's grandparent with
  the PMU node (`pwrseq-qcom-wcn.c:400-440`).
- Required by task — key boards:
  - `sdm845-db845c`: 4 rails; no enable/clocks; PMU converted (7.4 :1089 BT, :281 PMU).
  - `sdm845-oneplus-*`: 4 rails + `firmware-name`; no enable/clocks; PMU converted
    (7.4 :886 BT, :235 PMU).
  - `sm8150-google-flame`, `sm8150-xiaomi-vayu*`, `sm8150-oneplus-*`: **not upstream at all** —
    v7.0 and v7.4-rc1 each contain only these seven `sm8150*` files: `sm8150.dtsi`,
    `sm8150-hdk.dts`, `sm8150-mtp.dts`, `sm8150-microsoft-surface-duo.dts`, and three
    `sm8150-sony-xperia-kumano*` files. The OnePlus/vayu/flame/cepheus/nabu/raphael DTs exist only
    in this repo's tree (added by local commits, e.g. vayu by `1ae5264c8d47`/`69e5fe16faed`,
    OnePlus 7/Pro/T by `5c5f929b4447` from 2020, flame by `cae5116d34a1`). In the pinned repo tree
    flame/vayu carry a `qcom,wcn3990-bt` node with 4 supplies, `max-speed = <3200000>`, and no
    enable/clocks; the OnePlus 7 node is a local patch (pinned `sm8150-oneplus-common.dtsi` has
    **no** `uart13`/`bluetooth` child).
  - `sm8150-hdk`: only upstream SM8150 board with Wi-Fi/BT; WCN3998 + PMU, added v7.1 by
    `8cec14e69003`; commit message shows a successful WCN3998 setup log
    (`QCA setup on UART is completed`).
  - `sm8150-mtp`, `sm8150-microsoft-surface-duo`, `sm8150-sony-kumano`: no BT node.
  - `sm8250` boards: no `wcn3990-bt` nodes; they use WCN6855/QCA6390 over PCIe/M.2 pwrseq
    (`qcom,wcn6855-pmu` / `qcom,qca6390-pmu`), not this path.
  - Reference boards: `msm8998-oneplus-common.dtsi` (OnePlus 6/6T) uses the same legacy shape
    (4 rails + max-speed, no clock/enable); `sc7180-idp` (wcn3990), `qcs404-evb`,
    `sda660-inforce` similarly.
- **Working same-SoC reference outside upstream** (community, UNVERIFIED): the OnePlus 7 Pro
  (`guacamole`, SM8150, UART13 @0xc8c000) port's working DTS has an identical legacy
  `qcom,wcn3990-bt` child — `vddio/vddxo/vddrf/vddch0`, `max-speed = <3200000>`,
  `firmware-name = "crnv21.bin", "crbtfw21.tlv"`, no clocks/enable/pwrseq — and reports Bluetooth
  working (scan/HID/A2DP): <https://github.com/TheDankMan94/oneplus7pro-postmarketos>
  (`base_guacamole_working.dts:1749-1770`).

## 5. Mailing-list / merge record and hardware requirements (UPSTREAM)

Series "Bluetooth, wifi, arm64: extend WCN driver to support WCN399x device", Dmitry Baryshkov:
- v1 2025-12-30, 14 patches: <https://lore.kernel.org/all/20251231-wcn3990-pwrctl-v1-0-1ff4d6028ad5@oss.qualcomm.com/>
- v2 2026-01-06, 14 patches (PMU schema split; `vddrfa1p3`→`vddrf`): <https://lore.kernel.org/all/20260106-wcn3990-pwrctl-v2-0-0386204328be@oss.qualcomm.com/>
- v3 2026-01-19, 8 patches (accepted parts dropped): <https://lore.kernel.org/all/20260119-wcn3990-pwrctl-v3-0-948df19f5ec2@oss.qualcomm.com/>
- v4 2026-03-10, **2 Bluetooth patches** (arm64 patches dropped; fix ordered first): <https://lore.kernel.org/all/20260311-wcn3990-pwrctl-v4-0-70e571a18e40@oss.qualcomm.com/>
- Merge status: provider+binding+VDDIO fix were pulled for **v7.0-rc1** — "[GIT PULL] power
  sequencing updates for v7.0-rc1", Bartosz Golaszewski, 2026-02-10, fetch tip `ecfcae7885f1`:
  <https://lore.kernel.org/all/20260210091401.24342-1-bartosz.golaszewski@oss.qualcomm.com/>.
  The v4 Bluetooth pair was applied to `bluetooth-next` on 2026-03-12:
  <https://lore.kernel.org/all/177333780829.19812.5577536348668835963.git-patchwork-notify@kernel.org/>
  (as `77a65e88b9b8` and `a529ecf9f12c`). In mainline the pair split: ROM fix `99b2c531e0e7`
  reached **v7.0** (committer 2026-03-12); consumer patch `9f168e4de5fd` reached **v7.1-rc1**
  (committer 2026-04-10). DT conversions followed separately: `8cec14e69003`,
  `a8aef2641796`, `c81ed57f6139`, `60664dddd1ab`, `f985b64096cf` → v7.1-rc1 (applied by Bjorn,
  authored 2026-01-06); sdm845-oneplus/google RFC by David Heidelberg 2026-03-27 → v7.1-rc1
  (`7a4790b1a2c9`, `0a9c87156639`); sdm845-shift-axolotl 2026-04-15 → v7.2-rc1
  (`487c97b671e4`).
- Follow-up fixes/regressions 2026: `dbd674ccf30f` (v7.3) fixes a WCN7850/PCIe pwrseq regression
  where the endpoint/Bluetooth failed ("QCA Failed to send TLV segment (-110)"), driven by the
  WLAN-enable GPIO being left `ASIS`; it is the only 2026 pwrseq-BT "-110" fix and is **not**
  about WCN3990. `295eeaf2c654` (v7.4) adds `is_controllable`. A SW_CTRL wake-IRQ series (Linghui
  Wu) is in RFC/PATCH v2–v4 Oct–Nov 2026 and is **not** in v7.4-rc1 (latest v4 2026-11-12:
  <https://lore.kernel.org/all/20261112072009.3815276-1-linghui.wu@oss.qualcomm.com/>).
- Searches for the failure symptom: `lore.kernel.org/all` queries for "WCN3990 bluetooth
  timeout", "qca_read_soc_version", "WCN399x power sequencing", "wcn3990 power pulse",
  "qcom,wcn3990-pmu", and OnePlus terms found **no upstream report of a WCN3990 controller that
  never responds after the 0xFC pulse / 0xfc00 HCI command**. The only WCN3990-timeout material
  is 2019 timing work around the power pulses (e.g. "Add delay after power-off pulse",
  <https://lore.kernel.org/all/?q=WCN3990+bluetooth+timeout>); it documents that the WCN3990 is
  sensitive to pulse/baud timing but not the failure mode in question.

Sourced hardware requirements (what can actually be cited):
1. **VDD_IO before other rails** — UPSTREAM, authoritative: v4 cover letter: "it also requires a
   certain start-up procedure (first bring up VDD_IO, then bring up other voltages)"
   (<https://lore.kernel.org/all/20260311-wcn3990-pwrctl-v4-0-70e571a18e40@oss.qualcomm.com/>),
   modelled by the provider's unit deps (`pwrseq-qcom-wcn.c:95-128`) and, as it happens, by the
   legacy `vregs[]` order in `hci_qca.c:2121-2130`.
2. **32.768 kHz sleep clock** — documented only as an **optional input**: binding
   `Documentation/devicetree/bindings/net/bluetooth/qcom,wcn3990-bt.yaml:20-22` ("clocks: …
   External low-power 32.768 kHz clock input"); `clocks` is **not** in the `required:` list
   (:38-44, only the four supplies). Driver: `susclk` is `devm_clk_get_optional()` for WCN399x
   (`hci_qca.c:2487`) and no rate is ever set (the 32768 rate is used only in the non-WCN399x
   default branch, :60, :2515-2516). No upstream board describes it (§4). **No public source
   establishes it as mandatory for basic bring-up**; whether the module needs it for RF is
   UNVERIFIED.
3. **Enable GPIO** — no upstream board and no binding property; the chip family has no separate
   enable lines (`0eb85f468ef5` message); control is regulator + 0xC0/0xFC UART pulse.
4. **Rail settle delay** — the pwrseq provider adds `pwup_delay_ms = 50` after rails/clock
   (`pwrseq-qcom-wcn.c:330-345`); the legacy consumer has no explicit settle delay between
   `regulator_bulk_enable()` and the pulses (INFERRED from `qca_regulator_init()`, `hci_qca.c:1764-1836`).

Community reports on OnePlus mainline Bluetooth (all UNVERIFIED, not mailing-list evidence):
- OnePlus 7 (GM1903, guacamoleb): Bluetooth "Not tested / not configured":
  <https://github.com/regueiroangel/oneplus7-postmarketos> (README status table).
- OnePlus 7T Pro (hotdog, HD1913): Bluetooth "controller lifecycle … no longer completes firmware
  initialization"; older HID success historical:
  <https://github.com/yuweiyuan8/hotdog-linux-bringup> (README, Hardware support).
- OnePlus 7 Pro (guacamole): Bluetooth reported **working** with the legacy DT shape above:
  <https://github.com/TheDankMan94/oneplus7pro-postmarketos> (README; DTS as quoted in §4).

## 6. Verdict: does the pin lack a relevant guarantee, and is any later commit a fix?

1. **pin vs upstream v7.0**: no relevant guarantee is missing. The tree *is* v7.0 plus board
   patches; the WCN39xx pwrseq provider, PMU binding, ath10k conversion and VDDIO fix are all in
   it, and the legacy BT path already enables VDD_IO first. The only upstream v7.0 difference is
   that WCN399x cannot use the PMU model from DT — an enablement gap, not a sequencing violation
   for existing DTs.
2. **pin vs post-7.0 upstream**: it lacks (a) consumer pwrseq hookup `9f168e4de5fd` + the PMU DT
   conversions, (b) hci_qca lifecycle fixes (`9ff5ff0b9175`, `4e93c65f8782`), (c) generic GENI
   UART RX/flow-control fixes (v7.1–v7.4). (a) is modelling/enablement, not a fix for a board with
   a legacy DT; (b) matters on unload/reload, not the first 0xfc00 exchange; (c) is generic RX
   robustness and could, in principle, lose a response.
3. **Plausible fixes for "controller never responds"**: none is demonstrated upstream.
   Ranked, with basis:
   - `b93062b6d8a1` (v7.2) GENI RX-DMA stall after a zero-length completion — strongest candidate
     for silently losing the controller's reply; UART13 uses GENI_SE_DMA (**INFERRED** on-path,
     UNTESTED). Does not touch power sequencing.
   - `0b1837c04d23` (v7.1) GENI RTS manual-flow bug — could hold the peer off, but hci_qca toggles
     flow control only transiently around pulses/baud change (OBSERVED :1418/:1426, :1511/:1546),
     so less likely (INFERRED, UNTESTED).
   - `9f168e4de5fd` + a `qcom,wcn3990-pmu` DT node — would replace the legacy regulator flow with
     the provider (explicit VDD_IO dependency, 50 ms settle, clock unit). But the documented
     VDDIO-first requirement is already met by the legacy path, so this is **modelling/enablement,
     not a demonstrated root-cause fix**; it also requires a large new DT surface and a module
     probe race to manage.
   - `4e93c65f8782`/`9ff5ff0b9175` — post-failure teardown/reload stability, not the first
     response.
   - `fa21e86caba2` (100 ms SSR delay, message quotes `-110`) — HMT chip after SSR; not WCN3990
     cold boot.
4. **Bottom line**: upstream has **nothing that is a demonstrated fix** for a WCN3990 that is
   silent after the power pulse on a legacy-regulator, no-clock, no-enable-GPIO board. The only
   defensible post-pin candidates are generic GENI UART RX/flow-control fixes, worth testing only
   if instrumentation shows RX-side loss rather than a controller that never boots. This agrees
   with the sibling Phase-2 dossiers (`power-clocks-dossier.md`, `rx-path-dossier.md`) and with
   the earlier conclusion in `docs/bluetooth/bluetooth-timeout-root-cause.md` §6.

Residual UNVERIFIED items: whether the module's 32.768 kHz input is internally supplied on
GM1901; whether the provider's 50 ms settle would change behaviour; whether the GENI RX-DMA/RTS
bugs (`b93062b6d8a1`/`0b1837c04d23`) are actually triggered by hci_qca's sequence on this board; all community-report claims.
