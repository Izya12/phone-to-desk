# Wi-Fi firmware bundle for OnePlus 7 (GM1901, guacamoleb) — sources, hashes, integration

Date: 2026-11-20. Work performed without touching any phone partition: the phone
was only queried read-only over ADB, and all firmware files were extracted
offline from official OxygenOS OTA packages.

Related: [phase2-diag-image.md](phase2-diag-image.md) (USB-only RAM image),
[phase1-gate1-report.md](phase1-gate1-report.md) (kernel/rootfs build).

## 1. Device state (Step 1) — OBSERVED, read-only

| Item | Value |
|---|---|
| Serial / model | `37d5a1f7`, GM1901 (OnePlus 7, `guacamoleb`) |
| LineageOS | `22.2-20250504-NIGHTLY-guacamoleb` (Android 12 base) |
| Vendor build fingerprint | `OnePlus/OnePlus7/OnePlus7:12/SKQ1.211113.001/P.202303230244:user/release-keys` |
| Baseband | `Q_V1_P14,Q_V1_P14` |
| Active slot | `_b` |
| Modem/dsp partitions | `modem_a` = sde4, `modem_b` = sde32, `dsp_a` = sde9, `dsp_b` = sde37, `bluetooth_a` = sde5, `bluetooth_b` = sde33 |
| Firmware mount | `/dev/block/sde32` (modem_b) mounted **ro** vfat on `/vendor/firmware_mnt` |

Read-only limits: the ADB shell user cannot list `/vendor/firmware_mnt`
(`Permission denied`, `fmask=0337`) and cannot read the `brw------- root`
block nodes, so file-level hashes of the *device's* modem partition would
require `adb root`. That escalation was **not** used — the OTA route below is
the task-preferred offline path, and it covers exactly the device's firmware
generation: the vendor build `P.202303230244` is the GM1901_11.H.40 build from
2023-03-23, i.e. the OOS 12 package used here (OBSERVED fingerprint, INFERRED
package identity match by build date and variant).

Port author's documented working combination (UPSTREAM,
`regueiroangel/oneplus7-postmarketos@ca85c2a0`, README):
- OOS 11 `modem` partition → `modem.mdt` + `modem.bNN` (the OOS 12 modem does
  not fit `mpss_mem`, per the port);
- OOS 12 `modem` partition → `wlanmdsp.mbn` (`WLAN.HL.3.0.c8-00232`) and the
  OnePlus `bdwlan.bin`;
- generic linux-firmware `board-2.bin` with OOS 11 WLAN firmware crashes the
  WLAN PD (UPSTREAM).

## 2. Firmware sources (Step 2) — OBSERVED

Both packages are official OnePlus full-OTA zips (recovery-flashable, A/B
`payload.bin`), downloaded on the build host only. MD5 of the OOS 11 package
was checked against the published value in the XDA OnePlus 7 OTA index
(`xdaforums.com/t/…3937152/`, read through a text mirror).

| Item | OOS 11 package | OOS 12 package |
|---|---|---|
| Filename / build tag | `OnePlus7Oxygen_14.P.44_OTA_0440_all_2205261923_742274f6d32.zip` (11.0.8.1, GM57AA = GM1901 India / GM1905 Global) | `GM1901_11.H.40_4400_202303231752` (OOS 12, Android 12, GM1901 India) |
| Bytes | 2 583 668 604 | 3 533 989 081 |
| MD5 | `b70021de9df60bb4ad7c6c3c98b28706` (published match) | — |
| SHA-256 | `dae3bda49fefb3b16d66487e20346a305f0a3d558f548baa7235860a17c88e0e` | `2fb698275741d0e9edff3c13ac28069637bffc8c42b40f262eab33cc631be3df` |
| URL | `otafsg-cost-az.coloros.com/…/OnePlus7Oxygen_14.P.44_…_742274f6d32.zip` | `gauss-otacostmanual-sg.allawnofs.com/remove-0ae35d7…/ota/23/03/28/1223d12a….zip` (needs client UA, e.g. `okhttp/4.9.0`; browser UA → 403) |
| Extracted `modem` image | 171 069 440 B (vfat) | 157 790 208 B (vfat) |

Extraction used the port's stdlib-only `tools/payload_extract.py` (full-OTA
`payload.bin`, XZ/BZ2 op support): `payload_extract.py <ota.zip> <outdir> modem`.
The resulting `modem.img` files were mounted `-o loop,ro -t vfat`; files were
copied out, nothing was written.

## 3. Extracted files and hashes — OBSERVED

### OOS 11 `modem` (chosen for the modem PAS image)

- `modem.mdt` — 9 260 B, sha256 `a7051126a3442be520609a3d138344a4de8cc9869b4821edf95bfb89bc38be4d`
- 30 segments `modem.b00…modem.b31` (b16 and b22 absent, as referenced by the
  mdt), total **75 885 395 B** — fits the 150 MiB `mpss_mem`
  (`0x9600000` = 157 286 400 B, `&mpss_mem` in `sm8150-oneplus-common.dtsi`) with
  ~77 MiB headroom. Full per-file list: `artifacts/firmware/guacamoleb-bundle-meta/SHA256SUMS`.
- `modemr.jsn` `d9fb1cfc…`, `modemuw.jsn` `e75d94b6…` (pd-mapper maps, kept for
  completeness).
- `bdwlan.bin` (OOS 11) — 26 328 B, sha256 `2733bd105b92ff905f649a984eb18eb5f90d985e9c4b858579cfd604e3ce3f7b`
- `wlanmdsp.mbn` (OOS 11) — version `WLAN.HL.3.2.0.c2-00011`, sha256 `9197485aa37c04642bbbdbd2fad53ff1051d7c85608105f675ea9ac1e720932e`
  — **not used**: the port reports this generation crashes the WLAN PD.

### OOS 12 `modem` (chosen for WLAN)

- `wlanmdsp.mbn` — 4 070 084 B, sha256
  `c3c22b29388a4ddda9ab1de991d17f953d56ec38ee170c0190ff2ecc75e7c408`,
  version string `WLAN.HL.3.0.c8-00232-QCAHLSWMTPLZ-1.513311.2.516802.1` —
  exactly the version the port documents as working.
- `bdwlan.bin` — 26 328 B, sha256
  `e90f6d6bc5ae5df2242a477a2a57c78294c71f760bbfc93234971a161e92ef62`,
  MD5 `e83fe8a281790048e206f2ec14752fc8` (the input for `board-2.bin`).
- `modem.mdt`/segments also extracted for comparison: total 78 861 565 B (by
  segment sum also smaller than `mpss_mem`, but the port documents the OOS 12
  modem as not fitting / not working; OOS 11 is used as documented).
- `adspr.jsn`, `adspua.jsn`, `cdspr.jsn`, `modemr.jsn`, `modemuw.jsn`,
  `slpir.jsn`, `slpius.jsn` maps are present in both images.

### Generic WCN3990 API descriptor

- `firmware-5.bin` — 60 B, sha256 `fef6539e0127579536bc977be57a90d018b83f2931fedc3a8870fbe38d6c4127`,
  from Alpine `linux-firmware-ath10k 20261019-r0` (`…/WCN3990/hw1.0/firmware-5.bin.zst`).

## 4. `board-2.bin` generation (Step 3) — OBSERVED

The kernel builds the board name in `ath10k_core_create_board_name()`
(verified in the pinned kernel source): for QMI ids it is
`bus=snoc,qmi-board-id=<id>`, with `0xff` used when the firmware reports an
unprogrammed board id — matching the port's `bus=snoc,qmi-board-id=ff`.

```sh
cat > bdencoder.json <<'EOF'
[
	{"names": ["bus=snoc,qmi-board-id=ff"], "data": "/root/firmware/extracted/oos12/bdwlan.bin"}
]
EOF
python3 qca-swiss-army-knife/tools/scripts/ath10k/ath10k-bdencoder \
  -c bdencoder.json -o bundle/ath10k/WCN3990/hw1.0/board-2.bin
```

Validation with the encoder's inspection mode:

```
FileSize: 26396
FileCRC32: 65b65cb1
FileMD5: c260b140f21da4d1ffe9c2ec305dfcf8
BoardNames[0]: 'bus=snoc,qmi-board-id=ff'
BoardLength[0]: 26328
BoardCRC32[0]: 7cc9b0d7
BoardMD5[0]: e83fe8a281790048e206f2ec14752fc8   (== bdwlan.bin MD5)
```

`board-2.bin` sha256 `fd003f19cad4c70d20021d9af23091acfa39b747c1b21c992f33326a2c35d28f`,
26 396 B. The original `bdwlan.bin` is preserved in the metadata directory with
its hash; both hashes are recorded in
`artifacts/firmware/guacamoleb-bundle-meta/manifest.json` and
`manifests/sources.lock`.

## 5. Bundle layout (Step 4)

```
lib/firmware/
├── ath10k/WCN3990/hw1.0/
│   ├── board-2.bin          # generated from OnePlus bdwlan.bin (OOS 12)
│   └── firmware-5.bin       # generic WCN3990 API descriptor
└── qcom/sm8150/oneplus7/
    ├── modem.mdt            # OOS 11 modem PAS image
    ├── modem.b00 … b31      # 30 segments, 75 885 395 B
    ├── modemr.jsn, modemuw.jsn
    └── wlanmdsp.mbn         # OOS 12 WLAN DSP firmware (WLAN.HL.3.0.c8-00232)
```

The `qcom/sm8150/oneplus7/modem.mdt` path is not a guess: the pinned kernel
tree's `arch/arm64/boot/dts/qcom/sm8150-oneplus-common.dtsi` sets
`&remoteproc_mpss { status = "okay"; firmware-name = "qcom/sm8150/oneplus7/modem.mdt"; };`.

### Kernel configuration and modules — OBSERVED

From `config-postmarketos-qcom-sm8150.aarch64` (Phase 1 pin):
`CONFIG_ATH10K=m`, `CONFIG_ATH10K_SNOC=m`, `CONFIG_QCOM_Q6V5_PAS=m`,
`CONFIG_QCOM_WCNSS_PIL=m`, `CONFIG_QRTR*` modules, `CONFIG_MODULE_COMPRESS_ZSTD=y`,
`CONFIG_MODULE_DECOMPRESS=y` (compressed `.ko.zst` loadable at runtime).

The kernel package's own `modules.dep` is empty (all 826 lines have no
dependencies — cross `depmod` did not resolve), so a correct `modules.dep` was
regenerated on the host with `depmod -b <tree> 7.0.0-sm8150` (kmod 34.2). The
resulting chains used for the image:

- `ath10k_snoc`: rfkill → qcom_glink_smem → qcom_common → cfg80211 →
  mac80211 → ath → ath10k_core → ath10k_snoc (8 modules, 1 425 813 B compressed)
- `qcom_q6v5_pas`: qcom_glink_smem → qcom_common → qcom_sysmon → qcom_q6v5 →
  qcom_pil_info → qcom_q6v5_pas (6 modules)
- `qcom_wcnss_pil`: qcom_glink_smem → qcom_common → qcom_sysmon →
  qcom_pil_info → qcom_wcnss_pil (5 modules)

13 unique modules (~1.4 MiB compressed) are shipped in the Wi-Fi image.

### Boot-time sequence used by the Wi-Fi diagnostic image

`/bin/wifi-start.sh` (run only when the cmdline contains `diag.wifi=1`):

1. `modprobe qcom_q6v5_pas` — binds `remoteproc_mpss` (status "okay" in the
   OnePlus common DTSI) and loads `qcom/sm8150/oneplus7/modem.mdt` + segments;
2. `modprobe qcom_wcnss_pil` — harmless if no WCNSS node exists;
3. `modprobe ath10k_snoc` — probes `wifi@18800000`, loads
   `ath10k/WCN3990/hw1.0/firmware-5.bin` + `board-2.bin`;
4. records `dmesg`, remoteproc states, `/sys/class/ieee80211`, network
   interfaces into `/tmp/collect/wifi.log`.

### No conflicting firmware packages

The Phase 1 rootfs already carries Alpine `linux-firmware-ath10k` with
`ath10k/WCN3990/hw1.0/board-2.bin.zst` (generic) and `firmware-5.bin.zst`. The
kernel firmware loader tries the exact uncompressed name first and the
compressed variants only afterwards, so the bundled plain `board-2.bin`
overrides the generic blob; package removal restores the generic state.
`qcom/sm8150/oneplus7/` exists only in this bundle (no conflict).

## 6. Wi-Fi diagnostic RAM image — built and structurally validated (Step 4) — OBSERVED

The already-planned USB-only image stays untouched
(`oneplus7-gm1901-test-ram.img`, sha256 `6e242a24…`). A separate image was built:

| Item | Value |
|---|---|
| Image | `artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-wifi.img` |
| Size | 59 150 336 B (< 100 663 296 B `boot` partition, < 805 306 368 B fastboot limit) |
| SHA-256 | `fdaa998e292da706e0ca1d8982cb30b3f86ac8dc992d297ce70825482de6931c` |
| Initramfs | `initramfs-diag-wifi.gz`, 42 045 578 B, sha256 `36c88a068a1e152f00130d0bc90c6fe72bab6e9160df40a16ee2bb9f9b19a2bd` |
| Cmdline | `console=tty0 loglevel=7 rdinit=/init panic=10 diag=1 diag.wifi=1` |
| Kernel/DTB | same Phase 1 `vmlinuz` + `sm8150-oneplus-guacamoleb.dtb` (msm-id `<339 0x20000>`, board-id `<0 0>`) |

Offline validation of the packed image (cpio extraction + hashes):
`board-2.bin fd003f19…`, `firmware-5.bin fef6539e…`, `modem.mdt a7051126…`,
`wlanmdsp.mbn c3c22b29…`, 30 modem segments totalling 75 885 395 B, patched
`/init` with the `diag.wifi=1` hook, `wifi-start.sh` present, `modules.dep`
contains the dependency lines and 13 `.ko.zst` files.

## 7. Compatibility assumptions and remaining uncertainties

- **Modem generation**: OOS 11.0.8.1 modem image is assumed to be the
  documented-working one (UPSTREAM); its segment sum is 75.9 MiB vs the 150 MiB
  `mpss_mem`. The port's statement that the OOS 12 modem "does not fit" could
  not be reproduced by simple segment-sum arithmetic (78.9 MiB also fits); it is
  treated as UPSTREAM guidance, and OOS 11 is used as documented.
- **`wlanmdsp.mbn` loading**: the port lists it as required, but no string in
  this kernel's `ath10k_core`/`ath10k_snoc`/`qcom_*` modules requests
  `wlanmdsp.mbn`, and no device tree node names it. It is shipped in the port's
  documented path anyway; if it turns out unused, removing it changes nothing.
  The actual WLAN bring-up path (`firmware-5.bin` + `board-2.bin` via
  `ath10k_snoc`) is UNTESTED on hardware.
- **Board name selection**: `bus=snoc,qmi-board-id=ff` is the fallback name used
  when QMI reports board id 0xff. If the hardware reports a programmed board id,
  ath10k may also try `bus=snoc,qmi-board-id=<id>,qmi-chip-id=<id>` first and
  fall back; only the fallback image is encoded (as the port documents). The
  actual `qmi chip_id/board_id` values must be captured from the first boot log
  on hardware.
- **Firmware validity for Wi-Fi**: the OOS 12 files originate from the same
  build generation the device runs (`P.202303230244`), but they are still
  vendor-signed blobs used outside their Android loader context; functional
  Wi-Fi remains UNTESTED until the owner-authorized hardware run.
- **Memory/timing**: running modem PAS + WLAN from a 1 GiB RAM initramfs
  environment (plus the 76 MiB firmware) is within limits, but crash/behaviour
  of the vendor firmware under mainline remoteproc is unknown.

## 8. Required changes for the next test image

1. Use `oneplus7-gm1901-test-ram-wifi.img` (not the USB-only image) for the
   Wi-Fi experiment; boot with `fastboot boot` (no writes, DTBO untouched).
2. Keep USB networking/SSH as the primary control channel; the Wi-Fi attempt
   must not replace it.
3. After boot, collect `/tmp/collect/wifi.log`, `dmesg`, `/sys/class/ieee80211`,
   `ip link`, remoteproc states; export before reboot (RAM logs are lost).
4. If `ath10k_snoc` fails, the first debug step is the QMI board/chip id from
   dmesg (then re-encode `board-2.bin` with the correct name/variant).
5. For a permanent installation, add `firmware-oneplus-guacamoleb` to the device
   package dependencies (the APKBUILD is prepared in `packaging/`), and keep the
   generic `linux-firmware-ath10k` package installed (it provides other files).

## 9. Safe rollback

- Host-side: delete `artifacts/firmware/guacamoleb-bundle*`; nothing outside the
  workspace changed. The OTA zips remain in the build container volume
  (`/root/firmware`) and can be removed there.
- Package-side: `apk del firmware-oneplus-guacamoleb` removes only the bundled
  files; the generic `.zst` firmware files from `linux-firmware-ath10k` remain.
- Device-side: none of this work writes to the phone. The Wi-Fi image is only
  booted with `fastboot boot` (RAM); a failed attempt reboots back to the
  existing LineageOS installation. No partition, boot slot, EFS, `modemst1/2`,
  `fsg` or `persist` data is touched, and no EDL or modem update is involved.

## 11. WLAN bring-up chain — corrected analysis (2026-11-20, second pass)

The first integration assumed that loading `qcom_q6v5_pas` + `qcom_wcnss_pil` +
`ath10k_snoc` via `modprobe` is sufficient. That is wrong; this section records
what the pinned kernel 7.0 tree and DT actually provide.

- **remoteproc / modem**: `&remoteproc_mpss` (status `okay`, firmware-name
  `qcom/sm8150/oneplus7/modem.mdt` in `sm8150-oneplus-common.dtsi`) is served by
  `qcom_q6v5_pas` (`CONFIG_QCOM_Q6V5_PAS=m`). The modem firmware hosts the
  platform's protection-domain services that WLAN depends on.
- **QRTR**: `CONFIG_QRTR=m`, `CONFIG_QRTR_SMD=m` — the QMI transport used by
  `ath10k` (`ath10k_qmi` uses the in-kernel `qmi_interface`,
  `CONFIG_QCOM_QMI_HELPERS=y`, so no userspace QMI client is needed for WLFW).
  `ath10k_qmi` additionally uses `qcom_scm_assign_mem` MSA-permission calls
  (`drivers/net/wireless/ath/ath10k/qmi.c`); this is the WLAN protection-domain
  memory handoff, not a separate kernel driver.
- **WLAN protection domain**: `CONFIG_QCOM_PDR_HELPERS=y` and
  `CONFIG_QCOM_PDR_MSG=y` are built in — the kernel has the protection-domain
  messaging machinery, but the PD *map database* and the PD *firmware files*
  are served by userspace (see below), not by the kernel.
- **`wlanmdsp.mbn` is never requested by the kernel**: a full streaming grep of
  the 7.0 `drivers/` tree and a search through every module's strings found no
  reference to `wlanmdsp`; there is also **no `wpss`/`wcnss-pil` device-tree
  node** on SM8150 (`qcom_q6v5_wcss` only binds ipq8074/qcs404 compatibles, and
  `qcom_wcnss_pil` binds the legacy `qcom,wcnss-pil` binding used on older
  SoCs). Therefore `wlanmdsp.mbn` reaches the WLAN DSP through the platform
  firmware services (the "remote file system"/TFTP path), i.e. via **userspace
  PD services**, which is why the port lists the file even though `modprobe`
  alone cannot consume it.
- **QCOM_WCNSS_PIL is not used on SM8150**: no matching DT node exists, and the
  driver targets the older external-WCNSS platforms. It is **excluded** from
  the corrected Wi-Fi image (loading it is harmless but misleading, and it is
  the kind of "conflicting/unnecessary driver" this review was asked to
  resolve).
- **rmtfs / pd-mapper / tqftpserv are userspace requirements** (INFERRED from
  the upstream linux-msm design and the DT/kernel evidence above):
  - `rmtfs` — Remote File System Service; serves the modem's remote storage
    over QRTR using the `qcom,rmtfs-mem` share. The OnePlus common DT deletes
    the generic node and defines `rmtfs_mem: memory@f2901000` (size 0x200000,
    `qcom,client-id = <1>`, `qcom,vmid = <15>`), and
    `CONFIG_QCOM_RMTFS_MEM=y` provides `/dev/qcom_rmtfs_mem0`. **This is the
    component that would need NV storage access if pointed at `modemst1`,
    `modemst2`, `fsg` or `persist` — that is NOT enabled, not configured and
    not part of this bundle.** Enabling it requires explicit owner approval and
    a separate risk decision; for the RAM diagnostic the modem PD is expected
    to work partially or fail, which is acceptable and will be observed.
  - `pd-mapper` — serves the protection-domain map JSON files (e.g.
    `modemr.jsn`, `adspua.jsn`, `slpir.jsn`, `slpius.jsn`, all present in the
    extracted OOS 12 modem partition and staged in our bundle) to subsystems
    over QRTR; read-only, no NV access.
  - `tqftpserv` — QRTR TFTP server; serves auxiliary firmware images such as
    `wlanmdsp.mbn` from a local directory to remote processors; read-only.
  These daemons are **not included in the RAM initramfs** (they would need
  static builds and a storage backend). The RAM image can validate stages
  1–3 (mpss remoteproc, QRTR transport, ath10k probe up to the firmware/QMI
  exchange); a full WLAN bring-up must run on the installed rootfs (Phase 3)
  with `rmtfs`, `pd-mapper`, `tqftpserv` and a read-only firmware directory.
  For the installed system this is a separate integration step, and the
  device package already depends on `rmtfs`; `pd-mapper`/`tqftpserv` must be
  added explicitly.
- **Userspace package availability (OBSERVED, Alpine edge aarch64 indexes):**
  `rmtfs` 1.3-r0, `tqftpserv` 1.3-r0 and `qrtr` 1.2-r1 are available in
  main/community; **`pd-mapper` was not found** in those indexes (only main and
  community were checked) — it must be located in testing or built locally,
  and this is an open integration item before a Phase 3 WLAN test.
  None of these packages are installed or started by this bundle, and no NV
  storage path is configured for `rmtfs`.

## 12. Corrected Wi-Fi RAM image v2 (new name, new hash)

The v1 Wi-Fi image is kept unchanged; the corrected integration is a **new**
artifact:

| Item | Value |
|---|---|
| Image | `artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-wifi-v2.img` |
| Size / sha256 | 59 162 624 B / `ca6f37fd0bffc4f14d06ea3e8badf7cb7104074bd47073a10296ca22275e0aff` |
| Initramfs | 42 060 561 B, sha256 `8ba00ec563ba87f2709c2743ffac93c24333d4bc6c83713254c193d36e794343` |
| Cmdline | `console=tty0 loglevel=7 rdinit=/init panic=10 diag=1 diag.wifi=1` |
| Modules | 14 (adds `qrtr`, `qrtr-smd`; **drops `qcom_wcnss_pil`**) |
| Changed files | `tools/firmware/build-wifi-initramfs.sh`, `/bin/wifi-start.sh` (staged log: mpss → QRTR → ath10k) |

The boot-time script now logs the three stages and dumps remoteproc states,
QRTR state, `ieee80211` presence and dmesg into `/tmp/collect/wifi.log`, so the
owner-run test can observe exactly where the chain stops. v1 remains
`fdaa998e…`; the USB-only baseline remains `6e242a24…`.

## 13. Packaging — real APK built and verified

The APKBUILD layout bug is fixed: the bundle tarball now contains a single
top-level directory (`firmware-oneplus-guacamoleb-20261120/`) with `ath10k/`
and `qcom/` at its root, and `builddir="$srcdir/firmware-oneplus-guacamoleb-$pkgver"`
matches it. `sha512sums` was filled from the actual tarball
(`722f92e29eefd5022b4de20eae84824d0158f8ac4ff9cd9daeba83a9aea1e578eaaec91a2715792667cb60730b5f3fbb382438aedd427695c96e62a88254982f`).

Built with the pinned pmbootstrap:

- `firmware-oneplus-guacamoleb-20261120-r0.apk` — 39 054 330 B,
  sha256 `90945de9d07c4335954f07ce432e02e91325cc45709581b837039b419217b1cd`;
- 36 firmware files in the package under `lib/firmware/` (2 WLAN + 34 qcom);
- install/remove test in a clean aarch64 apk root: 36 files after `add`,
  **0 files after `del firmware-oneplus-guacamoleb`** (no leftovers);
- the plain `board-2.bin` replaces the distro's `board-2.bin.zst` by name
  precedence, and removing the package leaves the generic files untouched.

The exact package is copied to
`artifacts/pmos/2026-11-20-diag/firmware-oneplus-guacamoleb-20261120-r0.apk`.

## 10. Evidence files

- `artifacts/firmware/guacamoleb-bundle/` — 36 proprietary files (not for git):
  `ath10k/WCN3990/hw1.0/{board-2.bin,firmware-5.bin}`,
  `qcom/sm8150/oneplus7/{modem.mdt,modem.b00…b31,modemu*.jsn,wlanmdsp.mbn}`.
- `artifacts/firmware/guacamoleb-bundle-meta/manifest.json` — sources, byte
  sizes, all SHA-256 hashes, board-2 details, version strings, mpss_mem math.
- `…/meta/SHA256SUMS` — flat hash list, `…/meta/board-2.info` — encoder report.
- Image and initramfs in `artifacts/pmos/2026-11-20-diag/`.
- Reproduction scripts: `tools/firmware/` (fetch, extract, bundle, Wi-Fi
  initramfs), packaging: `packaging/firmware-oneplus-guacamoleb/`.
