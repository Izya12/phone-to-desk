# Device tree source of record — OnePlus 7 (guacamoleb / GM1901)

This directory holds the board device tree for the native Linux image on the
GM1901 (`37d5a1f7`). It is **baseline-preserving**: the verified installed DTB
is expressed as source and the five subsystem additions are plain-DTS fragments
compiled on top, so the display / touch / UFS / Wi-Fi / DP nodes cannot silently
change.

| File | Role |
|---|---|
| `base-working.dtsi` | Decompiled verified working DTB (`cddb43da…`): 869 nodes, everything the current image boots with (DSI panel, RMI4 touch, UFS HS-G3, BT GPIO46, USB-C/DP, IPA/MPSS/ADSP/SLPI/CDSP nodes) |
| `sm8150-oneplus-guacamoleb.dts` | Top level: `/dts-v1/` + `/include/` base + the four fragments below |
| `audio.dtsi` | SLIMbus WCD9340 codec, 2× TFA9874 amps on i2c4, ADSP remoteproc, Q6 AFE/ASM DAIs, `qcom,sm8150-sndcard` links |
| `sensors.dtsi` | SLPI remoteproc enable + firmware name, FastRPC `memory-region` + `qcom,vmids`, 16 MiB sensor fastrpc pool |
| `modem.dtsi` | IPA v4.1 enable with TrustZone GSI loader, firmware name and `ipa_fw_mem` |
| `camera.dtsi` | CAMSS SM8150 (8 regs/8 IRQs/31 clocks/4 icc paths/8 SMMU streams), 2× CCI, 3 camera slots, IMX586/IMX471/LC898217XC, flash LED |
| `allowlist.json` | Declared intentional differences from the baseline; anything else fails the offline check |
| `base-working.dtb` | Compiled form of the base (kept for tooling) |
| `inventory-*.txt` | Baseline node/property inventory used during integration |

Every INFERRED property carries an evidence comment. Numeric constants are used
because the fragments are compiled by bare `dtc` (no cpp/dt-bindings include).

## Build and verify (offline, no device access)

```powershell
python tools/bringup/build_dtb.py
```

This compiles `sm8150-oneplus-guacamoleb.dts` inside the `dtc:local` container,
semantic-compares the result with the installed DTB using `allowlist.json`,
checks the 9 expected subsystem nodes and writes `build/bringup/evidence.json`.
A PASS means: same board, wired for the new subsystems, nothing else changed.

To fold the candidate DTB into a boot image candidate (still no flashing):

```powershell
python tools/bringup/build_subsystem_boot_image.py ^
  build/matched/boot-dp2p-btf.img build/bringup-kernel/Image.gz ^
  build/bringup/sm8150-oneplus-guacamoleb-subsystems.dtb ^
  build/bringup-kernel/boot-subsystems.img
```

Hardware use is gated: see [README — safety rules](../../README.md#safety-rules)
and the per-area hardware plans in `docs/*/hardware-plan.md`. Slot A only, every
flash/boot separately authorized, slot B is never touched.
