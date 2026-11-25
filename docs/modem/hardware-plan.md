# Modem / cellular data — hardware validation plan (later, owner-authorized)

Status: **draft for a future hardware session. Nothing in this file has been
executed.** No device was contacted while writing it. Every step below needs the
owner's explicit authorization for that specific session, per `AGENTS.md`.

This plan follows the project's staged/gated style: no SIM first, read-only QMI
before any online state, data path last. Single variable per iteration; max two
failed hardware experiments per unresolved cause; a repeated experiment needs
new instrumentation.

Cross-references: [recon.md](recon.md) (why), `dts/drafts/modem.dtsi` (DT),
`patches/kernel/modem/` (0001 robustness, 0002 RFC mapping fix),
`docs/debian-migration/qualcomm-services.md` (userspace/ordering),
`docs/wifi/validation-plan.md` (the Wi-Fi-side gates that must stay green).

---

## 0. Gate 0 — prerequisites (all must be true before any boot)

| # | Requirement | Check |
|---|---|---|
| 0.1 | Battery **>= 60 %** read from the *kernel* nodes (`/sys/class/power_supply/qcom-battery/capacity`, `…/pm8150b-charger/status`); remember there is no `battery/` node on this kernel | fresh reading, not a cached one |
| 0.2 | Verified **slot-A rollback reference** exists and hashes match `docs/bringup-journal.md` / the validated baseline image (UFS HS-G3, BT GPIO46, Wi-Fi). Rollback = re-flash the authorized slot-A `boot_a` image; **never** a slot switch, **never** slot B | owner confirms path + sha256 |
| 0.3 | **Independent recovery channel**: Wi-Fi SSH (`ssh <user>@10.187.1.109`) *or* USB NCM (`ssh <user>@172.16.42.1`). The two channels are independent of MPSS/IPA; the USB one is the one that survives a modem/Wi-Fi failure | both tested on the *current* boot |
| 0.4 | **Test SIM provided by the owner** — identity, PIN (or PIN-disabled), APN, and whether the operator allows data on it. Do not use the primary SIM for mutation-prone phases | owner states it explicitly |
| 0.5 | Candidate image built from `dts/guacamoleb/sm8150-oneplus-guacamoleb.dts` (with `modem.dtsi`) + `patches/kernel/modem/0001` (and `0002` if the Lead accepts the RFC) + `ipa_fws.mbn` installed. Record hashes before boot (§1) | build log + sha256 |
| 0.6 | `firmware-5.bin` / `board-2.bin` / `wlanmdsp.mbn` still installed; Wi-Fi regression path unchanged; **no** DT change to Bluetooth/touch/UFS/display | `sha256sum` vs §1, `dtc` diff |
| 0.7 | Owner has a terminal open showing the exact flash/boot command, slot, image hash, battery reading and rollback path (AGENTS.md hardware rule) | owner confirms |
| 0.8 | Decision recorded: **PDC/MCFG writes are NOT permitted in this session** unless separately authorized (§5.3) | owner confirms |

---

## 1. Image and firmware inventory — record these hashes before boot

Firmware set (OBSERVED, computed offline 2026-11-25) in
`/lib/firmware/qcom/sm8150/oneplus7/`:

| File | Size | sha256 |
|---|---|---|
| `modem.mdt` | 9 260 | `a7051126a3442be520609a3d138344a4de8cc9869b4821edf95bfb89bc38be4d` |
| `modem.b00..b31` (28 files) | 75 876 135 total | per-file hashes in `firmware-oneplus-guacamole` APKBUILD (reference repo); record `sha256sum modem.b*` output |
| `modemuw.jsn` | 713 | `e75d94b61df3e86c5b3f7a976d93f726cb85f2b897a8ea80a0924b9bb9c1a3bf` |
| `modemr.jsn` | 562 | `d9fb1cfc1804923699b971d0e04d858103ec71ff528d9fd151e4725e0f354eb7` |
| `wlanmdsp.mbn` | 4 070 084 | `c3c22b29388a4ddda9ab1de991d17f953d56ec38ee170c0190ff2ecc75e7c408` |
| **`ipa_fws.mbn`** (new) | to be measured | record extracted + installed hash, and its source (LineageOS build / vendor partition sha256) |

Firmware-set digest (sorted `name size sha256`) for the pre-existing set:
`0910cd1ddc9c2bcc4669773386bb56191581d3edd28835ab38361a2a3d4ae7e5`.

Reference DT/evidence hashes (for regression comparison):
`dts/guacamoleb/base-working.dtb` = `28cef51b1d70ac48c90ec15686255d49324bbbb0449d2f1710f6047a226fd9ee`;
candidate DTB after this change = new hash to record. Stock dumps used for
recon: `stock-fdt4.txt` `1821fe1b…`, `stock-dtbo1.txt` `c33df0d3…`.

Model firmware span check (must be re-run on the actual candidate set):
`modem.mdt` loadable span must stay `0x8dc00000..0x97200000` = 157 286 400 B
(= the 150 MiB `mpss_mem`); the new `ipa_fws.mbn` must parse as a non-split
qcom MDT with loadable span <= 64 KiB (`memory@98700000`).

---

## 2. Bring-up order (each phase gated, one variable per step)

### Phase A — boot the candidate image, prove nothing regressed (no modem action)

Hypothesis: enabling the IPA node + installing `ipa_fws.mbn` does not disturb
the working stack (display/touch/UFS/BT/Wi-Fi/USB).

Commands (read-only):
```sh
dmesg | grep -Ei 'mpss|remoteproc|ipa|qrtr|q6v5|gsi|smmu|firmware'
ls -l /sys/class/remoteproc/; cat /sys/class/remoteproc/remoteproc0/state
ls /sys/class/ieee80211/ ; ip -br link
```
Pass: system boots, `remoteproc0/state=running` (started by rmtfs as today),
Wi-Fi + BT + display unchanged; IPA probe lines present, e.g.
`ipa 1e40000.ipa: IPA driver initialized` (and, once the modem is up,
`IPA driver setup completed successfully`).
Fail / stop: any boot hang, no display, no Wi-Fi, no USB recovery; IPA probe
error -> stop and compare the error with §5.2 before anything else.

### Phase B — MPSS + QRTR namespaces (no SIM)

Hypothesis: MPSS runs and QRTR/QMI is fully visible with the new DT (it already
did for Wi-Fi).

```sh
cat /sys/class/remoteproc/remoteproc0/state            # running
cat /sys/class/remoteproc/remoteproc0/firmware          # qcom/sm8150/oneplus7/modem.mdt
dmesg | grep -Ei 'modem|mpss' | tail -40                # no 'crash detected' / 'fatal error'
qrtr-lookup 2>/dev/null | head -40                      # if the tool exists; else:
python3 - <<'PY'   # OR: raw QRTR name-service dump via a small qrtr client, or
PY
ls /sys/bus/auxiliary/devices/ | grep pd-mapper         # qcom_common.pd-mapper.0
systemctl status rmtfs tqftpserv --no-pager             # or OpenRC equivalents
```
Pass: rproc running >= 120 s; no `fatal error`/`crash detected`; pd-mapper aux
device bound; QRTR services from the modem visible (at minimum the IPA service
0x31/1 and the usual DMS/NAS/UIM/WDS set once MPSS is up).
Stop: MPSS crash -> capture dmesg + `rmtfs` journal, reboot, evidence review
(anti-loop: this is failure #1; do not retry without new instrumentation).

### Phase C — IPA data path and modem detection (no SIM)

Hypothesis: with `qcom,gsi-loader="self"` + `ipa_fws.mbn`, the IPA/modem QMI
handshake completes and `rmnet_ipa0` exists; ModemManager can therefore open
the modem (no net-port refusal).

```sh
dmesg | grep -E 'ipa [0-9a-f]+\.ipa'                   # expect: initialized / setup completed
ip -br link | grep -i rmnet                            # rmnet_ipa0
ls /sys/bus/platform/drivers/ipa/
modprobe -q modemmanager 2>/dev/null || systemctl start ModemManager
sleep 5; mmcli -L; mmcli -m any --output-keyvalue 2>/dev/null | head -40
```
Pass: `IPA driver setup completed successfully`; `rmnet_ipa0` present; `mmcli -L`
shows a `qcom-soc` modem with ports `qrtr0` and `rmnet_ipa0`, IMEI + MPSS
revision readable; state `failed: sim-missing` (no SIM is expected).
Fail variants:
- `Direct firmware load for qcom/sm8150/oneplus7/ipa_fws.mbn failed` -> firmware
  missing/renamed; fix, no DT change.
- `ipa ...: probe with driver ipa failed with error -N` /
  `no IOMMU domain found` -> try SID alternative per `recon.md` §4.1 (one
  variable), then stop.
- `IPA driver initialized` but no `setup completed`/no `rmnet_ipa0` -> capture
  dmesg; IPA QMI handshake not completing is the next investigation (modem
  firmware/IPA service), stop.
- ModemManager still says "Failed to find a net port" -> IPA netdev missing;
  do not proceed to SIM.

### Phase D — SIM detection, read-only first (owner's test SIM)

Hypothesis: the modem sees the card and UIM services work; no writes needed.

Insert the test SIM **after** the phone is up and MPSS running (hot-plug may
need a modem restart; if so, a controlled reboot is a new experiment).
Read-only probes only:

```sh
mmcli -L
qmicli -d qrtr://0 --uim-get-card-status                 # both slots, ICCID/IMSI presence
qmicli -d qrtr://0 --uim-get-sim-state
qmicli -d qrtr://0 --dms-get-ids                          # IMEI/MEID read only
qmicli -d qrtr://0 --dms-get-operating-mode
qmicli -d qrtr://0 --nas-get-serving-system
qmicli -d qrtr://0 --pdc-get-selected-config              # READ ONLY (no load/select/activate)
```
Pass: card detected in the expected slot; UIM state readable; IMSI/ICCID
presence consistent; no modem restart.
Stop immediately if: modem restarts, `crash detected`, UIM reports repeated
PIN retries, PDC reports unusual state and something starts writing.

### Phase E — registration and packet data (only after D passes and §5.3 decision)

This is the first phase that can move state. Owner decision needed on PDC/MCFG:
- If `--pdc-get-selected-config` shows an active/selected config, proceed with
  ModemManager registration and APN.
- If it is `NotProvisioned`, **stop**: provisioning a PDC/MCFG profile is a
  persistent modem-EFS write (hotdog's evidence shows the modem restarts when
  DMS is set online before the MCFG selection exists). That needs its own
  authorized step, a matching MCFG catalog (OOS11 `modem_pr/mcfg` tree) and a
  before/after state record.

Commands for the data path (once authorized):
```sh
mmcli -m any --set-power-state-on          # replaces a manual DMS online
# wait for registration:
qmicli -d qrtr://0 --nas-get-serving-system   # 'registered'/'roaming', access tech
mmcli -m any --simple-connect="apn=<owner APN>,ip-type=ipv4"
ip -br addr; ip route; ip -6 route; cat /etc/resolv.conf
```
Interface-bound / DNS-over-cellular test (must not accidentally pass via Wi-Fi):
```sh
# route/DNS must point at the wwan/rmnet interface, not wlan0:
ip route get 1.1.1.1
# explicit bind to the cellular interface address:
curl -4 --interface <wwan-ifname> --max-time 20 -sv https://1.1.1.1/ -o /dev/null
# DNS specifically through the bearer:
getent ahostsv4 example.com
```
Pass: registration state registered; bearer active; `ip route get` uses the
cellular interface (disable Wi-Fi only per the staged procedure, not by pulling
the only SSH channel: use USB NCM for SSH while Wi-Fi is down); HTTPS succeeds
over the bound interface with DNS resolved via the bearer.
Only after the Wi-Fi-independence check: bring Wi-Fi back, confirm SSH on
10.187.1.109 works and `ip route` prefers the expected default (metric policy).

---

## 3. Acceptance criteria (all observable, in order)

1. Boot with candidate image; Wi-Fi/BT/display/USB unchanged; `remoteproc0`
   running; no `crash detected`/`fatal error` in the first 120 s.
2. `IPA driver setup completed successfully`; `rmnet_ipa0` exists.
3. `mmcli -L` shows the `qcom-soc` modem with `qrtr0` + `rmnet_ipa0`, IMEI and
   MPSS revision readable; no net-port error.
4. With the test SIM: UIM card status readable read-only (no PIN retries
   consumed); NAS serving-system query answers.
5. Registration succeeds at least once (state `registered`), and a bearer can
   be established with the owner-supplied APN.
6. Interface-bound DNS + HTTPS over cellular succeeds with Wi-Fi **not** used
   for that traffic (USB NCM SSH as the independent channel during the check).
7. After the test: Wi-Fi reconnects, BT HID still works, no MPSS crash, no
   reboot occurred, `systemctl --failed` unchanged; final dmesg captured.

Anything less is a partial result, not a pass. Do not mark the roadmap Modem
row validated without 5–7.

---

## 4. Evidence capture (before, during, after)

```sh
mkdir -p /var/lib/modem-test/$(date -u +%Y%m%dT%H%M%SZ)   # or host-side dir
dmesg > dmesg-after-boot.txt
cat /proc/cmdline; uname -a; sha256sum /sys/firmware/fdt 2>/dev/null
ls -l /sys/class/remoteproc/*/firmware /sys/class/remoteproc/*/state
ip -br link; ip -br addr; ip route
systemctl status rmtfs tqftpserv ModemManager --no-pager
qrtr-lookup 2>/dev/null || true
mmcli -L; mmcli -m any --output-keyvalue 2>/dev/null
```
Copy to the host under `artifacts/modem/<timestamp>/` with a sha256 manifest
and link from `docs/bringup-journal.md`. Keep raw logs private where they
contain identity data (IMEI/ICCID/IMSI are personal data — do not commit).

---

## 5. Stop conditions, hazards, rollback

### 5.1 Hard stop conditions (stop the session, do not retry)
- MPSS `crash detected` / `fatal error` (this is the Wi-Fi host; see recon §8.3).
- Any hint of NV/EFS writing: rmtfs without `-r`, rmtfs partition errors,
  `--pdc-load-config`/`--pdc-set-*`/DMS-online unexpectedly issued.
- Battery below 60 %, charger unstable, or temperature spikes.
- No USB NCM and no Wi-Fi SSH available (recovery channel lost).
- Anything that looks like a partition write or a slot change — hard stop.

### 5.2 Failure triage (read before retrying)
| Symptom | First check | Next |
|---|---|---|
| `ipa ...: Direct firmware load ... failed` | file name/path, `ipa_fws.mbn` merged correctly | install file; no DT change |
| `ipa ...: probe ... failed` / IOMMU errors | `dmesg | grep -Ei 'smmu|ipa'`; SIDs in DT | try SID 0x520/0x522 (one variable) |
| `IPA driver initialized` but no rmnet | IPA QMI handshake, modem events | capture; likely firmware mapping/IPA service issue; stop |
| ModemManager "no net port" | `ip link` for rmnet_ipa0 | back to IPA phase |
| Modem restarts on SIM/online | PDC/MCFG state | §5.3; stop |
| `mmcli` sees nothing | `qrtr-lookup`, pd-mapper aux binding, rmtfs journal | QRTR/userspace phase |

Anti-loop policy: maximum **2** failed hardware experiments per unresolved
root cause; a third attempt requires a new instrumentation/evidence step.

### 5.3 Persistent-state changes (require separate explicit authorization)
- Any PDC `Load/Set Selected/Activate/Deactivate` (modem EFS write).
- Any `--dms-set-operating-mode=online` before PDC state is understood.
- Any rmtfs run without `-r`, or any write to `modemst1/2`, `fsg`, `fsc`,
  `persist`, `modem_a/modem_b` (slot-B partitions are untouchable, `AGENTS.md`).
- A matching OOS11 `modem_pr/mcfg` catalog would first be extracted from the
  OOS11 `modem` FAT image (`image/modem_pr/mcfg/configs/mcfg_sw/`) and hashed;
  even installing it does not mutate PDC — loading/selecting does.

### 5.4 Rollback
1. Stop ModemManager first (`systemctl stop ModemManager`), then stop the modem
   the supported way (`systemctl stop rmtfs` / `rc-service rmtfs stop`) so the
   modem is not killed under a live IPA/WLAN PD.
2. If the session needs to end: `sync`, then `reboot` **only with owner
   authorization**; if the boot does not come back, re-flash the authorized
   slot-A reference image (`boot_a`), never a slot switch.
3. Disable the modem stack in the candidate image (do not remove the validated
   Wi-Fi prerequisites): keep MPSS/rmtfs/tqftpserv exactly as before; the only
   new pieces are the IPA DT node + `ipa_fws.mbn` + patch 0001/0002.
4. Record final state: dmesg, rproc state, Wi-Fi/BT checks, image hashes.

---

## 6. Post-session follow-ups (not this plan)

- Decide PDC/MCFG strategy if the modem is `NotProvisioned` (catalog extraction,
  gated pre-online owner, or ModemManager after readiness) — hotdog's approach is
  a reference, not a drop-in.
- Throughput/latency and thermal soak (no mainline QMI-TMD modem throttling).
- SMS/voice (separate acceptance criteria; audio path dependency for calls).
- Suspend/resume with IPA (hotdog noted an IPA `no_system_suspend` concern).
