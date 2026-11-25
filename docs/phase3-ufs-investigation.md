# GM1901 UFS investigation

20 November 2026. Phase 3, Gate 3 open. Board GM1901 / `guacamoleb`, serial
`37d5a1f7`. Labels distinguish OBSERVED on this unit or its artifacts, UPSTREAM,
INFERRED and UNVERIFIED.

## RESULT, 21 November 2026 — G3 cap boots UFS

**OBSERVED.** One authorised temporary boot of `ufs-trace-g3.img` executed on
21 November 2026 at 10:05:15 local time and reached the pre-mount debug shell
with the UFS device fully enumerated. This is the first success on this unit
after three failures.

- Runtime `limit-hs-gear` read back as `00 00 00 03`.
- Trace gear writes: `PA_TXGEAR`/`PA_RXGEAR` ∈ {1, 3}, `PA_TXLANE`/`PA_RXLANE`
  = 2, `PA_HSSERIES` = 2 (rate B), `PA_PWRMODE` = `0x11`. Nothing above HS-G3
  was ever requested.
- **Storage model identified**: SAMSUNG `KLUEG8UHDB-C2D1`, revision `0400`. This
  closes the previously UNVERIFIED model question.
- Six direct-access LUNs and three well-known LUNs; `sda`…`sdf` attached, all
  with 4096-byte logical blocks. `sda` is 252 GB / 234 GiB.
- `userdata` = `sda19`, 243,561,607,168 B, matching the fastboot-reported size
  exactly.
- No PA/DL/uic error markers anywhere in the capture; `IS: 0x0` on all 2,782
  trace commands; no offlining and no async scan failure.
- `/pmOS_init.log` reached `Entering debug shell` without
  `mount subpartitions`; `/proc/mounts` held only initramfs pseudo-filesystems.

**INFERRED.** Ranked mechanism 1 (HS-G4 link/PHY instability) is now supported:
the failure that had reproduced identically three times did not occur with the
gear capped at G3, and the storage stack completed enumeration in under a
second. The attribution is not exclusive, because this boot also differed in its
command line (debug shell, 16 MiB log, trace events) and in the ABL boot
arguments. The matched control would separate those variables and is still
unbooted by design.

**Gate 3 is not complete.** It still needs both SSH paths, an approved reboot
returning to a known system, and battery and thermal trends. Mounting the
installed rootfs requires `pmos_continue_boot`, which is write-capable and needs
its own decision.

Result evidence:
[G3 run RESULT.md](../artifacts/phase3-ufs-g3-run/20261121-001027-b6366336/RESULT.md).

## Where boot fails

**OBSERVED.** The earlier installation plan and run 1 report end before the
successful slot activation. The [fastboot receipt](../artifacts/phase3-install-run/20261120-220141/step-C2-set-active-retry.txt)
and [runtime command line](../artifacts/phase3-install-run/20261120-220141/pmos-logs/cmdline.txt)
confirm slot A. Linux boots with framebuffer and USB NCM, reaches the pmOS
3.12.7-r0 initramfs and exports PMOS_LOGS. Boot A uses the pinned 7.0.0-sm8150
image. The combined GPT image was written to shared userdata. Slot B's Android
boot components were preserved. The owner handoff reports that USB NCM and
Telnet returned after an emergency reset. That boot was captured read-only and
reproduced the same UFS failure. Its boot ID is
`8adf7e84-e97c-49c3-818a-f5958d14d6db`.

The [PMOS_LOGS archive](../artifacts/phase3-install-run/20261120-220141/pmos-logs/oneplus-guacamoleb-edge-7.0.0-sm8150.tar.gz)
has SHA-256 `f9764ef075411cdf7687e5aca8db37e5cbccbccc15e052173dc16c4c5d43b907`.
Its [dmesg](../artifacts/phase3-install-run/20261120-220141/pmos-logs/dmesg.txt)
starts at 25.972 s because the 128 KiB ring wrapped. The surviving event
history records device reset at 0.602469 s and task abort at 2.229042 s. The
abort is the earliest retained fault marker. Its initiating command and UIC
sequence are missing. At 25.986 s the retained log shows `saved_err=0x4`
and `saved_uic_err=0x44`. At 28.156 s, SCSI INQUIRY (`0x12`) is being aborted
on LUN 49488, the UFS Device well-known LUN (`0xC150`), followed by device
reset timeout `-110`, offlining and async scan `-19`. At 40.091 s the initramfs
reports the subpartition mount failure. Its [partition list](../artifacts/phase3-install-run/20261120-220141/pmos-logs/partitions.txt)
contains ramdisks and the PMOS_LOGS loop device.

**INFERRED from the pinned code.** The WLUN INQUIRY is issued after link
startup, successful NOP, device initialization, descriptor access and the
power-mode setup path. This localizes the known failure to early UFS traffic
at or before WLUN enumeration. It explains the downstream GPT error. The
old boot's first failing transaction and exact link mode are still unknown.

The Qualcomm vendor dump starts at offset `0xc0`. It gives `PARAM0[6:4]=4`
from `0xd0=0x42` and hardware revision 4.1.0 from `0xe4=0x40010000`.
`0x300` is the separately reported UFSHCI interface version.
`saved_err=0x4` is the UIC error interrupt. `saved_uic_err=0x44` is the
accumulated driver flags for PA generic and DL TCx replay. The raw PA code
`0x80000010` is a LINERESET indication. Sampled raw DL `0x80008000` records
a different bit from the core's `0x0002` replay mask. Preserve both signals
and their timestamps when comparing captures. The Samsung fixup is consistent
with the recorded device quirks. The exact storage model remains UNVERIFIED.

## Second boot and failure-budget review

**OBSERVED.** The second boot identifies itself as postmarketOS on OnePlus 7
`guacamoleb`, kernel `7.0.0-sm8150`, initramfs `3.12.7-r0`, serial
`37d5a1f7`, slot `_a`, project 18857 and hardware revision 14. Its command line
contains `androidboot.startupmode=hard_reset`. The direct NCM path was alive at
`172.16.42.1`; TCP 23 was available and TCP 22 was not. The bounded capture
used the unauthenticated initramfs debug shell only for reads. It issued no
reboot, rescan, descriptor read, sysfs write or phone-side persistent write.

The current `/proc/partitions` again contains only `ram0` through `ram15` and
the 32 MiB `PMOS_LOGS` loop device. `host0` exists and
`1d84000.ufshc` remains bound to `ufshcd-qcom`, but the SCSI device class is
empty and there is no `/dev/sd*` or `userdata` block path. The initramfs again
reports `ERROR: failed to mount subpartitions!` and enters the debug shell.

The two retained 128 KiB dmesg captures each contain 1,596 lines and the same
event counts: 27 printed PA history entries, 27 printed DL history entries,
one offlined device and one async scan failure `-19`. The first boot records
device reset at 602,469 us and task abort at 2,229,042 us. The hard-reset boot
records them at 601,579 us and 2,226,737 us. Both show
`saved_err=0x4`, `saved_uic_err=0x44`, Device power mode 1, UIC link state 1,
a UFS Device WLUN INQUIRY, an all-zero response UPIU, reset timeout, device
offlining and no block disk. The current boot ends the UFS scan at 29.519 s.

The runtime FDTs have different hashes because ABL changed one boot argument.
A property-level comparison found the same 856 nodes and 3,355 properties,
with exactly one differing property: the first `androidboot.mode` in
`/chosen/bootargs` is `reboot` in the first boot and `normal` after the hard
reset. All UFS controller, PHY, regulator, reset, ICE and IOMMU properties are
identical. The complete current evidence and digests are under
[`artifacts/phase3-ufs-current-boot`](../artifacts/phase3-ufs-current-boot/8adf7e84-e97c-49c3-818a-f5958d14d6db/README.md).

**INFERRED.** A fastboot/warm-reset residue is not a sufficient root cause.
The near-identical failure after a hard reset also reduces support for a
transient link or random enumeration failure. Board selection or a changed
runtime UFS description is ruled out between these two boots. A rail or reset
timing defect remains possible, but the deterministic active-link PA/DL error
storm at WLUN traffic strengthens the G4 link/PHY hypothesis. DMA/IOMMU failure
is not eliminated by the zero response UPIU and high IOVA addresses, although
the repeated physical/data-link error flags and the matching OnePlus 7 Pro G4
evidence make it a weaker next experiment than the standard G3 cap.

**HARDWARE HOLD.** These are two failed boots in the same unresolved UFS
investigation. The project failure budget is exhausted. This review does not
authorize another boot. The next useful single hypothesis is that limiting the
GM1901 UFS host to HS-G3 prevents the PA/DL recovery storm. The prepared G3
image adds containment and early tracing as well as the gear cap, so a success
would be strong supporting evidence rather than exclusive proof. A matched
instrumented control would improve attribution but is likely to repeat a known
failure and is not selected automatically. Either path needs a new owner
decision and one separately authorized boot.

## Ranked mechanisms

1. **INFERRED, strongest; SUPPORTED by the 21 November boot. HS-G4 link
   instability or the G4 PHY calibration.**
   The same SM8150 controller on OnePlus 7 Pro (`guacamole`) had recurring
   PA generic and DL TCx replay flags under HS-G4, with data loss during
   recovery. Its maintainer reports working UFS with a G3 cap. The Pro's patch
   caps both directions before QCOM chooses the PHY gear. On this GM1901, the
   DT limit reaches both the initial PHY configuration and subsequent
   negotiated link parameters. These two effects belong to the same gear cap,
   so a successful test cannot distinguish bootstrap calibration from link
   quality at the negotiated gear. [OnePlus 7 Pro evidence and patch](https://github.com/TheDankMan94/oneplus7pro-postmarketos/blob/621a307d16a7a20987b31bf2e70273df23019635/device/testing/linux-postmarketos-qcom-sm8150/0010-ufs-qcom-cap-sm8150-at-hs-g3.patch)
2. **INFERRED. Rail lifetime, reference clock or reset ordering.** In a
   simulated merge of this unit's saved Android boot DTB #4 and DTBO #1
   (project 18857, PCB 14), the stock and Linux descriptions agree on two lanes,
   GCC core and UniPro clocks (37.5–300 MHz), clock names for the lane
   interfaces, and the providers and voltage constraints for VCC
   (PM8150 L10, 2.504–2.960 V), VCCQ (PM8150 L9, 1.2 V), VCCQ2 (PM8150 S4,
   1.8 V), PHY (PM8150 L5, 0.88 V) and PLL (PM8150L L3, 1.2 V).
   The Linux FDT uses GCC power domain and separate ICE device, and models
   device reset with active-low GPIO 175. Android has reset pinctrl states,
   marks L5 always-on and adds votes for VDDP ref-clock (L9) and VCCQ parent
   (PM8150L S8, 1.352 V). S8 is defined in the Linux tree, but no equivalent
   explicit UFS vote was found. These are differences in software description.
   Measured rail voltage and physical reset timing remain UNVERIFIED. A
   persistent link before INQUIRY makes a completely missing PHY, clock or
   regulator probe less likely. [Board selection evidence](evidence/2026-11-20-phase0/selection-analysis.md)
3. **INFERRED. Clock scaling, error recovery, DMA or generic kernel defect.**
   The hard-reset boot reproduced the original timing and failure, so retained
   fastboot state is no longer a sufficient explanation. The retained ring
   still lacks the initial power-mode negotiation, so exact negotiated gear
   and the first failing transaction remain unknown. Software recovery timed
   out. The zero response UPIU keeps DMA/IOMMU or completion failure open, but
   the simultaneous PA/DL history argues for testing link gear first. The
   working GM1903 port reports 7.0 and UFS but publishes no exact kernel
   artifact, negotiated gear, UFS model or matched firmware baseline.
   [Pinned GM1903 report](https://github.com/regueiroangel/oneplus7-postmarketos/blob/ca85c2a02549be25db542186e1cb4ee3bd7a12d7/README.md)

**UPSTREAM comparison.** The pinned kernel's OnePlus 7 Pro and 7T
(`hotdogb`) DTS files share the same OnePlus common include as the GM1903
port's patch. Hotdog (`hotdog`, HD1913) is the 7T Pro. Its direct 6.17 path
timed out at the first NOP even with applied G3, added QMP PCS/lane values
and separate reset-order experiments. Its working 6.16 V33 had a different
DMA symptom and required 32-bit coherent DMA under a temporary SMMU bypass.
The GM1901 FDT carries the UFS SMMU stream `0x300` and ICE phandle.
The HD1913 results constrain hypotheses without establishing a useful
reset, calibration or DMA change for GM1901.
[Hotdog experiments](https://github.com/Sr-0w/hotdog-linux-bringup/blob/47087509c4289c2580c54f5433e55366b2e00445/docs/evidence/2026-07-31-direct-native-ufs.md)
· [V33 result](https://github.com/Sr-0w/hotdog-linux-bringup/blob/47087509c4289c2580c54f5433e55366b2e00445/docs/mainline-bringup.md)

## Pinned source and compiled tree

The live DTB from the old boot has SHA-256
`c148b183454fee2b0a841b62e6a4eebbc90a58b24575ccfc6fd91433042acb6c`.
Its two UFS nodes match the installed image's appended DTB property-for-property.
The stock comparison used base DTB SHA-256 `d50ab42d01544bc8b5631c8e2f25c051871e2f6562d5705887e3d19e6259eff9`
and overlay SHA-256 `88372529dfdb24a374f9e8a2173679fe4c4821d117b97c063781208c248a45e6`.
All 132 overlay fragments resolved in the local simulator. [Runtime DTB](../artifacts/phase3-install-run/20261120-220141/pmos-logs/fdt.dtb)

Used the cached source tag `v7.0.0-sm8150` (commit
`8e126dbc4044ef2cec3ebe5754ddb05faa554af6` in [sources.lock](../manifests/sources.lock)).
The cached source tarball SHA-256 is
`708a97848f3e0e93553c30328f5a3d2a9ea2b483a8e072e973b33a30871c85ab`.
Its SHA-512 matches the pinned APKBUILD. The package's UFS DTS patch targets
Xiaomi Cepheus. The OnePlus port's board and charging patches leave the UFS
core and PHY code intact.

| Code in the pinned tree | Relevant operation |
| --- | --- |
| `arch/arm64/boot/dts/qcom/sm8150.dtsi`, `sm8150-oneplus-common.dtsi` | Controller, QMP, GCC, interconnect and RPMh supply links. |
| `drivers/ufs/host/ufs-qcom.c` | Reads the host limit, sets default rate B and PHY gear, then applies the DT limit. Resets QCOM HCI, sets PHY mode, powers and calibrates it, programs UniPro startup timers and disables local TX LCC. Negotiation limits both directions and prepares the device ref clock for HS. |
| `drivers/phy/qualcomm/phy-qcom-qmp-ufs.c` | SM8150 QMP v4 enables rails then clocks. Calibration asserts reset, programs base tables plus gear/rate overlays, releases reset, starts SerDes and polls PCS_READY. A ready PCS can still suffer errors carrying traffic. |
| `drivers/ufs/core/ufshcd.c` | Link starts at PWM G1. NOP, device-init query and descriptor setup precede HS power negotiation and async WLUN scan. Recovery records UIC faults and may issue abort/reset and retry. |
| `drivers/ufs/host/ufshcd-pltfrm.c` and `Documentation/devicetree/bindings/ufs/ufs-common.yaml` | Parse `limit-hs-gear` as a symmetric HS cap. Rate and lanes are independent. |

**OBSERVED / INFERRED secondary failure.** The
[oops transcript](../artifacts/phase3-install-run/20261120-220141/initramfs-telnet-ufs-4.txt#L72)
shows `bkops_termination_latency_show → ufs_sysfs_read_desc_param →
__pm_runtime_resume`, with argument `0x1c8` and fault address `0x388`.
The descriptor helper takes `host_sem` and calls `ufshcd_rpm_get_sync()`.
That helper constructs `&hba->ufs_device_wlun->sdev_gendev`. The failed WLUN
registration clears `ufs_device_wlun`, which explains the NULL-plus-offset
argument and an oops while holding the semaphore. This is downstream of the
boot failure. Linux v7.1 retains the descriptor call and the unchecked runtime
PM helper. A future fix needs a valid WLUN reference and proper PM error
handling across affected entry points. No comparable, verified upstream fix
for this GM1901 failure was identified. [v7.1 descriptor code](https://github.com/torvalds/linux/blob/v7.1/drivers/ufs/core/ufs-sysfs.c#L1013)
· [v7.1 PM helper](https://github.com/torvalds/linux/blob/v7.1/drivers/ufs/core/ufshcd-priv.h)

## Offline result

The board-local change is `limit-hs-gear = <3>;` on
`/soc@0/ufshc@1d84000`. Apply it only to the GM1901 experiment, leaving
the SM8150 common DTS unchanged. Both images use the exact installed kernel
and initramfs payloads. Their identical instrumentation starts tracing at
boot and stops userspace in the existing pre-mount debug shell. The images
were reproduced byte-for-byte in two runs with no container network or device
passthrough. A separate parser verified both boot headers, legacy IDs,
addresses, append boundaries, command lines, ramdisks and SHA-256 digests.
Semantic comparison of every DT property and node found exactly the added
gear property. No kernel or rootfs rebuild was required.

The hard-reset capture was the second failed hardware result. The G3 candidate
has since been booted once and enumerated UFS completely (see the result section
at the top of this document). The matched control remains unbooted by design:
it would separate the gear cap from the tracing and command-line differences but
is expected to repeat the known failure. Rootfs mount and `pmos_continue_boot`
are write-capable and await their own decision. Gate 3 remains open.

[Runbook](phase3-ufs-validation.md) · [image manifest](../artifacts/pmos/2026-11-20-ufs/manifest.json)
