# WCN3990 board data (`board-2.bin`) for OnePlus 7 (guacamoleb) — what it is, what this unit needs, where it goes, and how it fails

Companion to `firmware-audit.md` (hash verification, decoders, provenance). All line numbers
below are from the running kernel's own tree, `v7.0.0-sm8150`, proven byte-identical for the
files under `artifacts/ksrc/v7.0.0/` (`artifacts/wifi/firmware-audit/ksrc-identity.txt`), for the
fetched headers (`headers-identity.txt`), and for the DTS files in
`artifacts/ksrc/linux-8e126db/arch/arm64/boot/dts/qcom/`.
Labels: OBSERVED / UPSTREAM / INFERRED / UNVERIFIED / UNTESTED as defined there.

---

## 0. Short answers

| Question | Answer |
|---|---|
| What board data does this unit need? | The WCN3990 BDF (board data file) for the OnePlus 7 RF board, extracted from an OxygenOS modem image (`bdwlan.bin`). The bundle carries it as a 26 396-byte `board-2.bin` wrapper around the 26 328-byte BDF; BDF SHA-256 `e90f6d6bc5ae5df2242a477a2a57c78294c71f760bbfc93234971a161e92ef62` (OBSERVED). |
| What board *name* does the driver look for? | `bus=snoc,qmi-board-id=ff` as the third and last fallback, when the WLFW `wlfw_cap` response carries no usable board id (UPSTREAM `qmi.c:616-619`, `core.c:1589-1592,1649-1657`). |
| Is `qmi-board-id=ff` correct? | It is the only identifier the bundle exposes and the only one the driver is guaranteed to try regardless of chip id, **but it only matches if the modem reports board_id = 0xff (or no board_info)**. The actual reported id on this unit is UNVERIFIED (the WLFW service has not been observed yet). |
| Where does the file go? | `/lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin`, plus `firmware-5.bin` in the same directory. Observed installed and correctly hashed on the device. |
| Is Wi-Fi working? | No — and **not** because of the board data. The board-data selection stage has never been reached: the modem's WLAN protection domain is never created because its prerequisites (`rmtfs` EFS service and `qcom_pd_mapper`) are missing, so no WLFW QMI service exists and `ath10k` never asks for `board-2.bin` (`docs/wifi/mpss-root-cause.md:51-56` classifies stages D–G as FAIL / NEVER REACHED; `docs/wifi/current-state.md:44-59`). |
| Was calibration/regulatory data modified? | **No.** The BDF is bit-identical to the OEM input; nothing was generated, edited or synthesized (OBSERVED: SHA-256 equality with the manifest's input hash). |

---

## 1. What the WCN3990 needs at runtime (UPSTREAM view)

The WCN3990 is a "non-BMI" ath10k chip: the host driver does **not** upload firmware itself.
On this platform:

1. The modem (MPSS) firmware is authenticated and started by the `qcom,sm8150-mpss-pas`
   remoteproc — `firmware-name = "qcom/sm8150/oneplus7/modem.mdt"`
   (`sm8150-oneplus-common.dtsi:450-453`), booting out of `mpss_mem` at `0x8dc00000`
   (`sm8150-oneplus-common.dtsi:78-80`).
2. `tqftpserv` serves `wlanmdsp.mbn` to the modem by TFTP; the modem loads the WLAN DSP firmware
   into the WCN3990 and exposes the Qualcomm **WLFW** QMI service. (Device-context fact,
   established separately: `tqftpserv` is running and the bundle file is installed —
   `docs/wifi/current-state.md:41,47`; not re-derived in this audit.)
3. `ath10k_snoc` registers a WLFW QMI client (`qmi.c:1104-1115`). When the WLFW service appears,
   it sends `CAP` (capabilities) and gets chip/board ids (`qmi.c:572-651`), then asks the driver
   core to fetch the board file (`qmi.c:855-871`).
4. The host parses `board-2.bin`, selects the BDF for its board name and **downloads the BDF to
   the modem's WLFW service over QMI** (`wlfw_bdf_download`, `qmi.c:238-313`). The BDF is not
   written to flash: it is transferred at every boot, in chunks of
   `QMI_WLFW_MAX_DATA_SIZE_V01`, with an end-of-transfer CRC check performed by the firmware
   (`qmi.c:294-307`).
5. Only after that does WLFW bring up `wlan0`.

So "board data" is the per-board RF/antenna configuration blob; the host never writes it to a
partition and nothing in this audit touches NV/calibration/regulatory storage.

---

## 2. Where the file goes and which code path finds it

Filename and directory are fixed by the driver:

| Item | Value | Source |
|---|---|---|
| firmware root | `/lib/firmware` (also searched: `/lib/firmware/updates/<UTS_RELEASE>`, `/lib/firmware/updates`, `/lib/firmware/<UTS_RELEASE>`) | firmware loader `drivers/base/firmware_loader/main.c:471-477` |
| directory | `ath10k/WCN3990/hw1.0` | `ATH10K_FW_DIR "ath10k"` `hw.h:22` + `WCN3990_HW_1_0_FW_DIR ATH10K_FW_DIR "/WCN3990/hw1.0"` `hw.h:125`, assigned in `qmi.c:864` |
| board file | `board-2.bin` | `ATH10K_BOARD_API2_FILE` `hw.h:153`, used at `core.c:1667-1671` |
| companion file | `firmware-5.bin` (60 B API descriptor) | `core.c:2186-2223`, valid (see `firmware-audit.md` §3) |
| optional sub-directory | if the *Wi-Fi* DT node had a `firmware-name` property, the driver would first try `…/hw1.0/<firmware-name>/board-2.bin` and fall back to the plain path | `snoc.c:1361`, `core.c:949-957` |

For this unit the OnePlus DTS does **not** set `firmware-name` on the Wi-Fi node
(`sm8150-oneplus-common.dtsi:543-545` only sets `status = "okay"`), so the plain path is used.
The only `firmware-name` in the OnePlus DTS is on the MPSS remoteproc node
(`sm8150-oneplus-common.dtsi:452`), which is unrelated to the Wi-Fi firmware lookup. OBSERVED:
the device has `/lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin` with SHA-256 `fd003f19…`
(`artifacts/wifi/20261121-151417/audit-10-state.txt:248,271`).

Compressed fallback: this kernel has `CONFIG_FW_LOADER_COMPRESS_ZSTD=y` and the loader tries the
plain filename first and only then `<name>.zst` (`main.c:873-887`). The device also carries the
stock Alpine `board-2.bin.zst` (SHA-256 `9e101aa1…`, which is the generic upstream
linux-firmware file). Because the plain custom `board-2.bin` exists, **the custom one wins**;
the generic `.zst` is used only if the plain file is removed. (The generic file would still
fetch successfully — it contains an `ff` entry — but with a generic BDF, not the OnePlus one.)

---

## 3. How the driver chooses the board name (exact code path)

All UPSTREAM, exact kernel:

1. **Fetch QMI ids.** `ath10k_qmi_cap_send_sync_msg()` reads the WLFW `wlfw_cap` response:
   - `chip_info_valid` → `qmi->chip_info.chip_id`, else `chip_id = 0xFF` (`qmi.c:609-614`);
   - `board_info_valid` → `qmi->board_info.board_id`, **else `board_id = 0xFF`**
     (`qmi.c:616-619`);
   - logs `qmi chip_id 0x%x chip_family 0x%x board_id 0x%x soc_id 0x%x` (`qmi.c:635-637`).
2. **Mark the QMI id path valid** before board fetch:
   `ar->id.qmi_ids_valid = true; ar->id.qmi_board_id = …; ar->id.qmi_chip_id = …`
   (`qmi.c:860-863`). The BMI/OTP path (`bmi-chip-id=` names, `core.c:1572-1579`) is therefore
   not used on WCN3990, and `ath10k_core_get_board_id_from_otp()` is skipped because the
   `NON_BMI` feature bit is set (`core.c:2171-2177,3417-3450`; bit present in `firmware-5.bin`).
3. **Build names.** `ath10k_core_create_board_name()` (`core.c:1561-1605`); the bus token is
   `"snoc"` (`ath10k_bus_str()`, `core.h:95-107`):
   - `bdf_ext` (DT `qcom,calibration-variant` or SMBIOS) is empty here → no `,variant=`
     suffix (`core.c:1568-1570`; no such DT property in any SM8150 OnePlus DTS, SMBIOS absent
     on arm64).
   - QMI path with `with_chip_id=true` → `bus=snoc,qmi-board-id=%x,qmi-chip-id=%x`
     (`core.c:1581-1588`);
   - fallback 1 (`with_variant=false, with_chip_id=true`) → the **same string**
     (`core.c:1589-1592`);
   - fallback 2 (`with_variant=false, with_chip_id=false`) → `bus=snoc,qmi-board-id=%x`
     (`core.c:1589-1592`, `core.c:1649-1657`).
4. **Search `board-2.bin`.** `ath10k_core_fetch_board_data_api_n()` reads the file
   (`core.c:1486-1502`), checks magic `QCA-ATH10K-BOARD` (`core.c:1507-1520`), then attempts
   the primary name and both fallbacks in order (`core.c:1534-1542`). Each attempt walks the
   top-level `ATH10K_BD_IE_BOARD` IEs and inside them the `ATH10K_BD_IE_BOARD_NAME`
   (exact length + `memcmp`, `core.c:1368-1384`) then `ATH10K_BD_IE_BOARD_DATA`
   (`core.c:1385-1407`).
5. **Download BDF over QMI** (`qmi.c:238-313`, called from `qmi.c:915-923`).

For this bundle the only stored name is `bus=snoc,qmi-board-id=ff` (OBSERVED, §2 of
`firmware-audit.md`). So the practical behaviour is:

- If WLFW says `board_info_valid = 0` (the expected case for WCN3990; INFERRED from the driver's
  own fallback design and from the generic upstream file) → `board_id = 0xFF` → attempt 3
  matches → BDF downloaded.
- If WLFW returns a concrete `board_id` ≠ `0xFF` → attempts 1–3 all use that id, the only stored
  name does not match, and the fetch fails (§5).
- The `qmi-chip-id` value is irrelevant for the match, because the bundle stores no chip-id
  names; but its value still appears in the first two attempted strings.

Why `ff` is the right fallback (UPSTREAM + INFERRED):
- it is the driver's own defined fallback value when the firmware reports nothing
  (`qmi.c:616-619`);
- the generic upstream linux-firmware `board-2.bin` for WCN3990 itself includes a
  `bus=snoc,qmi-board-id=ff` entry (OBSERVED in the Alpine package, entry #2 of 36,
  `alpine-board2-names.txt`), showing that `ff` is the conventional no-board-id name;
- the postmarketOS firmware package for the sibling OnePlus 7 Pro generates its `board-2.bin`
  with exactly this single name (`repo-board2-decode.txt`), i.e. the project's existing
  convention for this device family is `ff` + the OEM BDF.
- It is the only option that works for *any* chip id without knowing that id in advance.

The one thing that cannot be established offline is the actual `board_id` this unit's modem
reports — see §6.

---

## 4. What BDF is in the bundle (OBSERVED)

| Property | Value |
|---|---|
| wrapper | `board-2.bin`, 26 396 B, SHA-256 `fd003f19cad4c70d20021d9af23091acfa39b747c1b21c992f33326a2c35d28f` |
| magic/format | `QCA-ATH10K-BOARD` + `0x6d` padding + one `ATH10K_BD_IE_BOARD` with `BOARD_NAME`= `bus=snoc,qmi-board-id=ff` and `BOARD_DATA` |
| BDF size | 26 328 B |
| BDF SHA-256 | `e90f6d6bc5ae5df2242a477a2a57c78294c71f760bbfc93234971a161e92ef62` |
| BDF MD5 / bdencoder CRC-32 | `e83fe8a281790048e206f2ec14752fc8` / `7cc9b0d7` (these are the values in `board-2.info`) |
| declared origin (INFERRED) | `bdwlan.bin` from the OxygenOS 12 GM1901 package; the wrapper's BDF hash equals the manifest's input hash exactly, so no bytes were altered |
| installed on device? | Yes, and hash-identical (`audit-10-state.txt:248,271`) |

The BDF is the OEM board/antenna configuration for the OnePlus 7 (SM8150 + WCN3990). It is a
model-level board file, not a per-unit calibration blob invented or edited by this project.

---

## 5. What happens on mismatch (exact driver error path)

All messages are `ath10k_err`/`ath10k_warn`/`ath10k_dbg`, UPSTREAM with exact lines:

| # | Situation | Message (verbatim) | Location |
|---:|---|---|---|
| 1 | file shorter than magic | `failed to find magic value in %s/%s, file too short: %zu` | `core.c:1510-1511` |
| 2 | wrong magic | `found invalid board magic` | `core.c:1517` |
| 3 | file too small after magic alignment | `failed: %s/%s too small to contain board data, len: %zu` | `core.c:1525-1526` |
| 4 | corrupted inner IE lengths | `invalid ATH10K_BD_IE_BOARD length: %zu < %zu` | `core.c:1362-1363` |
| 5 | corrupted outer IE length | `invalid length for board ie_id %d ie_len %zu len %zu` | `core.c:1446-1447` |
| 6 | unknown top-level board IE id | `unknown ATH10K_BD_IE_BOARD found: %d` (warning only) | `core.c:1409-1410` |
| 7 | **name not found** (our mismatch case) | `failed to fetch board data for %s from %s/%s` (return `-ENODATA`) | `core.c:1544-1548` |
| 8 | board-2 and board.bin both unusable | `failed to fetch board-2.bin or board.bin from %s` | `core.c:1675-1682` |
| 9 | QMI BDF transfer rejected by firmware | `failed to download board data file: %d` | `qmi.c:303-304` |

Consequences of a name mismatch (`-ENODATA`):

1. `ath10k_core_fetch_board_file()` falls back to board API 1 (`board.bin`, `core.c:1675-1677`).
   **No `board.bin` is present in the bundle or on the device**, so this also fails and the error
   at row 8 is logged.
2. `ath10k_qmi_fetch_board_file()` returns the error to `ath10k_qmi_event_msa_ready()`, which
   simply `goto out` and returns (`qmi.c:915-926`). There is **no further retry**: the BDF is not
   downloaded, the calibration report is not requested, `wlan0` never appears, and the driver
   stays bound to `18800000.wifi` (the earlier probe already succeeded).
3. On the next modem/WLFW restart the same sequence repeats. This is a hard, deterministic
   failure mode — it does not corrupt anything, but it also does not self-heal.

Tolerance worth knowing: at the end of a BDF transfer the firmware performs a CRC check and may
answer `QMI_ERR_MALFORMED_MSG_V01`; the driver explicitly treats that particular result as
non-fatal (`qmi.c:294-307`). So a "CRC failure" warning is not necessarily fatal for WCN3990,
but a wrong name never reaches that point at all.

Also relevant if you touch the file: the Wi-Fi node's `compatible` string must stay
`qcom,wcn3990-wifi` (`sm8150.dtsi:4739-4740`) and `status = "okay"`
(`sm8150-oneplus-common.dtsi:543-545`); the DT `memory-region = <&wlan_mem>`
(`sm8150.dtsi:4743`) covers the MSA region the driver asks WLFW for (`qmi.c:123-190`).

---

## 6. How to prove it on the device (UNTESTED procedure, read-only except debug_mask)

This was **not** executed in this audit (offline task, no device access). For the owner, once the
modem/WLFW path exists, the decisive evidence is a single dmesg line plus the boot log ordering:

1. Enable ath10k boot/QMI/SNOC debug output (runtime module parameter, no reboot; the parameter
   lives on the `ath10k_core` module, `core.c:48`; bit values from `debug.h:20,35,36`:
   BOOT=`0x20`, SNOC=`0x100000`, QMI=`0x200000`):
   `echo 0x300020 > /sys/module/ath10k_core/parameters/debug_mask`
2. Trigger a Wi-Fi probe/reprobe (e.g. reload `ath10k_snoc`, or reboot) while the modem is up.
3. Expected success sequence:
   - `qmi chip_id 0x... chip_family 0x... board_id 0x... soc_id 0x...` — **record the
     `board_id` here; this is the UNVERIFIED value** (`qmi.c:635-637`);
   - `boot using board name 'bus=snoc,qmi-board-id=ff'` (`core.c:1602`);
   - `boot found match for name 'bus=snoc,qmi-board-id=ff'` (`core.c:1381-1383`);
   - `using board api 2` (`core.c:1685`), and no `failed to fetch board data …` line;
   - no `failed to download board data file:` (`qmi.c:303`).
4. Expected failure signature: `failed to fetch board data for
   bus=snoc,qmi-board-id=<id>,qmi-chip-id=<chip> from ath10k/WCN3990/hw1.0/board-2.bin`
   followed by `failed to fetch board-2.bin or board.bin from ath10k/WCN3990/hw1.0`
   (`core.c:1544-1548`, `core.c:1679-1680`). If that happens, the fix is data, not DT: generate
   a `board-2.bin` whose single board name is `bus=snoc,qmi-board-id=<reported id>` wrapping the
   same BDF (a one-line change with ath10k-bdencoder), unmodified BDF.
5. Sanity check of the installed file before any of this:
   `sha256sum /lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin` must be
   `fd003f19cad4c70d20021d9af23091acfa39b747c1b21c992f33326a2c35d28f`.

Do **not** "fix" a mismatch by editing the BDF, and do not add `qcom,calibration-variant` to the
DTS: neither changes the QMI board id, and both would only obscure the evidence.

---

## 7. Explicitly NOT done (scope guard)

- No write of any kind to the phone or to any partition; this audit is host-side only. No
  `ssh`, `adb`, `fastboot`, no flash, no reboot.
- No calibration data creation, editing, extraction to NV, or "regulatory" patching. The BDF is
  the OEM blob, byte-for-byte (`e90f6d6b…`); no per-unit calibration values were generated or
  copied.
- No modification of the driver, DT, `board-2.bin` wrapper, `firmware-5.bin`, `modem.mdt` or any
  segment, and no attempt to work around PAS authentication.
- No claim that Wi-Fi works. The board data is installed and structurally correct, but it has
  never been consumed: the modem/WLFW QMI service is absent, so `ath10k` is still waiting at the
  QMI lookup stage (`docs/wifi/current-state.md:44-59`).
- No conclusion about the unit's real `qmi-board-id`/`qmi-chip-id`; that fact is UNVERIFIED and
  is the main open item (§6).

## 8. Open items

1. OBSERVE `qmi chip_id … board_id …` once WLFW appears. If `board_id != 0xff`, regenerate
   `board-2.bin` with that name around the same BDF (no other change).
2. Keep the OOS12-era `wlanmdsp.mbn` (`WLAN.HL.3.0.c8`): it matches the working reference-port
   recipe; the OOS11 `WLAN.HL.3.2.0` WLAN DSP is documented as failing on mainline ath10k, so a
   "same-package" swap is the wrong move. Whether this OOS11 modem build accepts the OOS12 WLAN
   DSP remains UNTESTED (`firmware-audit.md` §5, `docs/wifi/reference-ports.md:336-342`,
   `docs/wifi/mpss-root-cause.md:138`).
3. Keep the plain `/lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin` present (the custom BDF); if
   it is removed the loader falls back to the generic Alpine `.zst` entry, which would also
   fetch but with a generic board configuration.
