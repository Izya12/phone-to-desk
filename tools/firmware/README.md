# Wi-Fi firmware bundle for OnePlus 7 (guacamoleb) — build scripts

Reproducible procedure behind `docs/phase2-wifi-firmware.md`. Run everything in
the `pmos-build:2026-11-20` container (privileged, `pmos-data` volume) because it
needs loop mounts and the persistent OTA cache. **Proprietary firmware is never
committed to the repository**: only these scripts and the hashes in
`manifests/` are tracked; the binaries live in the private workspace directory
`artifacts/firmware/guacamoleb-bundle/`.

## 1. Fetch the official OTAs

```sh
bash tools/firmware/fetch-otas.sh /root/firmware
```

- OxygenOS 11.0.8.1 GM57AA (GM1901 India / GM1905 Global):
  `OnePlus7Oxygen_14.P.44_OTA_0440_all_2205261923_742274f6d32.zip`,
  2 583 668 604 B, MD5 `b70021de9df60bb4ad7c6c3c98b28706` (matches the XDA OTA
  index), SHA-256 `dae3bda49fefb3b16d66487e20346a305f0a3d558f548baa7235860a17c88e0e`.
- OxygenOS 12 `GM1901_11.H.40_4400_202303231752` (Android 12, GM1901 India),
  3 533 989 081 B, SHA-256
  `2fb698275741d0e9edff3c13ac28069637bffc8c42b40f262eab33cc631be3df`.
  The OnePlus CDN (`gauss-*`) only answers 206 with a client UA such as
  `okhttp/4.9.0`; a browser UA gets 403.
- The device itself runs vendor build `P.202303230244` (Android 12), whose date
  matches the H.40 build in the OOS 12 package name, so the OOS 12 files
  extracted here are the same generation as the phone's own modem partition.

## 2. Extract the `modem` partitions

```sh
bash tools/firmware/extract-bundle.sh /root/firmware
# uses the port's stdlib-only payload extractor:
#   /root/port/tools/payload_extract.py oos11.zip out11 modem
#   /root/port/tools/payload_extract.py oos12.zip out12 modem
```

Both `modem.img` files are small vfat images (171 069 440 B for OOS 11,
157 790 208 B for OOS 12). They are mounted read-only with `-o loop,ro`; the
files are copied out, nothing is written to them.

## 3. Generate `board-2.bin`

```sh
# requires a qca-swiss-army-knife checkout (ath10k-bdencoder)
cat > bdencoder.json <<'EOF'
[
	{"names": ["bus=snoc,qmi-board-id=ff"], "data": "/root/firmware/extracted/oos12/bdwlan.bin"}
]
EOF
python3 qca-swiss-army-knife/tools/scripts/ath10k/ath10k-bdencoder \
  -c bdencoder.json -o bundle/ath10k/WCN3990/hw1.0/board-2.bin
python3 qca-swiss-army-knife/tools/scripts/ath10k/ath10k-bdencoder \
  -i bundle/ath10k/WCN3990/hw1.0/board-2.bin
```

The board name comes from the driver: ath10k builds
`bus=snoc,qmi-board-id=<id>` (fallback when the QMI board id is `0xff`) — see
`ath10k_core_create_board_name()` in the pinned kernel source; the port
documents the same `bus=snoc,qmi-board-id=ff` name.

## 4. Build the bundle tree

```sh
bash tools/firmware/build-bundle.sh /root/firmware
# result:
#   bundle/ath10k/WCN3990/hw1.0/{board-2.bin,firmware-5.bin}
#   bundle/qcom/sm8150/oneplus7/{modem.mdt,modem.bNN,...,modemu*.jsn,wlanmdsp.mbn}
```

`firmware-5.bin` comes from Alpine `linux-firmware-ath10k 20261019-r0`
(WCN3990 API descriptor, 60 B). The bundle layout follows the port README and
the kernel device tree (`&remoteproc_mpss { firmware-name =
"qcom/sm8150/oneplus7/modem.mdt"; }` in the pinned
`sm8150-oneplus-common.dtsi`).

## 5. Wi-Fi diagnostic RAM image variant

```sh
bash tools/firmware/build-wifi-initramfs.sh      # inside the container
python3 tools/mk_android_bootimg.py \
  --kernel artifacts/pmos/2026-11-20/vmlinuz \
  --dtb artifacts/pmos/2026-11-20/sm8150-oneplus-guacamoleb.dtb \
  --ramdisk artifacts/pmos/2026-11-20-diag/initramfs-diag-wifi.gz \
  --cmdline "console=tty0 loglevel=7 rdinit=/init panic=10 diag=1 diag.wifi=1" \
  --out artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-wifi.img
```

The USB-only image from Phase 2 stays untouched
(`oneplus7-gm1901-test-ram.img`, sha256 `6e242a24…`); the Wi-Fi variant is a
second image for a separate, explicitly authorized test.
