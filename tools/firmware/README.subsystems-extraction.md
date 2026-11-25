# Subsystem firmware + sensor data extraction (GM1901)

This is the README section for `tools/firmware/extract-subsystem-firmware.py`.
It extends the procedures in `tools/firmware/README.md` (which covers only the
verified Wi-Fi/modem bundle) to the DSP, IPA, PD-map and sensor data needed by
Audio, Sensors + Brightness Sensor, Modem data and Cameras.

## What it is

A stdlib-only Python 3 script that reads a **full-OTA** zip (LineageOS 24
`lineage-24.0-20261115-nightly-guacamoleb-signed.zip`, or an OxygenOS full OTA),
rebuilds the `modem`, `dsp` and `vendor` partitions, and produces two local
build artifacts:

| Output | Consumed by | Contents |
|---|---|---|
| `firmware-oneplus-guacamoleb-<today>.tar.gz` | `packaging/firmware-oneplus-guacamoleb/APKBUILD` | `qcom/sm8150/oneplus7/{adsp,slpi,cdsp}.mdt/.bNN/.mbn`, `ipa_fws.mbn`, `*.jsn` PD maps |
| `guacamoleb-sensors-<OTA date>.tar.gz` | `packaging/device-oneplus-guacamoleb/APKBUILD` | `sensors/config/*.json`, `sensors/sns_reg.conf`, `sdsp/*`, optional `registry-default/` |
| `manifest.json` | review / `manifests/firmware-subsystems.lock` | every file with sha256, size, source partition, subsystem, version string |

It **does not** rebuild the verified Wi-Fi/modem files by default: the OOS 11
modem is the booting set (the OOS12/LineageOS modem spans 160 MiB and does not
fit the 150 MiB `mpss_mem`). Merge the verified files from
`artifacts/firmware/guacamoleb-bundle` as described in the firmware README.

## Why it does not reimplement the payload reader

The repository already has the port's stdlib-only A/B extractor at
`artifacts/ksrc/tmp/github/oneplus7-postmarketos/tools/payload_extract.py`
(the same file referenced as `/root/port/tools/payload_extract.py` in
`tools/firmware/README.md` and `docs/phase2-wifi-firmware.md`). This script
invokes it (`--payload-extract PATH`, `$PORT_PAYLOAD_EXTRACT`, or the known
repository paths). `payload_extract.py` supports full-OTA `payload.bin` with
`REPLACE`/`REPLACE_BZ`/`REPLACE_XZ`/`ZERO` ops; incremental OTAs are rejected.

## Safety model

* No network at run time; no device contact.
* The OTA zip is opened read-only. Partition images are written to a temporary
  directory and removed at exit (`--keep` keeps them for inspection).
* FAT images are read by `mcopy` (mtools) or by the script's built-in
  read-only FAT16/32 parser when mtools is absent; the ext4 vendor image is
  read by `debugfs` (`dump`/`rdump`). **Nothing is mounted**, so no kernel
  filesystem driver can write to an image.
* Every partition image and every extracted file is hashed (sha256). The
  optional `--lock manifests/firmware-subsystems.lock` fails the run on a
  mismatch with any known hash.
* Outputs go only to `--out`; the package directories never receive proprietary
  binaries (the tarballs are gitignored and the packaging recipes reference them
  as local generated sources).

## Requirements

Linux container (the `pmos-build` image is fine): `python3` >= 3.8,
`mtools` (`mcopy`), `e2fsprogs` (`debugfs`), the reference
`payload_extract.py`. Nothing is installed automatically. On a Windows host the
script runs up to the DSP stage (built-in FAT parser) but `debugfs` is required
for the vendor partition (IPA + sensor configs), so the full run belongs in the
container.

## Commands

```sh
# Everything (firmware + sensors) from the LineageOS OTA
python3 tools/firmware/extract-subsystem-firmware.py \
    artifacts/lineageos/lineage-24.0-20261115/lineage-24.0-20261115-nightly-guacamoleb-signed.zip \
    --out /root/firmware/bundle \
    --manifest /root/firmware/bundle/manifest.json \
    --lock manifests/firmware-subsystems.lock

# Firmware only (DSP/IPA/PD maps), for the firmware package
python3 tools/firmware/extract-subsystem-firmware.py <ota.zip> \
    --out packaging/firmware-oneplus-guacamoleb --firmware-only

# Sensor data only, for the device package (optionally with the owner's
# read-only persist registry dump as the fallback snapshot)
python3 tools/firmware/extract-subsystem-firmware.py <ota.zip> \
    --out packaging/device-oneplus-guacamoleb --sensors-only \
    --persist-dump /path/to/read-only-persist-dump
```

Then build the packages per their READMEs (`pmbootstrap checksum/build`).
The firmware README explains merging the verified Wi-Fi/modem files and
re-packing the tarball deterministically.

## 2026-11-25 run — LineageOS 24.0 20261115, validated

First complete run against the local OTA (inside `pmos-build:2026-11-20`:

```sh
python3 tools/firmware/extract-subsystem-firmware.py <lineage.zip> \
    --out /fw/bundle --manifest /fw/bundle/manifest.json
```

produced 56 firmware files and the 83-file sensor tree in ≈3 minutes. Two bugs
were found and fixed in this script for the 12-era layout:

* `mcopy` needs the mtools image-path prefix: `::image`, not `image`
  (it failed with "image: No such file or directory"); the returned directory
  basename is now computed from the stripped path, otherwise the collected file
  list collapsed to the single `image` entry.
* The LineageOS `dsp.img` is **ext4**, while older OxygenOS `dsp.img` was FAT.
  `image_tree()` now detects the ext4 superblock magic (`0xEF53` at 0x438) and
  uses `debugfs rdump /sdsp`, falling back to FAT/mtools otherwise.

Observed results: `adsp` 15 split files (squashed 13 906 192 B,
ADSP.HT.5.0.1-00196-SM8150-1), `slpi` 22 (6 166 812 B,
SLPI.HY.2.2-00121-SM8150AZL-1), `cdsp` 10 (3 536 532 B,
CDSP.HT.2.0.1-00172-SM8150-2), `ipa_fws.mbn` 41 280 B from
`/firmware/ipa_fws.elf`, 5 PD `.jsn`, 65 sensor JSON + `sns_reg_config` +
17 `sdsp` files. Merge with the verified Wi-Fi/modem files and regenerate
`VERSIONS` with `tools/firmware/make-firmware-versions.py`.

## What it prints / how to review

For each DSP image the script prints the file count, the squashed `.mbn` size
and the `QC_IMAGE_VERSION_STRING` from the `.mdt`. Record those version strings
before installing: the SLPI build matters (REFORT observed that a
`SLPI.HY.2.2-00121` LineageOS-era image did not instantiate the LSM6DSM on the
7T Pro, while `2.2-00083` did; GM1901 is INFERRED and needs its own evidence).
The `manifest.json` is the review artifact: append its known hashes to
`manifests/firmware-subsystems.lock` when a bundle is validated.

## Failure modes

| Symptom | Cause |
|---|---|
| `payload_extract.py not found` | pass `--payload-extract` or run inside the port checkout / build container |
| `partition ... not found in payload` | incremental OTA, or wrong device OTA (codename must be `OnePlus7` / `guacamoleb`) |
| `mcopy not found` | falls back to the built-in FAT parser (fine for DSP images) |
| `debugfs missing` | vendor partition skipped: no `ipa_fws.mbn`, no sensor config; install `e2fsprogs` |
| `no sensor config JSONs found` | wrong OTA/partition, or the 2026-11-15 OTA layout changed; inspect with `debugfs -R "ls /etc/sensors" <vendor.img>` |
| `HASH MISMATCH` with `--lock` | the OTA is a different build than the lock; do not install until resolved |
