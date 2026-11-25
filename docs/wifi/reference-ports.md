# Wi-Fi bring-up recipe from the community OnePlus 7 / 7 Pro ports (reference evidence)

Scope: extract the exact, proven Wi-Fi bring-up recipe for **SM8150 + WCN3990** from the two
community postmarketOS ports, as reference evidence for our **OnePlus 7 GM1901 (guacamoleb)**.
The ports target the OnePlus 7 Pro (`guacamole`) and the OnePlus 7 (`guacamoleb`, GM1903).
Nothing in this document is claimed for our unit unless labelled `OBSERVED (unit)`; every
statement about the ports is anchored to a file path and line range.

Labels used: **OBSERVED** (read directly in the cited file / unit evidence), **UPSTREAM** (the
port's own documentation claim, no log attached), **INFERRED** (derived, basis stated),
**UNVERIFIED** (not checked), **FAILED** (documented failure).

## 0. Sources and pinning

Path shorthands used below: `G7:patches/0004-...patch` is
`G7:patches/0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch`; `G7:patches/0006-...patch` is
`G7:patches/0006-power-supply-qcom-smbx-smb5-limits-and-aicl.patch`. A citation of the form
`RP:docs/PLAN.md:149` means file `docs/PLAN.md`, line 149, inside the RP tree at the pinned
commit; the full repository-relative path is given at first use of every file.

Repository shorthands used below:

| Tag | Repository | Pinned revision | Date | Local copy |
| --- | --- | --- | --- | --- |
| **RP** | `https://github.com/TheDankMan94/oneplus7pro-postmarketos` (OnePlus 7 Pro, guacamole) | `621a307d16a7a20987b31bf2e70273df23019635` | 2026-11-07 | `artifacts/ksrc/tmp/github/oneplus7pro-postmarketos/` |
| **G7** | `https://github.com/regueiroangel/oneplus7-postmarketos` (OnePlus 7, guacamoleb) | `ca85c2a02549be25db542186e1cb4ee3bd7a12d7` | 2026-11-08 | `artifacts/ksrc/tmp/github/oneplus7-postmarketos/` |
| **FW** | `https://github.com/M1DNYT3/firmware-oneplus-guacamole` (firmware files only) | branch `master`, last push 2026-07-04 | — | tree listing only; two 26 KiB board files downloaded and hashed |

* Both local clones are **byte-identical in commit** to GitHub HEAD (`git log -1` matches the
  GitHub API commit above) — no drift, nothing about these repos is stale [OBSERVED].
* Raw fetch notes, downloaded package/source snippets and hashes:
  `artifacts/wifi/reference-ports/` (see `sources.md` there).
* The postmarketOS GitLab (`gitlab.postmarketos.org`) is behind an interactive anti-bot
  challenge; pmaports package contents (`soc-qcom`, userspace `pd-mapper`) could **not** be
  fetched [UNVERIFIED]. Alpine aports *was* fetched from its GitHub mirror.

## 1. What the ports claim, and what is actually implemented

* **RP**: WCN3990 station connects on 2.4 and 5 GHz (DHCP + internet), "OxygenOS 12-era WLAN
  firmware + kernel patch `0009`", verified 2026-10-11; modem `remoteproc0` reaches `running`;
  `rmtfs` and `tqftpserv` active; in-kernel pd-mapper replaces the userspace one
  [UPSTREAM: `RP:README.md:52`, `RP:docs/PLAN.md:149-159`].
* **RP key sentence**: *"the OxygenOS 10/11 WLAN firmware (`WLAN.HL.3.2.0`) rejects station vdev
  start under mainline ath10k"* [UPSTREAM: `RP:docs/PLAN.md:153`, `RP:README.md:107`, and the
  matching retest FAILED entry in `RP:README.md:107`].
* **G7**: *"Wi-Fi (ath10k_snoc, WCN3998), 2.4 and 5 GHz — Working (see firmware notes)"*
  [UPSTREAM: `G7:README.md:13`; "WCN3998" is a typo for WCN3990]. G7 runs **pmOS 7.0**
  (`linux-postmarketos-qcom-sm8150` 7.0) and carries **no ath10k patch at all** — its only
  patches are the board DTS and the SMB5 charger fix [OBSERVED: `G7:README.md:3-4`,
  `G7:patches/0004-arm64-dts-qcom-add-oneplus-guacamoleb.patch`,
  `G7:patches/0006-power-supply-qcom-smbx-smb5-limits-and-aicl.patch`].
* **G7 is not a complete recipe**: its device package ships only `deviceinfo`
  (`G7:patches/device-oneplus-guacamoleb/APKBUILD:20`), has **no** init script, no post-install
  `rc-update`, and the README documents firmware placement but **not** service enablement
  [OBSERVED]. **RP is the authoritative recipe**; G7 is independent confirmation that the same
  firmware set works on kernel 7.0 without the ath10k quiet-mode patch.

## 2. The proven chain (as implemented by RP)

```
boot
 1. qcom_q6v5_pas probes "qcom,sm8150-mpss-pas"; DT firmware-name = qcom/sm8150/oneplus7/modem.mdt
    (mpss_resource_init.auto_boot = false  ->  nothing starts the modem automatically)
 2. rmtfs starts (stock Alpine unit: -s -P -r).  -s = "sync with the mss rproc": rmtfs opens
    /sys/class/remoteproc/*/state for the rproc whose modalias contains "-mpss-pas"; after its
    storage init and service publish it writes "start". rmtfs-mem = 0xf2901000/0x200000
    (qcom,rmtfs-mem).
 3. Starting any qcom_q6v5_pas rproc registers an auxiliary "qcom_common.pd-mapper" child; udev
    loads qcom_pd_mapper.ko (CONFIG_QCOM_PD_MAPPER=m) on its modalias
    auxiliary:qcom_common.pd-mapper. That module IS the SERVREG/TMS locator server:
    domain tms/servreg, sm8150 domains include mpss_wlan_pd = "msm/modem/wlan_pd", instance 180,
    services "kernel/elf_loader" and "wlan/fw".  (No .jsn file and no userspace pd-mapper needed.)
 4. guacamole-mpss.initd (OpenRC, "need rmtfs", "after pd-mapper tqftpserv") re-writes "start"
    to /sys/class/remoteproc/remoteproc0/state and waits up to 30 s for state=running; fails on
    state=crashed. This is the retry for the rmtfs start race (see section 6.6).
 5. tqftpserv (QRTR/TFTP file server) is already running (boot runlevel).
 6. Modem boots the WLAN process domain; its TFTP client asks for files through tqftpserv, which
    resolves them next to the modem firmware (see 5.4).
 7. WLFW QMI service appears; ath10k_snoc (already bound to 18800000.wifi, waiting) fetches
    ath10k/WCN3990/hw1.0/firmware-5.bin + board-2.bin from /lib/firmware and creates wlan0.
 8. udev grants wakeup (90-ath10k-wowlan.rules) and sets the factory MAC (guacamole-wlanmac);
    NetworkManager manages wlan0; the 10-wifi-wowlan dispatcher arms WoWLAN via `nmcli device
    reapply`.
 9. Reboots with the modem/WLAN running stay clean because &scm has qcom,dload-mode (TCSR).
```

## 3. Wi-Fi-relevant pieces, per port

| Item | RP — OnePlus 7 Pro (guacamole) | G7 — OnePlus 7 (guacamoleb, GM1903) |
| --- | --- | --- |
| Kernel package | `device/testing/linux-postmarketos-qcom-sm8150`: `pkgver=6.17.0`, `pkgrel=27`, tree `gitlab.com/sm8150-mainline/linux` tag `v6.17.0-sm8150`, built `LLVM=1` [OBSERVED: `RP:device/testing/linux-postmarketos-qcom-sm8150/APKBUILD:5-6,10,29,71-72`] | pmOS `linux-postmarketos-qcom-sm8150` **7.0** (no local kernel package) [OBSERVED: `G7:README.md:3`; INFERRED from `linux-postmarketos-qcom-sm8150 7.0` wording] |
| Wi-Fi-relevant kernel patches | only `0009-ath10k-wcn3990-skip-quiet-mode.patch`; all other 25 patches are display/touch/audio/charger/IPA/sensors/haptics. Config: `CONFIG_ATH10K=m`, `ATH10K_SNOC=m`, `QRTR=m`, `QCOM_Q6V5_PAS=m`, `QCOM_PD_MAPPER=m`, `QCOM_PDR_HELPERS=y`, `QCOM_QMI_HELPERS=y`, `QCOM_RMTFS_MEM=y` [OBSERVED: `RP:device/testing/linux-postmarketos-qcom-sm8150/APKBUILD:35-60`, `RP:device/testing/linux-postmarketos-qcom-sm8150/config-postmarketos-qcom-sm8150.aarch64`] | **no Wi-Fi patch** — stock pmOS 7.0 kernel [OBSERVED: `G7:README.md:3-4,18-26`] |
| DT: wifi node | `wifi@18800000`, `compatible = "qcom,wcn3990-wifi"`, `reg = <0 0x18800000 0 0x800000>`, `memory-region` = wlan region `memory@8bc00000` (0x180000 = 1.5 MiB), `iommus = <&apps_smmu 0x640 0x1>`, clocks `cxo_ref_clk_pin`,`qdss`, 12 GIC SPIs 414-425, `status = "okay"` [OBSERVED: `RP:base_guacamole_working.dts:5422-5437`, region at `:766-770`; `RP:dts/sm8150-oneplus-common.dtsi:538-540`] | same tree node; board patch only overrides the supplies against the 7.0 `sm8150-oneplus-common.dtsi` [OBSERVED: `G7:patches/0004-...patch:103-109`] |
| DT: wifi supplies (exact) | `vdd-0.8-cx-mx = &vreg_l1a_0p75` (752000 µV), `vdd-1.8-xo = &vreg_l7a_1p8`, `vdd-1.3-rfa = &vreg_l2c_1p3`, `vdd-3.3-ch0 = &vreg_l11c_3p3`; comment: *"as in the stock qcom,icnss node (no separate ch1 rail on this phone)"* [OBSERVED: `RP:base_guacamole_working.dts:5431-5435`] | identical four supplies [OBSERVED: `G7:patches/0004-...patch:104-107`] |
| DT: pwrseq / MSA props | **none** — no `qcom,msa-fixed-perm`, no `qcom,no-msa-ready-indicator`, no `pwrseq` anywhere in the working DTS [OBSERVED: grep of `RP:base_guacamole_working.dts`] | **none** — patch adds only the four supplies [OBSERVED: `G7:patches/0004-...patch:103-109`] |
| DT: mpss_mem | `&mpss_mem { reg = <0x0 0x8dc00000 0x0 0x9600000>; }` (150 MiB) [OBSERVED: `RP:dts/sm8150-oneplus-common.dtsi:71-73`, flattened copy `RP:base_guacamole_working.dts:783-787`] | inherited unchanged: no `mpss_mem` override in the board patch; the value comes from the 7.0 tree's `sm8150-oneplus-common.dtsi` (same value) [OBSERVED] |
| DT: mpss rproc firmware-name | `&remoteproc_mpss { status = "okay"; firmware-name = "qcom/sm8150/oneplus7/modem.mdt"; }` [OBSERVED: `RP:dts/sm8150-oneplus-common.dtsi:445-448`; flattened `RP:base_guacamole_working.dts:2853-2875`] | same inherits from 7.0 `sm8150-oneplus-common.dtsi` [OBSERVED: `artifacts/src/kernel-7.0.0-sm8150/arch/arm64/boot/dts/qcom/sm8150-oneplus-common.dtsi:450`] |
| DT: rmtfs mem | `memory@f2901000`, `compatible = "qcom,rmtfs-mem"`, 0x200000, `qcom,client-id = <1>`, `qcom,vmid = <15>` [OBSERVED: `RP:dts/sm8150-oneplus-common.dtsi:52-59`] | inherited from the 7.0 tree (same) |
| DT: reboot safety | `&scm { qcom,dload-mode = <&tcsr 0x13000>; }` + `tcsr: syscon@1fc0000 { compatible = "qcom,sm8150-tcsr","syscon"; reg = <0 0x1fc0000 0 0x30000>; }` [OBSERVED: `RP:base_guacamole_working.dts:628-632,2104-2108`] | identical [OBSERVED: `G7:patches/0004-...patch:122-137`] |
| Firmware files (installed paths) | `/lib/firmware/ath10k/WCN3990/hw1.0/{firmware-5.bin,board-2.bin}`; `/lib/firmware/qcom/sm8150/oneplus7/{modem.mdt,modem.bNN,wlanmdsp.mbn…}`; `wlanmdsp.mbn` specifically at `/lib/firmware/postmarketos/qcom/sm8150/oneplus7/`; `qca/{crbtfw21.tlv,crnv21.bin}` [OBSERVED: `RP:device/testing/firmware-oneplus-guacamole/APKBUILD:58-95`] | **not packaged**: README says place `qcom/sm8150/oneplus7/{modem.mdt,modem.bNN}`, `qcom/sm8150/oneplus7/wlanmdsp.mbn`, `ath10k/WCN3990/hw1.0/board-2.bin` manually; package only depends on `linux-firmware-ath10k` (generic files) [OBSERVED: `G7:README.md:42-53`, `G7:patches/device-oneplus-guacamoleb/APKBUILD:11-18`] |
| Firmware versions | `wlan=WLAN.HL.3.0.c8-00232-QCAHLSWMTPLZ-1.513311.2.516802.1`; source OTA `lineage-24.0-20261011-nightly-guacamole-signed.zip`; `firmware-5.bin` from linux-firmware tag `20260810`; modem = OOS11 (`MPSS.HE.1.0`) from FW repo commit `f071a51faf6f6250c35662e8091deb2cb484a025` [OBSERVED: `RP:device/testing/firmware-oneplus-guacamole/firmware-oneplus-guacamole-24.0-20261011.VERSIONS:1-5`, `RP:device/testing/firmware-oneplus-guacamole/APKBUILD:10-11,21-42`] | `WLAN.HL.3.0.c8-00232` from "OxygenOS 12 `modem` partition … after a rollback it is still in `modem_b`"; modem = OOS11 (OOS12 modem "does not fit `mpss_mem`") [UPSTREAM: `G7:README.md:44-49`; **no hashes, no OTA name**] |
| Userspace packages | device pkg depends: `firmware-oneplus-guacamole linux-postmarketos-qcom-sm8150 mkbootimg alsa-ucm-conf bluez-btmgmt e2fsprogs-extra hexagonrpcd* iio-sensor-proxy postmarketos-base msm-modem rmtfs tqftpserv`; openrc subpkg depends `tqftpserv-openrc openrc` [OBSERVED: `RP:device/testing/device-oneplus-guacamole/APKBUILD:12-27,177-190`] | device pkg depends: `linux-firmware-ath10k linux-postmarketos-qcom-sm8150 mkbootimg postmarketos-base rmtfs soc-qcom` (no tqftpserv, no pd-mapper, no init script) [OBSERVED: `G7:patches/device-oneplus-guacamoleb/APKBUILD:11-18`] |
| Enablement | `rc-update add tqftpserv boot` / `rc-update add pd-mapper boot` / `rc-update add guacamole-mpss default` [OBSERVED: `RP:device/testing/device-oneplus-guacamole/device-oneplus-guacamole-openrc.post-install:2-4`] | none documented [OBSERVED: absent from `G7`] |
| MAC handling | `ath10k` logs `invalid MAC address; choosing random`; udev `RUN+=/usr/libexec/guacamole-wlanmac $name` on `wlan0` `add`, `DRIVERS=="ath10k_snoc"`; script reads `Intf0MacAddress` from `persist/wlan_mac.bin` with `debugfs` (udevd blocks `mount`), caches in `/var/lib/guacamole/wlanmac`, `ip link set … address`. NM keeps pmOS per-network `stable` MAC; `cloned-mac-address=preserve` per connection to use the factory MAC [OBSERVED: `RP:device/testing/device-oneplus-guacamole/guacamole-wlanmac:1-35`, `RP:device/testing/device-oneplus-guacamole/90-guacamole-wlanmac.rules:3`, `RP:docs/PLAN.md:158`] | none |
| WoWLAN | `90-wifi-wowlan.conf` (`802-11-wireless.wake-on-wlan=12`) installed to `/usr/lib/NetworkManager/conf.d/`; `90-ath10k-wowlan.rules` (`KERNELS=="18800000.wifi"` → `device/power/wakeup=enabled`); `10-wifi-wowlan` dispatcher (on `up` → `nmcli connection modify … magic,disconnect` + `nmcli device reapply`). Status: *"WoWLAN pending"* / *"(untested)"* [OBSERVED files; UPSTREAM `RP:README.md:52`, `RP:docs/PORTING.md:140`] | none |
| Documented quirk | patch `0009` + OOS12 WLAN firmware + OnePlus board data; do not unbind/rebind or restart a running modem; `qcom,dload-mode` needed for clean reboot [UPSTREAM: `RP:docs/PLAN.md:153-166`, `RP:CLAUDE.md:58`] | *"The OxygenOS 11 `WLAN.HL.3.2.0` firmware with the generic linux-firmware `board-2.bin` crashes the WLAN PD (`WCSS_WLAN1_GDSCR.PWR_ON`, `SRPLL lock failed`) and takes the modem down."* [UPSTREAM: `G7:README.md:51-53`] |

## 4. Service startup order and dependency edges (RP, OpenRC)

### 4.1 Enablement (the only packaged enablement, in the `-openrc` subpackage)

`RP:device/testing/device-oneplus-guacamole/device-oneplus-guacamole-openrc.post-install`

```sh
rc-update add tqftpserv boot
rc-update add pd-mapper boot
rc-update add guacamole-mpss default
```

`rmtfs` is **not** added to any runlevel: it is pulled in as a hard dependency of
`guacamole-mpss` (`need rmtfs`). `tqftpserv`'s own init script declares `before rmtfs`, so the
boot runlevel orders tqftpserv before rmtfs, and `guacamole-mpss` (default runlevel) runs after
the whole boot runlevel [OBSERVED: files below; OpenRC runlevel semantics INFERRED].

### 4.2 `guacamole-mpss.initd` (the piece G7 lacks)

`RP:device/testing/device-oneplus-guacamole/guacamole-mpss.initd:6-24`

```sh
depend() {
	need rmtfs
	after pd-mapper tqftpserv
}

start() {
	ebegin "Booting MPSS remoteproc"
	echo start > /sys/class/remoteproc/remoteproc0/state || { eend 1; return 1; }
	local timeout=30
	while [ $timeout -gt 0 ]; do
		state=$(cat /sys/class/remoteproc/remoteproc0/state 2>/dev/null)
		[ "$state" = "running" ] && break
		[ "$state" = "crashed" ] && { eend 1 "MPSS crashed"; return 1; }
		sleep 1
		timeout=$((timeout - 1))
	done
	[ "$state" = "running" ]
	eend $? "MPSS failed to boot (state: $state)"
}
```

No `stop()` is defined: stopping/restarting a running modem is what the port forbids
(`RP:CLAUDE.md:58`) — the service is a one-shot bring-up, not a managed daemon.

Ordering subtlety: `need rmtfs` normally means rmtfs has already started the modem through its
`-s` option (4.3), so `guacamole-mpss` is a **retry** for the case where rmtfs' `start` write
failed (6.6). How the kernel answers a second `start` write on an already-running remoteproc is
not recorded in either repo [UNVERIFIED]; read
`/sys/class/remoteproc/remoteproc0/state` before trusting the init script's exit status in that
case.

### 4.3 `rmtfs` (stock Alpine package, not overridden by either port)

`rmtfs 1.3` init script (`alpine/community/rmtfs/rmtfs.initd`, identical to the file installed on
our unit) builds:

```
rmtfs -s -P -r
```

* `-s` — *"enable sync for the mss rproc instance … start/stop modem remoteproc together with
  rmtfs"*: `rproc_init()` finds the rproc whose `/sys/class/remoteproc/*/device/modalias`
  contains `-mpss-pas` (or `-mss-pil`) and opens its `state` file; `main()` then runs
  `storage_init()`, and `run_rmtfs()` publishes the RMTFS QMI service and calls `rproc_start()`
  → `pwrite(state_fd, "start", 5, 0)`; on `ret < 4` it prints
  **`failed to update start state: <errno>`** and continues (non-fatal thread). On SIGINT it
  writes `stop`. [OBSERVED: `rmtfs` master `rproc.c:63,152-186`, `rmtfs.c:425-450,508-537,575-583`]
* `-P` — read EFS from the raw partitions found by name (`modemst1`, `modemst2`, `fsg`, `fsc`
  under `/dev/disk/by-partlabel`; slot suffix via `-S`).
* `-r` — *"avoid writing to storage"*. It is the **stock default**: Alpine's `rmtfs.confd`
  contains `rmtfs_avoid_writing="true"`, and our unit's `/etc/conf.d/rmtfs` carries the same
  [OBSERVED: `alpine/community/rmtfs/rmtfs.confd`; unit: `artifacts/wifi/20261121-151417/audit-10-state.txt:758-763`].
* `depend() { before networkmanager ofono modemmanager; after udev-settle; use qrtr-ns }` —
  `qrtr-ns` is a *soft* dependency and is not needed with the in-kernel QRTR name service
  [OBSERVED: same init script].

**Difference from stock defaults:** none. Both ports run the distro rmtfs with distro flags; the
only port-specific ordering is `guacamole-mpss … need rmtfs`.

### 4.4 `tqftpserv` (stock Alpine package, not overridden)

`alpine/community/tqftpserv/tqftpserv.initd`: `command=/usr/bin/tqftpserv`,
`depend() { before rmtfs; use qrtr-ns }`; no arguments. It lazily serves files to the modem over
QRTR/TFTP. Path translation is described in 5.4. **Difference from stock defaults:** none.

### 4.5 `pd-mapper` — the `rc-update add pd-mapper boot` line is redundant on RP

* RP documents its own pd-mapper situation as: *"the in-kernel pd-mapper replaces the userspace
  one"* [UPSTREAM: `RP:docs/PLAN.md:149`, `RP:docs/PORTING.md:66,141`] and enables
  `CONFIG_QCOM_PD_MAPPER=m` [OBSERVED: config].
* Kernel side, read in our v7.0.0 tree: every `qcom_q6v5_pas` rproc registers a PDM subdev
  (`qcom_q6v5_pas.c:832 qcom_add_pdm_subdev`); on `rproc_boot()` prepare that subdev creates the
  auxiliary device `"qcom_common.pd-mapper"` (`qcom_common.c:531-594`), which udev loads by its
  auxiliary alias `auxiliary:qcom_common.pd-mapper` (present in our module metadata:
  `artifacts/wifi/20261121-151417/audit-11-prereq.txt:104-117`). Upstream v6.17 contains the
  same in-kernel mapper *driver* with the sm8150 entry (fetched:
  `artifacts/wifi/reference-ports/linux-v6.17-qcom_pd_mapper.c`), so RP's 6.17 kernel also runs
  the in-kernel mapper — consistent with RP's documentation [OBSERVED (v7.0.0) + UPSTREAM (RP)].
* The module itself is the SERVREG locator server: it has a hard-coded table, no `.jsn` parsing.
  `drivers/soc/qcom/qcom_pd_mapper.c`: `{ "qcom,sm8150", sm8150_domains }` (`:591`),
  `sm8150_domains` includes `mpss_wlan_pd` (`:510-517`), and
  `mpss_wlan_pd = { .domain = "msm/modem/wlan_pd", .instance_id = 180,
  .services = { "kernel/elf_loader", "wlan/fw" } }` (`:353-361`). The same sm8150 entry exists
  in upstream v6.17 (`artifacts/wifi/reference-ports/linux-v6.17-qcom_pd_mapper.c`).
* Consequence: with `CONFIG_QCOM_PD_MAPPER=m`, pd-mapper needs **no** service file, no `.jsn`
  and no `rc-update`; it appears as a side effect of starting the modem. The RP firmware package
  still installs `modemuw.jsn` (both under `qcom/sm8150/oneplus7/` and under
  `postmarketos/qcom/sm8150/oneplus7/`) — that is for the userspace `pd-mapper` fallback only
  [OBSERVED: `RP:device/testing/firmware-oneplus-guacamole/APKBUILD:14,70-86`].

### 4.6 NetworkManager / WoWLAN / MAC pieces (exact install paths)

| Source file (RP) | Installed path |
| --- | --- |
| `90-wifi-wowlan.conf` | `/usr/lib/NetworkManager/conf.d/90-wifi-wowlan.conf` |
| `90-ath10k-wowlan.rules` | `/usr/lib/udev/rules.d/90-ath10k-wowlan.rules` |
| `10-wifi-wowlan` | `/etc/NetworkManager/dispatcher.d/10-wifi-wowlan` |
| `guacamole-wlanmac` | `/usr/libexec/guacamole-wlanmac` |
| `90-guacamole-wlanmac.rules` | `/usr/lib/udev/rules.d/90-guacamole-wlanmac.rules` |

[OBSERVED: `RP:device/testing/device-oneplus-guacamole/APKBUILD:78-106`]

Dispatcher logic (`10-wifi-wowlan:16-42`): run only for `ACTION=up` on an interface with
`/sys/class/net/$IFACE/wireless`; force `power/wakeup=enabled`; if the connection's
`802-11-wireless.wake-on-wlan` is not `magic`/`0xc`/`12`, run
`nmcli connection modify "$CONNECTION_UUID" 802-11-wireless.wake-on-wlan magic,disconnect`;
then `nmcli device reapply "$IFACE"` — because *"NM doesn't program wake-on-wlan onto the device
at activation; reapply does"* [OBSERVED: `RP:device/testing/device-oneplus-guacamole/10-wifi-wowlan:38-40`].

### 4.7 Resulting boot order (OpenRC, RP)

```
sysinit: udev, udev-settle
boot:    tqftpserv            (rc-update boot; declares "before rmtfs")
         pd-mapper           (rc-update boot; only meaningful with a userspace pd-mapper pkg)
default: networkmanager, wpa_supplicant, …
         guacamole-mpss      (rc-update default)
           └─ need rmtfs     (starts rmtfs -s -P -r; rmtfs may start remoteproc0 itself)
           └─ after tqftpserv, pd-mapper
           └─ explicit `echo start` + 30 s wait for state=running
         ath10k_snoc autoloads on its OF modalias and waits for WLFW
```

### 4.8 systemd path (RP mentions it, does not ship it)

`RP:docs/PORTING.md:141` states: *"`guacamole-mpss.initd` | OpenRC | starts the modem remoteproc
after `rmtfs` (systemd boots it automatically through the in-kernel pd-mapper and
`rmtfs.service`)"*. The RP repository contains **no** systemd unit for rmtfs or the modem
[OBSERVED: complete file list], so the exact systemd wiring is not captured here [UNVERIFIED].
For our unit only the OpenRC path matters (our install has OpenRC).

## 5. Firmware provenance

### 5.1 What comes from where (RP package)

| File | Installed path (RP) | Source | Version / hash |
| --- | --- | --- | --- |
| `wlanmdsp.mbn` | `postmarketos/qcom/sm8150/oneplus7/wlanmdsp.mbn` | LineageOS 24 OTA (`lineage-24.0-20261011-nightly-guacamole-signed.zip`), `modem` partition, via `scripts/extract_lineage_firmware.py`; local tarball `firmware-oneplus-guacamole-24.0-20261011.tar.gz` (not public) | `WLAN.HL.3.0.c8-00232-QCAHLSWMTPLZ-1.513311.2.516802.1`; tar sha512 `bb1b5157…` [OBSERVED: `VERSIONS:2-5`, `APKBUILD:104`] |
| `board-2.bin` | `ath10k/WCN3990/hw1.0/board-2.bin` | built in the extraction script from the OTA modem partition's `bdwlan.bin` | board name **`bus=snoc,qmi-board-id=ff`**, generated by `board2()` (`BOARD_NAME`, IE0/IE1 encoding) — no hash stored [OBSERVED: `scripts/extract_lineage_firmware.py:38-44,147-153`] |
| `firmware-5.bin` | `ath10k/WCN3990/hw1.0/firmware-5.bin` | linux-firmware tag `20260810` (`gitlab.com/kernel-firmware/linux-firmware`) | sha512 `7dce040a…` [OBSERVED: `APKBUILD:39,42,105`] |
| `modem.mdt` + `modem.bNN` (30 segs) | `qcom/sm8150/oneplus7/` | FW repo (`M1DNYT3` commit `f071a51f…`), OOS11 | `MPSS.HE.1.0` per `RP:README.md:117`; sha512 list in `APKBUILD:111-141` |
| `modemuw.jsn` | `qcom/sm8150/oneplus7/` **and** `postmarketos/qcom/sm8150/oneplus7/` | FW repo | sha512 `ad8aa1ce…` |
| `ipa_fws.mbn`, `slpir.jsn`, `slpius.jsn`, `crbtfw21.tlv`, `crnv21.bin` | see `APKBUILD:75-95` | LineageOS OTA (`vendor`, `modem`, `bluetooth` partitions) | `BTFM.CHE.2.1.5` (BT); IPA is `/firmware/ipa_fws.elf` from `vendor` |
| `a640_zap.*` | `qcom/` | FW repo | — |

The `postmarketos/` prefix is **only a tqftpserv search-path convention**
[UPSTREAM: `RP:docs/PORTING.md:103-104`].

### 5.2 G7 provenance (documentation only)

`G7:README.md:42-53`: same three WLAN-relevant files, placed by hand — OOS11 `modem` set, OOS12
`wlanmdsp.mbn` (`WLAN.HL.3.0.c8-00232`, from `modem_b` after a rollback), OnePlus `bdwlan.bin`
packed as `bus=snoc,qmi-board-id=ff`. No OTA name, no hash, no version string for the board data.
G7 additionally depends on `linux-firmware-ath10k` (generic `firmware-5.bin`/`board-2.bin`), and
its README warns that generic board data + OOS11 HL3.2 crashes the PD [UPSTREAM + FAILED].

### 5.3 FW repository (`M1DNYT3/firmware-oneplus-guacamole`) — contents checked, no big downloads

* 103 blobs; README states the set is *"extracted from OxygenOS 11 (EU build)"* and that
  `qcom/sm8150/oneplus7/` carries *"`wlanmdsp.mbn` + `modemuw.jsn` (WLAN protection-domain …)"*,
  and `ath10k/WCN3990/hw1.0/` carries *"WiFi board data (`board.bin`, `board-2.bin`)"*
  [OBSERVED: `m1dnyt3_README.md`].
* `ath10k/WCN3990/hw1.0/board.bin` = 26 328 B, sha256
  `2733bd105b92ff905f649a984eb18eb5f90d985e9c4b858579cfd604e3ce3f7b` — **byte-identical to the
  `bdwlan.bin` we extracted from our OOS 11 OTA** (`docs/phase2-wifi-firmware.md:72`)
  [OBSERVED: `artifacts/wifi/reference-ports/m1dnyt3_ath10k_WCN3990_hw1.0_board.bin`].
* `ath10k/WCN3990/hw1.0/board-2.bin` = 26 396 B, sha256
  `1a24c9513bc2644340ffb23c0a2fc5f8eb451aec5ae7963698270b401875bb0b` — the OOS11-encoded board
  data, and **different** from our OOS12-derived board-2.bin (`fd003f19…`) despite the identical
  26 396 B size [OBSERVED].
* `qcom/sm8150/oneplus7/wlanmdsp.mbn` = **4 079 976 B**; the RP package deliberately does **not**
  use it (RP takes `wlanmdsp.mbn` from the LineageOS OTA) [OBSERVED: `RP:device/testing/firmware-oneplus-guacamole/APKBUILD:30-42`].
  INFERRED: it is the OOS11 HL3.2 generation (repo README says OOS11; the byte size differs from
  the working OOS12 file, 4 070 084 B; the repo's board data is provably OOS11).
* **Conclusion:** the FW repo is a valid source for the OOS11 **modem** set (and zap/SLPI), but its
  WCN3990 board data and its `wlanmdsp.mbn` are the *failing* generation for mainline ath10k.

### 5.4 tqftpserv path translation (why both layouts work)

`tqftpserv` strips `/readonly/firmware/image/` and resolves the remainder **next to the modem
firmware**:

1. first `<firmware_class.path>/<dirname(remoteproc0/firmware)>/<file>` (path read from
   `/sys/module/firmware_class/parameters/path`),
2. then `/lib/firmware/updates/<dirname>/<file>`,
3. then `/lib/firmware/<dirname>/<file>`.

[OBSERVED: `tqftpserv` master `translate.c:41-53,69-169`; README "File paths" section]

With `remoteproc0/firmware = qcom/sm8150/oneplus7/modem.mdt` this resolves a request for
`wlanmdsp.mbn` to:

* `<firmware_class.path>/qcom/sm8150/oneplus7/wlanmdsp.mbn` — RP's layout works when pmOS
  points `firmware_class.path` at `/lib/firmware/postmarketos` (RP notes *"pmOS overrides
  `firmware_class.path` at boot"*: `RP:docs/PLAN.md:154`), or
* `/lib/firmware/qcom/sm8150/oneplus7/wlanmdsp.mbn` — the G7 layout, which is also **our**
  layout (see 7.1) [INFERRED for our unit: the request has not been observed yet].

The same mechanism explains why both ports can keep different layouts: the directory context
comes from the **modem** rproc's `firmware-name`, not from the wifi node. Neither port sets
`firmware-name` on `wifi@18800000`; board-data selection uses the QMI board id (`ff`) instead.

## 6. Known failure modes they hit, and the fixes

| # | Symptom | Cause / diagnosis | Fix / workaround | Reference |
| --- | --- | --- | --- | --- |
| 6.1 | Station connect fails with `vdev-start-response reports status error: -1` on 2.4 GHz and 5 GHz; firmware loads and scans fine | OOS10/11 WLAN firmware `WLAN.HL.3.2.0` rejects station vdev start under mainline ath10k | Ship OOS12-era `wlanmdsp.mbn` `WLAN.HL.3.0.c8` (LineageOS OTA) instead. Retested 2026-10-12 with the sm8150-mainline GitLab firmware (`WLAN.HL.3.2.0`) alone and as a full set: same `-1` → not storage corruption | FAILED/UPSTREAM: `RP:docs/PLAN.md:153-155`, `RP:README.md:107` |
| 6.2 | Modem `wlan_process` fatal error right after `wmi tlv quiet param`, before `vdev create` (HL3.2 firmware) | WCN3990 HL3.2 advertises `THERM_THROT` but crashes on the quiet-mode WMI command. ath10k calls `ath10k_thermal_set_throttling()` from `ath10k_start()` (`mac.c:5376`), and that function sends `ath10k_wmi_pdev_set_quiet_mode()` whenever the firmware advertises `WMI_SERVICE_THERM_THROT` (`thermal.c:126-153`) | Kernel patch `0009`: early-return for `QCA_REV_WCN3990` before `ath10k_wmi_pdev_set_quiet_mode`; backport of patch 1/2 of the linux-wireless series "ath10k: WCN3990 firmware workarounds for WLAN.HL.3.2" (its forced-passive-5 GHz half is omitted because it broke 5 GHz vdev start) | OBSERVED patch + UPSTREAM: `RP:device/testing/linux-postmarketos-qcom-sm8150/0009-ath10k-wcn3990-skip-quiet-mode.patch:1-14,25-33`, `RP:docs/PLAN.md:156` |
| 6.3 | MSA region cannot be re-assigned after unbind/rebind or modem restart; `qcom_scm` assign returns `-22`; reboot from that state lands in Qualcomm crashdump | The MSA carve-out stays assigned to the modem | Never test Wi-Fi by unbinding/rebinding `ath10k_snoc` or stopping/starting `remoteproc0`; use a fresh boot per Wi-Fi test. Upstream has "ath10k MSA reclaim" patches (hotdog work) but RP did not apply them | UPSTREAM: `RP:docs/PLAN.md:157,165`, `RP:CLAUDE.md:58` |
| 6.4 | `reboot bootloader` with Wi-Fi active drops the phone into Qualcomm crashdump mode (`05c6:900e`); clean when radio is off | Boot firmware arms a DLOAD cookie in TCSR; `qcom_scm` clears it only if the DT describes the register. DT had no `qcom,dload-mode` → driver used the `SET_DLOAD_MODE` SCM call, which does not clear the cookie on SM8150 | `syscon@1fc0000` (`qcom,sm8150-tcsr`, size 0x30000) + `qcom,dload-mode = <&tcsr 0x13000>` on `firmware/scm`; verified 3 clean reboots | OBSERVED DT + UPSTREAM: `RP:docs/PLAN.md:160-165`, `RP:README.md:101`, `G7:patches/0004-...patch:122-137` |
| 6.5 | `ath10k` logs `invalid MAC address; choosing random` → wlan0 comes up locally administered; `perm_addr` stays random | Neither DT nor firmware carries the factory MAC | `guacamole-wlanmac` udev helper (see 3): read `Intf0MacAddress` from `persist/wlan_mac.bin` with `debugfs`, cache, `ip link set address` before NM manages the device; per-connection `cloned-mac-address=preserve` to use it while connected | OBSERVED script + UPSTREAM: `RP:docs/PLAN.md:158`, `RP:device/testing/device-oneplus-guacamole/guacamole-wlanmac:1-35` |
| 6.6 | `rmtfs` prints `failed to update start state: Invalid argument`; modem stays `offline` and *"needs a manual `echo start`"* | Race: rmtfs starts before `remoteproc0` is in the right state; `rmtfs -s`'s `pwrite(…, "start")` returns EINVAL (non-fatal, rmtfs keeps running) | `guacamole-mpss` service ordered `need rmtfs`, which re-writes `start` and waits up to 30 s for `running` | UPSTREAM symptom: `RP:docs/PLAN.md:159`; OBSERVED code paths: `rmtfs` `rproc.c:175-186` (message text), `rmtfs.c:425-450` (start after storage init + service publish) |
| 6.7 | Generic `board-2.bin` (linux-firmware) + OOS11 `WLAN.HL.3.2.0` crashes the WLAN PD (`WCSS_WLAN1_GDSCR.PWR_ON`, `SRPLL lock failed`) and takes the modem down | Wrong board data / firmware generation pair | OnePlus `bdwlan.bin` → `board-2.bin` named `bus=snoc,qmi-board-id=ff`, paired with OOS12 WLAN firmware | FAILED/UPSTREAM: `G7:README.md:51-53`, `RP:scripts/extract_lineage_firmware.py:1-23` |
| 6.8 | OOS12 `modem` image fails to boot with "segment outside memory range" against the 150 MiB `mpss_mem` | OOS12 modem spans ~160 MiB (`0x8dc00000-0x97c00000`) | Keep OOS11 modem; moving to OOS12 modem requires reworking the whole reserved-memory map | UPSTREAM: `RP:docs/PLAN.md:155,166`, `RP:device/testing/firmware-oneplus-guacamole/APKBUILD:21-23`, `G7:README.md:44-45` |
| 6.9 | Swapping test firmware "does not stick" | pmOS overrides `firmware_class.path` at boot | Swap test firmware with bind mounts from an early oneshot unit instead of replacing files | UPSTREAM: `RP:docs/PLAN.md:154` |
| 6.10 | Historical downstream-style WMI/HIF init crashes reported with stock-OTA WCN3990 firmware "ver `1.0.0.698` api 5" (`-108`, `-110`) | Board data vs firmware API mismatch (community wiki note) | Investigation; consistent with 6.1/6.7 — use a matched OOS12-era wlanmdsp + OnePlus board data | UPSTREAM: `RP:firmware/README.md:35-38` |

## 7. Deltas vs our GM1901 (guacamoleb) setup

Our unit evidence: `docs/wifi/current-state.md`; raw captures
`artifacts/wifi/20261121-151417/audit-10-state.txt`, `…/audit-11-prereq.txt`; firmware provenance
`artifacts/firmware/guacamoleb-bundle-meta/manifest.json`, `docs/phase2-wifi-firmware.md:63-95`;
live DT dump `artifacts/phase3-wireless/20261121-103253/current-dtb-wifi-node.txt`.

### 7.1 What we already match (no action needed)

| Item | Our unit | Label |
| --- | --- | --- |
| WLAN firmware identity | `wlanmdsp.mbn` 4 070 084 B sha256 `c3c22b29…e7c408`, version `WLAN.HL.3.0.c8-00232-QCAHLSWMTPLZ-1.513311.2.516802.1` — **the same build RP/G7 document as working**; installed at `/lib/firmware/qcom/sm8150/oneplus7/wlanmdsp.mbn` | OBSERVED (unit) |
| Board data | `ath10k/WCN3990/hw1.0/board-2.bin` 26 396 B sha256 `fd003f19…c35d28f`, name `bus=snoc,qmi-board-id=ff`, built from our OOS12 `bdwlan.bin` (sha256 `e90f6d6b…`, MD5 `e83fe8a2…`) with `ath10k-bdencoder` | OBSERVED (unit) |
| `firmware-5.bin` | 60 B sha256 `fef6539e…d6c4127` from Alpine `linux-firmware-ath10k 20261019-r0` (RP uses the same file from linux-firmware tag `20260810`; hashes not cross-compared) | OBSERVED (unit) / UNVERIFIED equality |
| Modem PAS image | OOS11 `modem.mdt` sha256 `a7051126…` + 30 segments, 75 885 395 B total, fits `mpss_mem`; same for RP/G7 (OOS11) | OBSERVED (unit) |
| DT: 4 Wi-Fi rails | `vdd-0.8-cx-mx`=&vreg_l1a_0p75, `vdd-1.8-xo`=&vreg_l7a_1p8, `vdd-1.3-rfa`=&vreg_l2c_1p3, `vdd-3.3-ch0`=&vreg_l11c_3p3 — identical to both ports; no ch1 rail | OBSERVED (unit, live DT) |
| DT: MSA / mpss memory | MSA `memory@8bc00000` 0x180000 (driver `msa_size` 0x100000); `mpss_mem` 0x8dc00000 / 0x9600000 (150 MiB); `rmtfs-mem` 0xf2901000/0x200000 | OBSERVED (unit) |
| DT: modem bring-up | `remoteproc_mpss` okay, `firmware-name = "qcom/sm8150/oneplus7/modem.mdt"` resolved to `/sys/class/remoteproc/remoteproc0/firmware` | OBSERVED (unit) |
| DT: reboot safety | `qcom,dload-mode = <&tcsr 0x13000>` with `tcsr: syscon@1fc0000` is in our production DT patch, which the deployed boot image is built from (live-DT presence not re-checked in this audit) | OBSERVED (unit patch) |
| No pwrseq / MSA quirks | live DT has no `pwrseq`, no `qcom,msa-fixed-perm`, no `qcom,no-msa-ready-indicator` — same as both ports | OBSERVED (unit) |
| tqftpserv path translation | tqftpserv 1.3-r0 running; our path `/lib/firmware/qcom/sm8150/oneplus7/wlanmdsp.mbn` is exactly translation fallback 3 for `dirname(remoteproc0/firmware)`; `/proc/cmdline` carries no `firmware_class.path`, so the base fallback applies. **The request itself has not been seen yet** (no WLFW/QMI activity on this unit; `docs/wifi/current-state.md:47`) | INFERRED (tqftpserv source + our layout + retained cmdline) / UNVERIFIED (module parameter value; actual TFTP request) |
| Kernel support options | `ATH10K=m`, `ATH10K_SNOC=m`, `QRTR=m`, `QCOM_Q6V5_PAS=m`, `QCOM_PD_MAPPER=m`, `QCOM_RMTFS_MEM=y` | OBSERVED (unit `/proc/config.gz`) |

### 7.2 What we are missing or differ on

| Item | RP/G7 | Our unit | Delta / consequence |
| --- | --- | --- | --- |
| MPSS bring-up service | RP ships `guacamole-mpss.initd` (need rmtfs; echo start; 30 s wait) enabled in `default` | **no such script**; `remoteproc0` is `state=offline` and nothing starts it (kernel `auto_boot = false` for `mpss_resource_init`) | **Missing piece #1** — without it the chain never starts (G7 hides the same gap by not documenting it) |
| rmtfs enablement | pulled in by `need rmtfs` (RP) | installed (`rmtfs 1.3-r0`) but **not running / not in any runlevel** | **Missing piece #2** — rmtfs is what starts the modem (`-s`); it must be started (or ordered before the mpss start) |
| pd-mapper activation | automatic on modem start with `CONFIG_QCOM_PD_MAPPER=m`; RP's `rc-update add pd-mapper` is legacy | module present (`/lib/modules/7.0.0-sm8150/…/qcom_pd_mapper.ko.zst`, alias `auxiliary:qcom_common.pd-mapper`) but **not loaded**, because the auxiliary device is only created when a PAS rproc starts (`qcom_common.c:531-594`) and no rproc has been started; no userspace `pd-mapper` is installed either | **Missing piece #3** — resolved automatically once the modem starts; do **not** copy the `rc-update add pd-mapper` line (no such package/tool on our system: `pd-mapper MISSING`) |
| MAC glue | `guacamole-wlanmac` + udev rule + NM per-network stable MAC policy documented | **none** | **Missing piece #4** — without it `ath10k` chooses a random locally-administered address |
| WoWLAN glue | NM conf + udev wakeup rule + dispatcher | **none** | **Missing piece #5** — only needed for suspend/WoW; RP itself marks it untested |
| Kernel | 6.17.0-sm8150 (`RP`) or pmOS 7.0 (`G7`); RP carries ath10k patch `0009` | `7.0.0-sm8150` **without** `0009` (`drivers/net/wireless/ath/ath10k/thermal.c` has no `QCA_REV_WCN3990` early return) | **Not a blocker for HL3.0.c8**: G7 reports working Wi-Fi on 7.0 with no ath10k patch. `0009` is only documented as necessary for HL3.2 firmware (6.2). INFERRED: HL3.0.c8 does not advertise/trigger the quiet-mode crash. Keep `0009` as a fallback if HL3.0.c8 ever crashes at `wmi tlv quiet param` |
| tqftpserv firmware layout | RP installs `wlanmdsp.mbn` under `/lib/firmware/postmarketos/...` (works only with `firmware_class.path` override); G7 documents `qcom/sm8150/oneplus7/` | our `qcom/sm8150/oneplus7/` layout matches **G7** and tqftpserv's base fallback | Equivalent, no change needed; if we ever adopt the `postmarketos/` prefix we must also set `firmware_class.path` |
| rmtfs flags | stock `-s -P -r` | stock `-s -P -r` (same Alpine package, same confd) | identical; keep `-r` (read-only EFS) as the safe default |
| Firmware packaging | RP packages all Wi-Fi firmware; G7 documents manual placement | our own bundle `artifacts/firmware/guacamoleb-bundle` + local APKBUILD `packaging/firmware-oneplus-guacamoleb` | already equivalent; provenance differs only in *which OTA files* were used (ours: OOS11 P.44 modem + OOS12 `wlanmdsp`/`bdwlan`) |
| Modem image size headroom | RP/G7 keep OOS11 modem for the 150 MiB `mpss_mem` | same | identical constraint; do not inject the OOS12 modem |
| `pd-mapper`/`soc-qcom` packages | RP: in-kernel only; G7 depends on `soc-qcom` (contents not fetched) | neither package installed for Wi-Fi purposes | no action for Wi-Fi; `soc-qcom` content UNVERIFIED (pmOS GitLab blocked) |

## 8. Do not copy blindly to guacamoleb (guacamole-specific material in these repos)

Even though G7 is the sibling board, RP contains many pieces that are guacamole-only or
guacamole-calibrated; copying them to GM1901 is wrong or unsafe:

* **Display / touch**: DSC panel driver + MSM DSI patch `0004` (3120x1440, 2 slices/packet),
  `panel-samsung-oneplus-dsc`, touch power on PM8150 **LDO17 + GPIO 119** (`s6sy761`) — GM1901 has
  a 1080x2340 panel and different touch wiring [OBSERVED: `RP:README.md:36-37,91-95`,
  `RP:docs/PLAN.md:93-101`; RP deviceinfo 3120x1440 vs G7 1080x2340 `G7:patches/device-oneplus-guacamoleb/deviceinfo:14-15`].
* **Simple-framebuffer carve-out** in RP's DTS/`patch_dtb.py` (`0x9c000000`, 1440*3120*4) — the
  size is panel-specific; G7's own patch uses 1080*2340*4 [OBSERVED:
  `G7:patches/0004-...patch:63-101`]. Do not mix.
* **Charging / fuel gauge**: SMB5 patches `0011`, `0012`, `0018`–`0024`, `simple-battery`
  4.35 V/3 A profile, bq27411 node, PD/Type-C patches, `guacamole-chgctrl` daemon and its
  systemd units. Battery limits are model/unit-specific; G7 deliberately caps 4.10 V/1 A
  [OBSERVED: `RP:device/testing/device-oneplus-guacamole/APKBUILD:108-138`, `RP:docs/PLAN.md:186-222`,
  `G7:patches/0004-...patch:79-91`, `G7:README.md:14`].
* **IPA v4.1 patches `0013`–`0016`** and the IPA DT node: that is the *cellular data* path, not
  needed for Wi-Fi; they also add SMP2P/pil_ipa regions guacamole-calibrated
  [OBSERVED: `RP:docs/PLAN.md:174-180`].
* **Audio**: TFA9874 driver patch `0007`, QUAT_MI2S patch `0008`, SLIMbus/WCD9340 routing,
  `HiFi.conf`/`guacamole.conf` UCM files — GM1901 speaker amps/rails are not verified for that
  profile [OBSERVED: `RP:device/testing/device-oneplus-guacamole/APKBUILD:89-93,207-208`].
* **Sensors / `hexagonrpcd`**: SLPI firmware `SLPI.HY.2.2-00083`, the stock-vendor sensor config
  tree, `guacamole-sensors-*.tar.gz`, registry import, mount-matrix rule, patched
  `hexagonrpcd`/`iio-sensor-proxy` — all per-unit calibration data [OBSERVED:
  `RP:device/testing/device-oneplus-guacamole/APKBUILD:140-175`, `RP:docs/PLAN.md:229-248`].
* **Alert slider, AW8697 haptics (patch `0026`), NFC node, charge-only boot, A/B boot-try
  (`qbootctl`)** — guacamole-specific or not verified on GM1901 [OBSERVED: `RP:README.md:46-50`,
  `RP:docs/PLAN.md:225-227`].
* **`qcom,msm-id` / `qcom,board-id` values**: RP injects them from `scripts/patch_dtb.py`
  (`qcom,msm-id = <0x153 0x20000>` = `<339 0x20000>`, and
  `qcom,board-id = <0x08 0x00 0x00 0x00>` for guacamole). G7's board patch uses
  `qcom,msm-id = <339 0x20000>` and `qcom,board-id = <0 0>`. The **board-id differs** — do not
  copy RP's value to GM1901 [OBSERVED: `RP:scripts/patch_dtb.py:76-78`,
  `G7:patches/0004-...patch:51-52`].
* **`/var/lib/guacamole/*` paths and `guacamole-*` udev names** are fine to mirror for our board
  under a `guacamoleb` name, but not the guacamole per-unit cached MAC/BD address state.

## 9. Not verified / open gaps

1. **postmarketOS GitLab unreachable** (anti-bot challenge): upstream pmaports device package,
   the userspace `pd-mapper` package, and `soc-qcom` contents were not inspected. The claim
   "`rc-update add pd-mapper boot` implies a pd-mapper package exists in pmaports" stays
   UNVERIFIED; our system has no such tool.
2. **RP extraction tarball not public**: RP's `wlanmdsp.mbn`/`board-2.bin` bytes could not be
   hashed; only the version string (`WLAN.HL.3.0.c8-00232…`) and the generation are known. Our
   file carries the same version string but byte equality is UNVERIFIED.
3. **`firmware-5.bin` equality** between RP (linux-firmware `20260810`) and ours (Alpine
   `linux-firmware-ath10k 20261019-r0`) is UNVERIFIED (60-byte API descriptor; both from
   linux-firmware, different packaging dates).
4. **Patch `0009` necessity for HL3.0.c8** is UNVERIFIED on our kernel: INFERRED not required
   from G7 (7.0 kernel, no ath10k patch, Wi-Fi reported working) and from the patch's own header
   (HL3.2-specific crash). The G7 claim has no logs.
5. **G7 service enablement is undocumented**: no init scripts, no `rc-update` lines. How G7's
   users actually start rmtfs/modem is unknown (INFERRED: manual `rmtfs` start and/or
   `echo start`).
6. **RP systemd wiring** for rmtfs/modem is described in prose only; no unit files in the repo.
7. **FW repo `wlanmdsp.mbn`** generation is INFERRED to be OOS11 HL3.2 (repo says OOS11; board
   data provably OOS11; size differs from the working OOS12 file); the file itself was not
   downloaded/analysed.
8. **Guacamole vs guacamoleb rail invariance** of the four WCN3990 supplies is asserted by both
   ports and matches our live DT; whether GM1901's `L1A/L7A/L2C/L11C` are electrically the same
   rails is INFERRED from the shared `sm8150-oneplus-common.dtsi` and our stock-DT comparison —
   not measured.




