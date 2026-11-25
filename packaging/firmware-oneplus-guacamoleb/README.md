# firmware-oneplus-guacamoleb — packaging notes

Purpose: install the proprietary firmware for the OnePlus 7 (guacamoleb)
required by Wi-Fi (verified), modem/cellular data (MPSS + IPA), audio (ADSP),
SSC sensors (SLPI) and, if enabled, the compute DSP (CDSP).

Built package (verified, 2026-11-20, Wi-Fi/modem only):
`firmware-oneplus-guacamoleb-20261120-r0.apk`, 39 054 330 B,
sha256 `90945de9d07c4335954f07ce432e02e91325cc45709581b837039b419217b1cd`;
36 files under `lib/firmware/`, install adds them, `apk del` removes all of them
(0 files left in a clean test root). Copy:
`artifacts/pmos/2026-11-20-diag/firmware-oneplus-guacamoleb-20261120-r0.apk`.

The 2026-11-25 recipe **extends** that set without changing any path of the
existing Wi-Fi/modem files. **20261120 behaviour is preserved**: a bundle
containing only the previously verified files still builds a package that
installs exactly the same 36 files; the new DSP/IPA/TFA files are optional and
missing ones are reported, not fatal.

> **HARD PREREQUISITE for the Audio, Sensors and Modem-data hardware gates:**
> `adsp.*`, `slpi.*` and `ipa_fws.mbn` are **not** in this repository. The
> package builds without them (Wi-Fi/modem only), but Audio needs `adsp`,
> Sensors need `slpi` (+ `slpir.jsn`/`slpius.jsn`), and cellular data needs
> `ipa_fws.mbn`. Generate the bundle from a lawfully obtained OTA with
> `tools/firmware/extract-subsystem-firmware.py` before those gates. The
> LineageOS 24.0-20261115 set has been hashed into
> `manifests/firmware-subsystems.lock` (ADSP.HT.5.0.1-00196,
> SLPI.HY.2.2-00121, CDSP.HT.2.0.1-00172); `ipa_fws.mbn` is only extractable
> with `debugfs` (vendor partition) and is still UNKNOWN until then. If the
> 2.2-00121 SLPI build does not instantiate the sensors, regenerate from an
> OOS 11 OTA (2.2-00083).

## What is added on top of 20261120

| Subsystem | Files (under `/lib/firmware/qcom/sm8150/oneplus7/` unless noted) | Status |
|---|---|---|
| ADSP (audio) | `adsp.mdt`, `adsp.b00..bNN`, optional squashed `adsp.mbn` | UNTESTED on this unit |
| SLPI (SSC sensors) | `slpi.mdt`, `slpi.b00..bNN`, optional squashed `slpi.mbn` | UNTESTED on this unit |
| CDSP (optional) | `cdsp.mdt`, `cdsp.bNN`, optional `cdsp.mbn` | only if the Lead enables the node |
| IPA (modem data) | `ipa_fws.mbn` | UNTESTED |
| PD maps | `adspr.jsn`, `adspua.jsn`, `cdspr.jsn`, `slpir.jsn`, `slpius.jsn` (in-kernel `qcom_pd_mapper`) | UNTESTED |
| TFA9874 | `/lib/firmware/tfa98xx.cnt` | reference only; current driver embeds the profile and does not load it |

Both the split-PIL (`.mdt` + `.b*`) and squashed single-file (`.mbn`) forms are
installed for adsp/slpi/cdsp. The kernel `qcom_q6v5_pas` driver selects the form
from the DT `firmware-name`: a name ending in `.mdt` loads the split set, a name
ending in `.mbn` loads the single file. This lets the Lead choose in the DT
without rebuilding the package. The squashed `.mbn` is produced by the
extractor from the same signed segments (ELF `p_offset` walk, `pil-squasher`
layout).

`ipa_fws.mbn` is the signed ELF from the vendor partition
(`/firmware/ipa_fws.elf`), renamed to `.mbn`; the DT must use
`qcom,gsi-loader = "self"` and `firmware-name = "qcom/sm8150/oneplus7/ipa_fws.mbn"`
(the path the reference OnePlus ports use). It is loaded through TrustZone PAS.

## Why the bundle is local (not a URL)

The bundle is proprietary and must not live in the repository. The APKBUILD
consumes a locally generated tarball. Same pattern as the verified 2026-11-20
package and the reference `firmware-oneplus-guacamole` aport.

## Generate the bundle

Run in the `pmos-build` container (needs loop/disk tools and the OTA cache; no
network at run time, no device contact). All reads are read-only: FAT images are
read with `mcopy`, the vendor ext4 image with `debugfs`, nothing is mounted
read-write.

```sh
# 1. Extract everything except the modem from the LineageOS OTA
python3 tools/firmware/extract-subsystem-firmware.py \
    artifacts/lineageos/lineage-24.0-20261115/lineage-24.0-20261115-nightly-guacamoleb-signed.zip \
    --out /root/firmware/bundle --firmware-only
# -> firmware-oneplus-guacamoleb-20261125.tar.gz
#    qcom/sm8150/oneplus7/{adsp,slpi,cdsp}.* + ipa_fws.mbn + *.jsn
#    ath10k/... from the same OTA's modem partition (bdwlan) is NOT rebuilt
#    here; the verified board-2.bin below is kept.

# 2. Keep the verified Wi-Fi/modem files from 2026-11-20
cp -a artifacts/firmware/guacamoleb-bundle/ath10k    /root/firmware/bundle/
cp -a artifacts/firmware/guacamoleb-bundle/qcom/sm8150/oneplus7/modem.* \
      artifacts/firmware/guacamoleb-bundle/qcom/sm8150/oneplus7/wlanmdsp.mbn \
      /root/firmware/bundle/qcom/sm8150/oneplus7/
#    (modem from OOS 11 is required: the OOS12/LineageOS modem spans 160 MiB and
#     does not fit the 150 MiB mpss_mem; do not replace it)

# 3. TFA9874 profile: from the lawfully obtained OxygenOS vendor image, if you
#    have it (optional). The driver does not load it at runtime.
#    cp /path/to/vendor/firmware/tfa98xx.cnt /root/firmware/bundle/

# 4. Repack deterministically (single top-level directory)
cd /root/firmware/bundle
tar --sort=name --mtime='1970-01-01 00:00Z' --owner=0 --group=0 \
    --numeric-owner -czf ../firmware-oneplus-guacamoleb-20261125.tar.gz \
    firmware-oneplus-guacamoleb-20261125
```

## Build the package (in the pmaports checkout)

```sh
mkdir -p <pmaports>/device/testing/firmware-oneplus-guacamoleb
cp APKBUILD VERSIONS <tarball> <pmaports>/device/testing/firmware-oneplus-guacamoleb/
cd ~/.local/var/pmbootstrap
python3 pmbootstrap.py --as-root -y checksum firmware-oneplus-guacamoleb
python3 pmbootstrap.py --as-root -y build --force firmware-oneplus-guacamoleb
```

`sha512sums` in the tracked recipe is filled offline from the local inputs by
`tools/userspace/fill-apkbuild-checksums.py` (no network needed), so the recipe
is buildable as-is once the tarball and `VERSIONS` are placed beside it. The
line `VERSIONS` in `source=` is a tracked text file and also gets its checksum.

## Generated bundle 2026-11-25 (offline build evidence)

Produced with `tools/firmware/extract-subsystem-firmware.py` from
`lineage-24.0-20261115-nightly-guacamoleb-signed.zip` (sha256 `f746438e…`),
merged with the verified 2026-11-20 Wi-Fi/modem set:

* `firmware-oneplus-guacamoleb-20261125.tar.gz` — 92 files, 50 713 050 B,
  **sha256 `197ac65caff18554d2b5a5baf5408655719fd659c7eb972a5ed6f8df9c48024f`**,
  sha512 `20ecac0886ec465bd7a3ce24f255cd015b1d8e3db8f2c404d6c1ecc2c2f474e8005ecfd4580dc1c575ff87e0305e7f5021759758e016da6dd02b3214708c26ee`.
* `VERSIONS` — every file's sha256 plus the DSP versions:
  ADSP.HT.5.0.1-00196-SM8150-1, SLPI.HY.2.2-00121-SM8150AZL-1,
  CDSP.HT.2.0.1-00172-SM8150-2.
* `ipa_fws.mbn` — 41 280 B, sha256 `492fac9524f37f92…`, from the vendor
  `/firmware/ipa_fws.elf`.
* PD maps: `adspr/adspua/cdspr/slpir/slpius.jsn`.
* The shared vendor image has **no** `/firmware/tfa98xx.cnt`; the TFA9874
  driver embeds the profile, so the file is legitimately absent (the recipe
  warns, does not fail).

Offline package build result (pmbootstrap 3.12.1, offline, `--as-root`):
`firmware-oneplus-guacamoleb-20261125-r0.apk`, 48.33 MiB, sha256
`30820824dafbf0f3c43c66c9746c62dfb561c46c385c5da4b9f6972b6ef000bf`
(107 package entries; `adsp.mdt`, `slpi.mbn`, `ipa_fws.mbn`, `modem.mdt`,
ath10k and every `.jsn` verified in the package). An authorized `apk add` plus
a reboot with the new boot image is still required before anything can load —
the DSP/IPA files remain UNTESTED at runtime.

## Paths and drivers

* Wi-Fi: `ath10k/WCN3990/hw1.0/board-2.bin` + `firmware-5.bin` (plain files win
  over the distro's `.zst`; no conflict).
* MPSS: `qcom/sm8150/oneplus7/modem.mdt` (DT `firmware-name`, verified).
* WLAN DSP: `qcom/sm8150/oneplus7/wlanmdsp.mbn`, served by `tqftpserv` to the
  modem.
* ADSP/SLPI/CDSP: `<name>.mdt` + segments or `<name>.mbn`; DT `firmware-name`
  in `dts/guacamoleb/` decides.
* IPA: `qcom/sm8150/oneplus7/ipa_fws.mbn`, `qcom,gsi-loader = "self"`.
* PD maps: `*.jsn` next to the DSP images; the in-kernel `qcom_pd_mapper`
  reads them from the same directory.

## Removal / rollback

`apk del firmware-oneplus-guacamoleb` removes only the packaged files. No
partition, boot slot or NV/EFS data is touched. The generic
`linux-firmware-ath10k` `.zst` files are untouched and become active again
after removal.
