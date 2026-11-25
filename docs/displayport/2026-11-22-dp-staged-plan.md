# DisplayPort / HDMI on top of the working internal panel — staged plan (2026-11-22)

**UPDATE 2026-11-22 11:07 local: HARDWARE VALIDATED via temporary boot.**
`fastboot boot boot-dp2p-btf.img` (Candidate B kernel + panel DTB + DP-2
change set + ramoops, SHA-256 `45055780…`) booted; with the USB-C Digital AV
adapter and an LG HDR WFHD monitor attached, `card0-DP-1` became
connected/enabled, EDID was read and **the HDMI monitor shows an image while
the internal AMOLED keeps working**. Still **NOT deployed** (no partition
write). Open items: DP link-rate/mode list (only low VESA modes offered,
2560x1080 DTD not listed), 43 × vblank-wait warnings around DP enable, and a
permanent deployment decision (flash `boot_a` with the validated image;
rollback = Candidate B `1fa6dabb…`).

Baseline: one boot ID `ea8a7be5-9304-4322-8bce-9edfc6778a9e` (2026-11-22
09:57 local), kernel `7.0.0-sm8150` (Candidate B), panel DTB `cddb43da…`,
internal DSI panel + XFCE validated, Wi-Fi + Bluetooth keyboard/mouse working.
Full state: `docs/SESSION_HANDOFF.md`.

## 1. Verified starting point (OBSERVED / SOURCE-VERIFIED)

### 1.1 Device, read-only 2026-11-22 10:02 local

* `card0` present, `card0-DSI-1` connected/enabled, `card0-Writeback-1`;
  `/proc/device-tree/.../displayport-controller@ae90000/status = disabled`;
  `phy@88e8000` (QMP USB3/DP combo) `status = okay`.
* Type-C: TCPM owns `port0`; an **attached partner of type `ama`** (Alternate
  Mode Adapter, i.e. the USB-C Digital AV adapter/dock, `port0-partner.0`
  present, `typec_displayport` driver registered) with
  `data_role=[host]`, `power_role=source`, `vconn_source=yes`; `usb0` DOWN,
  UDC `not attached`, battery charging. **The port is currently connected to
  the dock, not to the PC** — this explains the stale
  `???????????? fastboot` entry on the host.
* DRM has no DP connector (mdss_dp disabled) → no HDMI output, as expected.

### 1.2 Kernel readiness (SOURCE-VERIFIED in the matched build config/tree)

| Requirement | Evidence |
|---|---|
| DP controller driver | `CONFIG_DRM_MSM_DP=y`; `dp_display.c` matches `qcom,sm8350-dp` (our DTB: `qcom,sm8150-dp`, `qcom,sm8350-dp`) |
| DPU | `qcom,sm8150-dpu` in `dpu_kms.c` |
| Combo PHY | `qcom,sm8150-qmp-usb3-dp-phy` in `phy-qcom-qmp-combo.c`; registers `drm_aux_bridge_register()` (line ~4931) |
| TCPC/TCPM + HPD bridge | `CONFIG_TYPEC_QCOM_PMIC=y`; `qcom_pmic_typec.c` uses `devm_drm_dp_hpd_bridge_alloc()` |
| DP alt-mode driver | `CONFIG_TYPEC_DP_ALTMODE=m` (module loaded; `typec_displayport` registered) |
| SBU mux | `CONFIG_TYPEC_MUX_FSA4480=y` |

Bridge chain that must resolve: `mdss_dp port@1` → QMP combo **aux bridge** →
connector SBU `port@2` → FSA4480 mux → TCPM **HPD bridge** → DRM connector.
`dp_display.c` does `dp->next_bridge = devm_drm_of_get_bridge(dev, node, 1, 0)`.

### 1.3 DT gaps in the current panel DTB (`cddb43da…`)

1. `displayport-controller@ae90000` `status` is `disabled`.
2. `mdss_dp_out` endpoint has no `data-lanes`.
3. Connector has no `altmodes/displayport` node.
4. Connector has no SBU `port@2`.
5. No `typec-mux@42` (FSA4480); `geniqup@8c0000` and `i2c@890000` are disabled
   (pinmux `qup-i2c4-default-state` gpio51/52 is already present).
   The QMP PHY, DP controller graph and its clocks/OPP/regulators are already
   correct and unchanged from upstream `sm8150.dtsi`.

## 2. Staged change sets (applied with libfdt to the panel DTB)

Reference recipe: upstream `sm8150-hdk.dts` (same SoC, DP over the same combo
PHY): `&mdss_dp { status = "okay"; }`, `&mdss_dp_out { data-lanes = <0 1>; }`,
connector `altmodes/displayport { svid = /bits/ 16 <0xff01>; vdo = <0x00001c46>; }`,
`&i2c4 { status = "okay"; typec-mux@42 { compatible = "fcs,fsa4480"; ... } }`,
connector `port@2` ↔ FSA4480 SBU endpoint, `&usb_1_qmpphy_out` ↔ connector
`port@1` (already linked by Stage A) and `orientation-switch`.

**DP-1 (display only — isolate the DP driver/DPU path, no I2C activity):**
* `displayport-controller@ae90000`: `status = "okay"`
* `.../ports/port@1/endpoint`: `data-lanes = <0 1>` (2-lane HBR2)

**DP-2 (full — adds Type-C SBU/alt-mode path on top of DP-1):**
* `connector/altmodes/displayport`: `svid = /bits/ 16 <0xff01>`, `vdo = <0x00001c46>`
* `connector/ports/port@2` + endpoint ↔ `typec-mux@42/port/endpoint`
* `geniqup@8c0000` + `i2c@890000`: `status = "okay"`, `clock-frequency = <100000>`
* `i2c@890000/typec-mux@42`: `compatible = "fcs,fsa4480"`, `reg = <0x42>`,
  `mode-switch`, `orientation-switch`, `pinctrl-0 = <&fsa-usbc-ana-en>`
  (gpio100 output-low, from the stock vendor DT), endpoint linked to port@2

## 3. Artifacts built offline (2026-11-22 10:05 local)

| Artifact | SHA-256 | Size |
|---|---|---|
| `artifacts/displayport/20261122-dp/dp1-panel.dtb` | `f0a926afc24bc7fff2ed074ac8b2dc5d451026450e4c14dd71f09826395fc4c5` | 99 898 B |
| `…/dp2-panel.dtb` | `0aa3bc67efaf12dcbb616347454bad31bbee96ba63958caec10820e81c442a71` | 100 406 B |
| `build/matched/boot-dp1-btf.img` | `646ce05f667afaec24361559d6e1bc5cb7f0f9832fd43bb9fd82f42fe4a311d4` | 27 586 560 B |
| `build/matched/boot-dp2-btf.img` | `a33409caad119513c5dbfb95daca6084ac40156795202b7ea940820fef9f1c21` | 27 586 560 B |
| kernel `Image-btf.gz` (Candidate B, unchanged) | `e84116eba258d6cbd9ea401067d4970ec63b6007c972308d5fbcaae5b8aac0d8` | 17 016 188 B |
| boot baseline / rollback image | `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` | 27 570 176 B |
| builder | `tools/displayport/dp_dtb_on_panel.py` (+ `verify_dp_dtb.py`) | — |

Verification (OBSERVED):
* DP-1 vs panel DTB: **0 nodes added/removed**, exactly 2 property changes
  (`mdss_dp` status → okay; `data-lanes = <0 1>`).
* DP-2 vs panel DTB: **8 nodes added, 0 removed**, 5 property changes
  (`mdss_dp` status, `data-lanes`, `geniqup@8c0000` status, `i2c@890000`
  status + `clock-frequency`); everything else byte-identical — UFS
  `limit-hs-gear`, Bluetooth, Wi-Fi and the panel nodes untouched.
* Boot images: Stage A legacy-v0 header, cmdline and initramfs byte-identical;
  Candidate B kernel + new DTB embedded; builder asserts PASS.
* Note: the builder needs a libfdt with `fdt_*_namelen`; the distro libfdt
  1.7.2 lacks it, so it is compiled from the kernel tree
  (`scripts/dtc/libfdt/*.c` → `libfdt-new.so`).

Diff evidence: `artifacts/displayport/20261122-dp/dp1-vs-panel.diff.txt`,
`dp2-vs-panel.diff.txt`.

## 4. Hardware test strategy (each step separately authorized)

**Transport first.** Hardware tests are blocked until the fastboot link is
proven: connect the phone **directly** to the PC (not through the dock),
confirm `fastboot devices` prints `37d5a1f7` and `getvar product/current-slot/
battery-voltage/max-download-size` all answer. The 2026-11-22 09:53 attempt
failed with `Write to device failed (no link)` while sending; a stale
`????????????` entry on the host is a ghost and must not be used.

**Preferred test vehicle: temporary boot, no partition write**
`fastboot boot build/matched/boot-dp1-btf.img` (if the ABL accepts it) — the
image runs from RAM, `boot_a` is untouched, a power cycle returns to
Candidate B. Confirm ABL support with a known-good image first; if unsupported
the command fails without changing anything.

1. **DP-1**: temporary boot. Success criteria: boot completes, internal panel
   keeps working, `dmesg` shows `msm_dp`/DP probe without fatal errors,
   `/sys/class/drm/card0-DP-1` exists with `status = disconnected` (no dock) or
   `connected` once the dock is attached later, no crash/hang, Wi-Fi SSH alive.
2. **DP-2** (only after DP-1 is stable): temporary boot with the dock attached.
   Success criteria: `port0-partner.0` `active = yes`, TCPM Enter-Mode VDM,
   QMP mux set, `card0-DP-1 status = connected`, EDID readable
   (`/sys/class/drm/card0-DP-1/edid` non-empty), modes listed.
3. **Modeset test** (separate authorization): switch the DP connector on with a
   test pattern; owner confirms the monitor shows an image. Power the monitor
   externally; the phone is a bus-powered source with the AV adapter.
4. Permanent deployment only after the above: a single `boot_a` flash of the
   validated image (with the matched-kernel work still pending separately).

Evidence to collect at every step: boot ID, `dmesg | grep -iE
'dp|mdss|aux|smmu|typec'`, `/sys/class/drm/*/status`, `typec` sysfs, EDID,
`modetest -c` output, battery/temperature, and a photo of the monitor.

## 5. Risks and anti-loop

* The 2026-11-21 all-in-one Stage B image **hung** the device (no SSH for
  >7 min; recovered by power cycle). Unknown stage; the new staging isolates
  the DP driver (DP-1) from I2C4/FSA4480 (DP-2). DP-2 hang ⇒ suspect i2c4
  GENI (contingency: drop `dmas`/`dma-names` from i2c4, matching the
  hotdog reference), not a blind repeat.
* Temporary boot leaves `boot_a` untouched; a hang costs a power cycle only.
* Bus-powered dock drains the battery (observed −0.45…−0.5 A).
* Anti-loop: max 2 failed hardware experiments per root cause; each step has a
  falsifiable criterion and no automatic repeat.
