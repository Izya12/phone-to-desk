# SESSION HANDOFF — OnePlus 7 GM1901 native Linux desktop

Last verified observation: **2026-11-22 09:12 local (04:12Z)** over the verified
Wi-Fi SSH path; owner physically present and logged in on the internal display.
This document is the entry point for any new session. It is maintained at every
meaningful gate. No credentials, private keys or passwords are stored here.

Read order for a new session: this file → `docs/bringup-journal.md` (tail) →
`docs/internal-display-test-plan.md` → `ONEPLUS7-LINUX-PLAN.md`. The plan's
older "current status" paragraphs are historical; the journal tail and raw
evidence win.

> **LATEST (2026-11-22 ~15:59 local):** **GATE A executed** — the M2 image
> (`f92c067e…`, 27 590 656 B) was written to `boot_a` exactly once
> (`fastboot -s 37d5a1f7 flash boot_a build\m2-dp2p\boot-m2-dp2p.img`; Sending
> OKAY, Writing OKAY, exit 0) after a fastboot pre-check that verified serial,
> slot A, `partition-size:boot_a: 0x6000000`, `product: msmnile`, image and
> DP-2p rollback hashes and battery voltage 4266 mV. The phone remains in
> **fastboot**, slot A unchanged; **GATE B (reboot + validation) is NOT
> authorized** and needs separate explicit approval (§21). The revised preflight
> before the flash passed **17/17** (battery 89 %, 24.0 °C). Battery policy is
> **≥ 60 %** (§18). The restricted passwordless pstore helper is installed (§20);
> the authorized pstore capture is **empty (0 records)**, so the freeze has no
> persistent kernel record. Rollback is unchanged: DP-2p `45055780…` (primary) →
> Candidate B `1fa6dabb…` → Stage A `3b55051b…`, one authorized `flash boot_a`
> each, never a slot switch. The display-freeze incident remains **unexplained**
> and **M2 does not fix it** (identical display kernel/config/DTB).


---

## 1. VERIFIED STATE AT 2026-11-22 09:05–09:12 local (04:05–04:12Z) — historical, superseded by §16

Snapshot taken while `boot_a` held Candidate B; `boot_a` now holds the
permanent DP-2p image (§13) and the device has booted several times since.

Device: OnePlus 7 GM1901 `guacamoleb`, serial `37d5a1f7`, SM8150, 8 cores,
7.4 GiB RAM, UFS rootfs, postmarketOS/Nura edge, OpenRC, kernel
`7.0.0-sm8150 #2` (built 2026-11-22 03:34:45Z).

| Item | Verified value |
|---|---|
| Active slot | `a` (`/proc/cmdline`: `androidboot.slot_suffix=_a`) |
| Running boot ID | `1c68d52a-c601-44a4-9d2a-76c10694a7fb` (09:38 local, after the owner's accidental power-key shutdown + restart; previous verified boot was `1fb02f28-…`) |
| Boot image in `boot_a` | **Candidate B** `boot-panel-btf.img`, SHA-256 `1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263`, 27 586 560 B — flashed 2026-11-22 08:55 local with logged fastboot success; booted 08:57. Flash read-back was never verified (no non-disruptive method). |
| Kernel payload in use | `Image-btf.gz` `e84116eba258d6cbd9ea401067d4970ec63b6007c972308d5fbcaae5b8aac0d8` (Candidate B kernel: Candidate A + `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y`) |
| Appended DTB | panel DTB `cddb43da69b446a4f7469efaca7674f8bcbbccb6f43ec16a26c765ad9e1aeba1` (99 882 B) |
| Modules | `/proc/modules` = **52**; exactly **1** `BTF mismatch` warning; **0** `failed to validate module`, **0** `Unknown symbol`, **0** `disagrees about version` |
| Rootfs modules | Stage A tree: 826 × `.ko.zst` under `/lib/modules/7.0.0-sm8150`, vermagic `7.0.0-sm8150 SMP preempt mod_unload aarch64`. **Matched tree installed 2026-11-22 09:44 local:** `/lib/modules/7.0.0-sm8150-panel` = 825 × `.ko.zst` (17.9 MiB, depmod data regenerated on-device with kmod 34.3). It is inert until the matched kernel boots (Gate M2/M3). |
| Internal display | `/dev/dri/card0`; `card0-DSI-1` `status=connected` `enabled=enabled`; `fb0` = `msmdrmfb`; mode `1080x2340`; backlight `ae94000.dsi.0` = 1023; owner visually confirmed boot animation, console and login prompt |
| Local session | `loginctl`: `c5 10000 pmos seat0 tty1 active` — owner logged in locally on the phone at 09:00 local |
| Bluetooth | `hci0` unblocked, BlueZ 5.87, QCA `crbtfw21.tlv`+`crnv21.bin` downloaded; keyboard `13:05:AA:82:0A:0C` and mouse `13:05:AA:00:08:3D` `Paired/Trusted/Connected`; `/dev/input/event1` (kbd), `event2`/`event3` (mouse + mouse-kbd); third keyboard `13:05:AA:0B:D0:20` paired, not connected |
| Wi-Fi | `wlan0` UP `10.187.1.109/24`, NetworkManager connected `Izya12_5G`; SSH over Wi-Fi works (used for this audit) |
| USB | gadget `usb0` UP `172.16.42.1/16`; USB SSH also verified this session |
| Battery | 87 % Charging at 09:05 local; **82 % Discharging at 09:31** while the USB-C Digital AV Adapter is attached (host mode — that adapter does not pass PD charging). Watch it during dock experiments. |
| Boot-deploy protection | **PRESENT**: `/etc/deviceinfo` 93 B, SHA-256 `38f45d3c30ee89e3ef72acf8890533a4ef6d762577658af202d0470cae914ec1`, contains `deviceinfo_flash_kernel_on_update="false"` and `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"`; protected DTB `/boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb` SHA-256 `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` — automatic boot flash is disabled by configuration |
| Xorg stack | installed and ready: `xorg-server 21.1.26-r0` (modesetting driver built in), `xinit`, `xterm`, `xf86-input-libinput`, `libinput`, `libepoxy`, `xkeyboard-config`, `xf86-video-fbdev`, `mesa`/`mesa-egl`/`mesa-gbm`/`mesa-gl`/`mesa-dri-gallium`; `/usr/libexec/Xorg.wrap` is setuid root, `/etc/X11/Xwrapper.config` = `needs_root_rights=yes`; **no** display manager. **Gate 4 PASSED (2026-11-22 09:19 local)**: Xorg 1.21.1.26 modesetting on `card0-DSI-1` at 1080x2340, 0 `(EE)`, owner saw a white xterm and BT keyboard/mouse worked, server exited cleanly and the console returned. **Gate 5 PASSED (2026-11-22 09:32 local)**: owner ran `startx /usr/bin/xterm -- :0 -nolisten tcp vt7` then `dbus-run-session -- xfce4-session </dev/null` in the xterm; XFCE started normally on the internal panel (panel/desktop/xfwm4), BT keyboard+mouse input worked, and logout succeeded. Some stderr warnings appeared in the xterm (not captured — reproduce with `2>&1 | tee`). Owner then accidentally short-pressed Power → clean elogind shutdown → restarted; Candidate B booted again cleanly (new boot ID above).
| XFCE packages | `xfce4`, `xfce4-session`, `xfwm4`, `xfdesktop`, `xfce4-panel`, `thunar`, `xfconf`, `xfce4-settings`, `dbus`, `dbus-x11`, `elogind`, `polkit`; `startxfce4` present |
| Display faults | `arm-smmu 15000000.iommu: Unhandled context fault` — **10 total, all in one 0.3 ms burst at t=0.873 s**, IOVA `0x9c000000`…`0x9c053100`, SIDs `0x800`/`0xc20`; **zero** after that during >9 min uptime. INFERRED (address-exact): the burst is the DPU/display-SMMU touching the bootloader `simple-framebuffer` at `/chosen/framebuffer@9c000000` (reg `0x9c000000` + `0x9a3f80`) during DRM handoff, not an ongoing fault. |
| Other boot warnings | `WARNING … drviers/clk/qcom/clk-rcg2.c:136` from `dsi_link_clk_set_rate_6g` during `guacamoleb_panel_probe` (t=0.802 s) — non-fatal, display works; `msm_dpu: no GPU device was found` (expected, no GPU driver); `pm8009 ldo2: could not find RPMh address` (pre-existing) |

## 2. HISTORICAL VERIFIED STATE (still true where not contradicted above)

* **Stage A baseline** (slot A, `ufs-production-stageA.img` `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0`, 27 570 176 B; DTB `e23b31e0…`): native Linux boot from internal UFS with `limit-hs-gear = <3>` (HS-G4 negotiation never re-enabled), working Bluetooth (GPIO46 wake IRQ removed from GENI UART13), working Wi-Fi chain MPSS → WLFW → `ath10k_snoc` → `wlan0` → NetworkManager → DHCP, working USB NCM SSH. Verified multiple times; Stage A modules are the ones currently installed under `/lib/modules/7.0.0-sm8150`.
* **Boot-deploy incident** 2026-11-21: an XFCE package transaction's mkinitfs trigger flashed a stock boot image with an unsafe DTB to `boot_a`; recovered by re-flashing the verified Stage A image. The supported mitigation (`/etc/deviceinfo` flag + protected DTB) was applied 2026-11-21 17:27Z and validated 17:31Z by a controlled `apk fix postmarketos-mkinitfs` transaction that did **not** write a boot partition (`docs/boot-deployment-policy.md`). It is still present (see §1).
* **Candidate A** (`boot-panel.img` `2139e5064bafe5e4fa9b6a7c8bff9ca0ee5cdeb412263454c0bdd4da4e254ebc`) booted 2026-11-22 08:24 — first-ever visible internal panel output; modules rejected with `failed to validate module […] BTF: -22`, so Wi-Fi/BT/HID were dead on that boot. Superseded by Candidate B.
* **Compatibility audit** (`docs/internal-display-module-audit.md`): module failure is split-BTF-only; no ABI incompatibility (exact vermagic, no `CONFIG_MODVERSIONS`/CRCs, all sampled imports resolve); `CONFIG_MODULE_ALLOW_BTF_MISMATCH` only downgrades the BTF parse failure in `kernel/bpf/btf.c` and cannot bypass vermagic/symbol/CRC/relocation/init checks.
* External HDMI under **Android/LineageOS** was 2560×1080 @ 60 Hz with the dock; under native Linux the DP path is still unvalidated (`docs/displayport/`). Type-C PD/DR_SWAP/USB2 hub/Ethernet were validated under Stage A; DP Alt Mode is advertised by the dock but `active=no` because the connector alt-mode DT nodes are absent and `mdss`/`mdss_dp` are disabled in the installed DTB (Stage A).

## 3. PREPARED BUT NOT DEPLOYED

* **Matched kernel + module set** (durable replacement for the BTF workaround):
  built 2026-11-22 09:19 and **M1 already executed 09:44 — the module tree
  `/lib/modules/7.0.0-sm8150-panel` (825 modules) is installed and verified on
  the device.** Kernel release `7.0.0-sm8150-panel`
  (`CONFIG_LOCALVERSION="-sm8150-panel"`), `CONFIG_MODULE_ALLOW_BTF_MISMATCH`
  removed, panel driver built in, same panel DTB `cddb43da…`. Boot image
  `build/matched/boot-panel-matched.img` SHA-256
  `923ae3d776e1303384458227577c2198d4f8780f0555ebc90a544c86fcbe3f12`
  (27 590 656 B) — **not flashed yet (Gate M2/M3 pending)**. Scripts:
  `tools/kernel-matched/build-matched-kernel.sh`,
  `tools/kernel-matched/authorized-flash-matched.ps1`; plan:
  `docs/matched-kernel-deploy.md`.
* **Stage A rollback image** `artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img` `3b55051b…9586c` (host copy verified; rollback = re-flash `boot_a`, never a slot switch).
* Candidate A and Candidate B boot images and the panel/module fallback images in `artifacts/internal-display/panel/` (`SHA256SUMS` there).
* Xorg/xterm and XFCE are **installed**; a manual X session is prepared but not started (Gate 4).

## 4. UNKNOWN / NOT YET VERIFIED

* Physical flash read-back of `boot_a` (Candidate B) — fastboot reported success only.
* Whether an X server actually modesets this command-mode DSI panel (Gate 4), and whether XFCE works on it.
* AMOLED `lab`/`ibb` rails are still unmodeled in DT; the panel works because the bootloader left them on. Do not assume this holds after arbitrary reboot sequences without checking.
* The `dsi_link_clk_set_rate_6g` clk-rcg2 WARNING root cause (harmless so far) and whether the SMMU burst is fully attributable to the simple-framebuffer handoff (address-exact match, but no ftrace proof).
* Whether the exposed SSH key has been rotated (it has **not**).

## 5. FAILED / DO NOT REPEAT

* fbdev/simplefb-only approach for Xorg on this panel: Xorg ran and wrote `/dev/fb0`, screen stayed frozen (command-mode AMOLED needs the DRM/DSI stack). Do not retry.
* Booting a display kernel without usable modules (Candidate A): display works but no Wi-Fi/BT/HID. Only expected if a new kernel registers its own matched modules.
* Blind re-flash/repeat experiments: anti-loop policy in `AGENTS.md` (max 2 failed hardware experiments per root cause, one variable per iteration, separate approval per flash and per reboot).

## 6. ACCESS AND RECOVERY

* Host SSH key: `.sshwork/id_ed25519` (read-only ACL; **exposed key — rotation pending**, see `docs/security/ssh-key-rotation.md`). Never print it.
* Pinned host key (verified): `SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`; pinned files `.sshwork/known_hosts.displayport` (10.187.1.109) and `.sshwork/known_hosts.usb` (172.16.42.1). `StrictHostKeyChecking=no`/`UserKnownHostsFile=NUL` are banned.
* Canonical read-only invocation:
  `ssh -i .sshwork\id_ed25519 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=.sshwork\known_hosts.displayport -o BatchMode=yes pmos@10.187.1.109 '<cmd>'`
  (USB variant: `pmos@172.16.42.1`, `UserKnownHostsFile=.sshwork\known_hosts.usb`.)
* Root on the device: `sudo` requires interactive authentication (no passwordless sudo) — plan read-only user-level diagnostics or have the owner run interactive commands.
* Flashing: fastboot over USB, owner present. `fastboot getvar` first; a long/degraded fastboot session returns `GetVar Variable Not found` and must be refreshed with `fastboot reboot-bootloader` before retrying a flash (documented ABL behaviour).
* Rollback: re-flash Stage A image to `boot_a` (owner-authorized), reboot (owner-authorized), verify boot ID, SSH, Wi-Fi/BT, battery. Never `set_active`, never touch any `_b` partition, never repartition.

## 7. OUTSTANDING SECURITY TASK

The private key printed in the 2026-11-21 transcript (`SHA256:1mwXNSl4eKH++kHu5K+L45LcQSaQxBYh7VN9WiFfOSA`) is still the only entry in `/home/pmos/.ssh/authorized_keys`. Rotation is prepared in `docs/security/ssh-key-rotation.md` but requires owner authorization (device authentication change). Do not revoke it before replacement access is proven. Key material copies are quarantined in `.sshwork/exposed-20261121/` — never copy them anywhere.

## 8. PENDING OWNER AUTHORIZATION (each is separate)

1. **Gate 5 — XFCE**: **PASSED 2026-11-22 09:32 local** (pty-backed launch; input
   and logout verified). Follow-up (optional, authorized separately): capture
   the xterm stderr text on the next XFCE run (`2>&1 | tee /tmp/xfce-session.log`).
2. **Matched kernel deploy** — `docs/matched-kernel-deploy.md`.
   **M1 DONE** (2026-11-22 09:44 local, module tree installed + verified, log
   `artifacts/kernel-matched/20261122-m1/`). **M2 attempted 09:53 and FAILED at
   the USB send stage (`no link`) — no partition write; deferred by the owner.**
   Retry only after a verified direct phone↔PC fastboot link (`fastboot devices`
   → `37d5a1f7`, all getvars answering); then M2 flash + separately authorized
   M3 reboot. Rollback: re-flash Candidate B `1fa6dabb…` (and/or Stage A
   `3b55051b…`).
   **Note:** the phone's Type-C port currently has the USB-C AV adapter/dock
   attached (`type=ama`), not the PC; `???????????? fastboot` on the host is a
   ghost.
3. **HDMI / DisplayPort staged test** (offline prepared 2026-11-22 10:05,
   **NOT deployed**): `docs/displayport/2026-11-22-dp-staged-plan.md`,
   artifacts `artifacts/displayport/20261122-dp/` —
   DP-1 `f0a926af…` / DP-2 `0aa3bc67…` DTBs and `boot-dp{1,2}-btf.img`
   (`646ce05f…` / `a33409ca…`) on the current Candidate B kernel. Preferred
   vehicle: `fastboot boot` temporary RAM boot (no partition write); DP-1
   first, then DP-2 with the dock. Each boot needs separate authorization.
3. **SSH key rotation** (device `authorized_keys` change).
4. **Power-key behaviour** (optional): a short Power press currently powers the
   system off via elogind — risky on a desktop; an authorized
   `/etc/elogind/logind.conf` change can make it ignore/suspend. Not urgent.
5. **External HDMI** (Priority 4) — needs new DT/DP work plus a modeset test;
   not yet prepared for hardware. USB host mode + dock hub enumeration already
   work (see §1).

## 9. NEXT RECOMMENDED ACTION

**HDMI milestone (owner decision: XFCE/HDMI before M2).** (a) Connect the phone
**directly** to the PC with the data cable and confirm; verify `fastboot devices`
→ `37d5a1f7` and working getvars. (b) One authorized **`fastboot boot
build/matched/boot-dp1-btf.img`** temporary RAM boot (no partition write) to
prove the DP controller probes without touching I2C4; then DP-2 with the dock.
(c) Optional in parallel: capture the XFCE stderr log (`startx` + `dbus-run-session
-- xfce4-session </dev/null 2>&1 | tee /tmp/xfce-session.log`). M2 (matched
kernel) stays deferred until a reliable fastboot link exists. Do not flash,
reboot, or change device state without explicit approval.

## 10. EVIDENCE MAP (latest first)

* `artifacts/internal-display/panel/test/owner-login-20261122-0905.txt` — owner login, sessions, input, display, Wi-Fi, modules=52.
* `artifacts/internal-display/panel/test/postboot-b-followup-20261122-085830.txt` — modules/Wi-Fi/BT/HID evidence after Candidate B boot.
* `artifacts/internal-display/panel/test/postboot-b-20261122-085758.txt`, `reboot-b-20261122-085741.{log,status}`, `flash-b-20261122-085319.{log,status}` — Candidate B flash/reboot logs.
* `artifacts/internal-display/audit/` — module ABI/BTF audit, DTB diff, config diff, module symbol audit (`SHA256SUMS`).
* `artifacts/internal-display/panel/` — candidate images, panel driver source, DTBs, build logs, `SHA256SUMS`.
* `artifacts/boot-policy/` — `/etc/deviceinfo` policy evidence (phase1/phase2), simulation, installed boot-deploy functions.
* `artifacts/recovery-20261121/`, `docs/recovery-2026-11-21-boot-a.md` — boot-deploy incident recovery.
* `docs/bringup-journal.md` tail — authoritative chronological record with timestamps and hashes.
* `artifacts/internal-display/stageA.dts` — decompiled Stage A DTB (contains `/chosen/framebuffer@9c000000`).

## 11. 2026-11-22 11:07 local — HDMI MILESTONE (temporary boot, NOT deployed)

**OBSERVED:** HDMI output through the USB-C Digital AV adapter works under
native Linux on this device for the first time.

* `fastboot boot boot-dp2p-btf.img` (SHA-256 `45055780f475…`, built on the
  current Candidate B kernel + running panel DTB + DP-2 change set + ramoops)
  → SSH up in 24 s, boot ID `ad90b71a-7399-43aa-b3ac-6d4bc954f2ed`.
* FSA4480 probed (`i2c 0-0042`), DP AUX `i2c-1` = `dpu_dp_aux`, bridges
  `aux_bridge.aux_bridge.0` + `aux_hpd_bridge.dp_hpd_bridge.0`.
* With the dock + LG HDR WFHD monitor attached: `card0-DP-1` connected,
  enabled, DPMS On, EDID 256 B read (2560x1080@60 DTD); owner confirms image
  on the monitor **and** the internal AMOLED keeps working.
* Known issues: 43 × `vblank wait timed out on crtc 0` warnings around DP
  enable (stable after); DP connector currently lists only low VESA modes
  (link-rate/mode-pruning investigation pending); the bus-powered adapter
  discharges the battery; this adapter has no Ethernet.
* Temporary RAM boot only — no partition write. The phone returns to
  Candidate B on reboot.
* Evidence: `artifacts/displayport/20261122-dp/dp2p-hdmi-evidence-20261122.txt`
  (`f363e1e4…`), images/DTBs + `SHA256SUMS` in the same directory;
  `build/matched/fastboot-boot-dp{1p,2p}-20261122-*.log`,
  `fastboot-boot-control-20261122-104647.log`.

**Pending owner decision (partition write → needs explicit authorization):**
make HDMI permanent by flashing the validated `boot-dp2p-btf.img` to `boot_a`
(fastboot link verified, slot a, battery >80 % — the gate in force at that
time; revised to ≥ 60 % on 2026-11-22, §18). Rollback = re-flash the
Candidate B image `1fa6dabb…` (or Stage A `3b55051b…`) to `boot_a` via
fastboot; never a slot switch. Alternatives: test XFCE on the HDMI monitor
first while the temporary boot is live, and/or investigate the DP link rate
before deploying.

## 12. 2026-11-22 11:27 local — XFCE on internal + external display (temporary boot)

Following the HDMI milestone, the owner started X via the known-good sequence
on the same temporary DP-2p boot. **OBSERVED:** `Xorg.0.log` reports
`Output DSI-1 using initial mode 1080x2340 +0+0` and
`Output DP-1 using initial mode 2560x1080 +1080+0` (extended desktop,
3640x2340 virtual screen); XFCE session components (xfce4-session, xfwm4,
xfconfd, xfce4-panel, xfdesktop, xfce4-power-manager) are running and the BT
keyboard/mouse works. DP link is HBR2 x2 (540 MHz x 2 lanes), so the earlier
short mode list was a stale-probe artifact: after the Xorg reprobe
`card0-DP-1/modes` offers 2560x1080 first.

* Evidence: `artifacts/displayport/20261122-dp/xorg-hdmi-20261122.log`
  (`29ebec20…`), `hdmi-xfce-evidence-20261122.txt`.
* Still temporary (RAM boot, `boot_a` = Candidate B). The only step needed to
  keep this permanently is the authorized `boot_a` flash of
  `boot-dp2p-btf.img` (`45055780…`) followed by a reboot; rollback as in §11.
* Follow-up work: Xorg dual-head layout/DPI tuning, vblank warnings, 4K mode
  exposure, and folding the DP change set into the matched-kernel image
  (`7.0.0-sm8150-panel`, M2 still deferred).

## 13. 2026-11-22 11:26 local — HDMI PERMANENTLY DEPLOYED (boot_a = DP-2p)

**OBSERVED:** owner authorized and the single write succeeded:
`fastboot flash boot_a boot-dp2p-btf.img` (`45055780…`) → `Writing 'boot_a'
OKAY`, RC 0, then `fastboot reboot`. New boot ID
`e7ccb31e-8dc5-49bc-92b0-608a0ca29bd7`, kernel `7.0.0-sm8150`,
`displayport-controller@ae90000 status = okay`, `card0-DP-1` present, FSA4480
bound (`0-0042`), `/etc/deviceinfo` unchanged (`38f45d3c…`), slot `_a`,
57 modules, battery 73 % charging.

* Log: `build/matched/flash-dp2p-authorized-20261122-112511.log`.
* HDMI/DP now survives every reboot; no temporary-boot workaround needed.
* Rollback (if ever required): `fastboot flash boot_a` with Candidate B
  `1fa6dabb…` (or Stage A `3b55051b…`); never a slot switch.
* **M2 note:** the matched-kernel image must be rebuilt with the DP-2 change
  set (panel DTB + altmode/SBU/FSA4480 + `mdss_dp` + ramoops) before deployment,
  so the matched kernel does not regress HDMI. M1 module tree stays installed.

## 14. 2026-11-22 11:31 local — permanent dual-display desktop validated

Fresh boot from the flashed `boot_a` (boot ID
`e7ccb31e-8dc5-49bc-92b0-608a0ca29bd7`) with the dock + HDMI monitor attached
(OBSERVED): `card0-DP-1` connected/enabled/DPMS On with EDID and `2560x1080`
first mode; `card0-DSI-1` connected/enabled; Xorg dual-head
(`DSI-1 1080x2340 +0+0`, `DP-1 2560x1080 +1080+0`) and the XFCE session
(xfce4-session, xfwm4, xfce4-panel) running; type-C partner AMA; boot-deploy
policy intact; battery 72 % discharging on the bus-powered dock.

* Evidence: `artifacts/displayport/20261122-dp/permanent-hdmi-xfce-evidence-20261122.txt`,
  `xorg-permanent-20261122.log` (`2cbbd22f…`).
* Known follow-ups: vblank WARNINGs around DP enable (non-fatal); dock hot-plug
  needs a userspace reprobe (X start/restart or `modetest`) before judging
  modes; Xorg layout/DPI tuning; 4K input modes exposed; HDMI audio and
  USB-peripheral behaviour on the dock not yet checked; bus-powered dock
  discharges the battery; M2 matched-kernel image must include this DP change
  set.

## 15. 2026-11-22 offline — M2 consolidated build prepared (NOT deployed)

Full detail: [m2-dp2p-consolidation.md](m2-dp2p-consolidation.md).

* **Protected baseline:** current `boot_a` = DP-2p image
  `45055780f475…` (validated HDMI + XFCE). Reference files unchanged
  (`build/matched/boot-dp2p-btf.img`, DP-2p DTBs).
* **M2 build (single kernel+modules build, offline):** pinned config
  `498c7381…` (DP-2p `config-b` + `LOCALVERSION="-sm8150-panel"` and
  `CONFIG_MODULE_ALLOW_BTF_MISMATCH` removed), clang 19.1.7/LLD 19.1.7/pahole
  1.30. Artifacts in `build/m2-dp2p/`: `Image-m2-dp2p.gz` `1ab5a8e1…`,
  `System.map` `2fde75cf…` (identical layout to the earlier matched build),
  modules 825 `.ko.zst` / depmod clean, tarballs, and the M2 boot image
  **`boot-m2-dp2p.img` = `f92c067e…` (27 590 656 B)** = matched kernel +
  validated DP-2p DTB (`8d194490…`) + Stage A cmdline/initramfs.
* **M1↔M2 module relationship (OBSERVED, not inferred):** all 825 modules are
  byte-identical to the M1 tarball already installed at
  `/lib/modules/7.0.0-sm8150-panel`; single-build BTF is used (no
  `ALLOW_BTF_MISMATCH`); vermagic `7.0.0-sm8150-panel SMP preempt mod_unload
  aarch64`.
* **DTB:** semantic compare panel→DP-2p = 9 added nodes / 2 added props /
  3 status/clock changes, all inside the DP-2p/ramoops allowlist, everything
  else identical (UFS HS-G3, BT GPIO46, WLAN, Type-C Stage A, DSI panel).
* **vblank analysis:** fbcon flush → `drm_client_modeset_wait_for_vblank`
  (skipped when a DRM master/X is present); the timeouts follow an aborted
  commit racing with a cmd-encoder disable
  (`dpu_encoder_helper_wait_for_irq: encoder is disabled … ctl_start_irq`).
  Instrumentation (drm.debug/tracepoints, no X, dock hot-plug) is the next
  non-invasive step; no invasive patch proposed.
* **Hotplug:** kernel HPD + EDID read at HPD work; modes refresh only on a
  userspace connector probe (Xorg or `modetest`), which explains the stale
  fallback mode list in console-only operation.
* **Boot-deploy:** `/etc/deviceinfo` `38f45d3c…` unchanged
  (flash_kernel_on_update=false, stage-a DTB); boot-deploy flashing stays
  disabled; `/boot` and the Stage A fallback untouched; slot B untouched.
* **Pending authorization:** one controlled `fastboot flash boot_a` of
  `boot-m2-dp2p.img` + reboot, with rollback to DP-2p `45055780…`
  (or Candidate B `1fa6dabb…`, Stage A `3b55051b…`). Not executed.
* **Incident note:** after the permanent DP-2p boot the inner display once
  stopped updating and the phone hard-reset (`androidboot.startupmode=hard_reset`;
  pstore empty); the current boot (`d7584d3c…`) works, with a single
  cmd-encoder disable race error at t≈332 s. Symptom and evidence recorded in
  `artifacts/displayport/20261122-incident/`; the M2 analysis above targets
  that class of failure.

---

## 16. 2026-11-22 13:50–14:10 local — M2 DP-2p PRE-DEPLOYMENT SAFETY REVIEW (offline + read-only; no hardware action)

Full report: [m2-preflight-review.md](m2-preflight-review.md). Evidence:
`artifacts/m2-preflight/` (device snapshots, initramfs audit, module ELF audit,
109-check verification report). Recommendation: **conditional GO** for one
controlled M2 flash test — flash and reboot each need their own authorization.

**A. Initramfs verdict — COMPATIBLE.** `boot-m2-dp2p.img` carries the Stage A
initramfs byte-identically (`6559c500…`, zstd newc cpio). It contains only 3
modules (evdev/uinput/xfs) for the old release; no early-boot script hardcodes
`7.0.0-sm8150`; the only module loads on the boot path are guarded
(`modprobe libcomposite || true`, `modprobe loop || true`, `if ! modprobe
"$type"`), and the stage-1 `load_modules` line is dead code because this
self-contained initramfs jumps to `init_2nd.sh` at `init:45`. UFS, loop, ext4,
USB gadget/NCM/DWC3, DRM and ramoops are all built into the M2 kernel (=y,
verified from the config), so rootfs discovery and the USB/Wi-Fi SSH recovery
path do not depend on initramfs modules. Empirical: this exact initramfs boots
and mounts the rootfs today.

**B. Rootfs module tree — complete and matching.** `/lib/modules/7.0.0-sm8150-panel`
= 825 `.ko.zst`, 17.9 MB, depmod regenerated on-device (kmod 34.3); the
read-only device manifest is **byte-identical to the M2 archive** (825/825
SHA-256 matches); all 825 modules carry
`vermagic=7.0.0-sm8150-panel SMP preempt mod_unload aarch64` and a `.BTF`
section. `CONFIG_MODULE_ALLOW_BTF_MISMATCH` is off, so BTF validation is a
runtime-only check (mandatory M2 validation item). Old `7.0.0-sm8150` tree
(826) untouched.

**C. Confirmed SHA-256** (re-computed): DP-2p boot `45055780…`; M2 boot
`f92c067e…`; M2 kernel `1ab5a8e1…`; DP-2p DTB `8d194490…`; module archive
`d5957374…` / `068bce88…`; Candidate B `1fa6dabb…`; Stage A `3b55051b…`;
slot-B `boot_b` `09f1d4fe…`, `dtbo_b` `9ddc90cf…`, `vbmeta_b` `b2b06153…`.
M2 embedded DTB is **byte-identical** to the validated DP-2p DTB (UFS HS-G3
`limit-hs-gear=3`, BT wcn3990/GPIO46 fix, MPSS/WLFW/Wi-Fi, DSI panel@0,
Type-C/FSA4480/DP alt-mode, DP controller okay, ramoops, Stage A cmdline and
storage layout all preserved). Config delta vs DP-2p is exactly 2 lines
(LOCALVERSION, ALLOW_BTF_MISMATCH off).

**D. Display incident — still UNKNOWN, and M2 does not fix it.** No logs exist
from the freeze window: `logbookd` crashed (DB last write `06:24:33Z`, before
the freeze boot), no journald, pstore root-only and **never** read as root — the
earlier "pstore empty" statement is invalid (permission-limited read). The reset
marker `androidboot.startupmode=hard_reset` also appears on ordinary boots, so it
does not prove a watchdog. The OpenRC watchdog service is not started and no
process holds `/dev/watchdog`, so a userspace-watchdog reset is excluded;
hardware watchdog/PMIC/SoC reset, owner-forced power-off and a display-triggered
reset remain possible. The known fbcon/vblank commit race (43 timeouts in the
DP-2p temporary session, cmd-encoder disable error in the post-incident boot)
makes display involvement plausible but unproven. M2 has identical display code,
config and DTB → it cannot be credited with a fix. Bounded monitoring is
proposed in the review (§7).

**E. Device/battery at audit time** (read-only 08:58–09:05Z): boot `82a129c6…`
(kernel `7.0.0-sm8150`), slot `a`, serial `37d5a1f7`, OnePlus 7/`guacamoleb`;
battery 65→68 % (net-charging: charger online 4.93 V/97 mA, PD 5 V/3 A),
24.0 °C; CPU ≤39.6 °C; UFS HS-G3 no errors; only SSH peer = audit host; no other
agent. `boot_a` still DP-2p; boot-deploy protection intact; no competing flash.
The 80 % gate quoted here was **revised by the owner to ≥ 60 % on 2026-11-22**
(§18); a fresh measurement is still required immediately before any flash.

**F. Next action (needs owner authorization):** one controlled
`fastboot flash boot_a boot-m2-dp2p.img` then one separately authorized reboot,
with a fresh battery check ≥ 60 % + stable voltage + safe temperature, direct
fastboot link verified, image and rollback hashes re-checked, monitoring armed,
rollback = re-flash DP-2p `45055780…` (or Candidate B / Stage A), never a slot
switch. Stop and roll back on the first failed check; no automatic second boot
experiment.


---

## 17. 2026-11-22 14:20–14:35 local — M2 FINAL PREPARATION (read-only; NOT authorized, NOT executed)

Runbook for the future controlled test: [m2-deployment-runbook.md](m2-deployment-runbook.md)
(GATE A flash / GATE B reboot / GATE C core validation / GATE D dock+displays /
GATE E monitoring). Still **no flash and no reboot**: each gate needs its own
owner authorization.

**GATE-A preflight: 15/15 PASS** (`artifacts/m2-preflight/gate-a-preflight-20261122.txt`):

* Wi-Fi SSH and USB SSH both reachable; `usb0` 172.16.42.1, host
  `UsbNcm Host Device #2` 172.16.42.2 → **direct PC cable, no dock** (Type-C
  partner is not the AMA dock, no DP/hub devices, DP-1 disconnected).
* Battery **78 % and rising** (65→68→74→76→78 % this session), charger
  `online=1` "Charging" 4.93 V, battery 24.0 °C. Owner-presence: local `tty1`
  session `c15` on seat0 logged in at t≈2259 s is consistent with the owner at
  the device, but physical presence remains an owner-confirmed step.
* Identity/slot: serial `37d5a1f7`, OnePlus 7/`guacamoleb`, slot `_a`,
  kernel `7.0.0-sm8150`, DP controller `okay` (DP-2p image still in `boot_a`),
  `boot_a` = 196 608 sectors = 100 663 296 B, UFS `limit-hs-gear=3`.
* Protected artifacts: **14/14 SHA-256 match**
  (`artifacts/m2-preflight/baseline-manifest-20261122.txt`), incl. M2
  `f92c067e…`, DP-2p `45055780…`, Candidate B `1fa6dabb…`, Stage A
  `3b55051b…`, slot-B backups. Device module tree re-checked against the M2
  archive (825/825 byte-identical, second independent snapshot).
* No competing agent/operation: only the audit host's SSH peers, no X.

**Crash diagnostics:** host-side capture tooling written and self-tested —
`tools/m2/capture-dmesg.ps1` (UTC-timestamped, reboot-detecting, reconnect) and
`tools/m2/capture-heartbeat.ps1` (5 s heartbeat). `tools/m2/root-pstore-capture.sh`
is prepared for a **one-command owner run** (interactive sudo): pstore is
root-only and `sudo` is interactive for `pmos`, so no root read has been done
yet. Ramoops is registered (`0x400000@a9800000`) and nothing is cleared.

**New incident evidence (OBSERVED):** the DPU cmd-encoder error
(`dpu_encoder_helper_wait_for_irq … encoder is disabled id=33`) recurred on the
current healthy boot at t≈2248.9 s, right after a BT HID reconnect, and the
system stayed fully alive — so that error alone is **not** sufficient to explain
the freeze. The freeze cause remains unknown and **M2 is not a fix**.

**Remaining blocker:** explicit owner authorization for GATE A (single
`fastboot flash boot_a build/m2-dp2p/boot-m2-dp2p.img`) — plus the owner's
confirmation of physical presence and, if desired, the root pstore read before
the write. Everything automatable is green.

---

## 18. 2026-11-22 15:05 local — OWNER POLICY UPDATE: battery minimum 80 % → 60 % (no flash/reboot)

Owner decision: the minimum battery capacity for controlled hardware operations
is **≥ 60 %** (previously 80 %). Applied to the M2 deployment preflight and the
current documentation:

* `tools/m2/preflight-gate.ps1`: check renamed to `battery >= 60 % (owner
  policy)`, plus new checks for **battery voltage stability** (no drop
  > 150 mV in the 10 s sample, > 3.3 V) and **safe battery temperature**
  (10–45 °C, twice sampled).
* `docs/m2-deployment-runbook.md`: policy block added to §0 and the GATE A
  precondition; monitoring stop criteria now include capacity < 60 %.
* `docs/m2-preflight-review.md`: battery gate and GATE A precondition updated.
* `AGENTS.md` was checked: it requires a "fresh battery reading" but does not
  define a numeric threshold, so it needed no edit.
* Unchanged and still mandatory: SHA-256 verification of M2 + rollback images,
  device identity (`37d5a1f7`), active slot A, rollback readiness, strict
  Android slot-B protection, no slot switch.

Policy stop conditions (checked before the write and during monitoring): stop if
capacity drops below **60 %**, voltage becomes unstable, or temperature leaves
the safe range.

Revised preflight re-run at the moment of this update (full output in
`artifacts/m2-preflight/gate-a-preflight-20261122.txt`): **17/17 checks PASS**;
battery is far above the new floor and the charger is connected. GATE A (flash) and GATE B (reboot)
remain **not authorized**; no hardware action was taken.

---

## 19. 2026-11-22 15:15–15:40 local — restricted passwordless sudo prepared (OFFLINE ONLY; NOT installed, NOT authorized)

Owner asked for least-privilege passwordless sudo for diagnostics (starting with
pstore/ramoops) without `NOPASSWD: ALL` and without handling the password.
Full design, boundaries, risks and procedure: [sudo-diagnostics-policy.md](sudo-diagnostics-policy.md).

- **Current privilege analysis (OBSERVED, read-only):** active sudo is
  **sudo-rs 0.2.15** (`/usr/bin/sudo`, setuid; packages `sudo-rs-0.2.15-r0` +
  `postmarketos-base-sudo-rs-79-r0`; classic sudo not installed). `/etc/sudoers`
  is `0440 root:root 503 B` from `postmarketos-base-sudo-rs` and contains
  `@includedir /etc/sudoers.d` (upstream pmOS template); `/etc/sudoers.d` is
  `0755 root:root`, empty. `pmos` is in `wheel`, but the policy targets `pmos`
  explicitly. `sudo -n` still fails → no change was made.
- **Prepared helper:** `tools/m2/pstore-export-ro` (3156 B,
  `c347e53b…d188c`), installed target `/usr/local/sbin/pstore-export-ro`
  root:root 0755. No arguments (exit 2 otherwise), fixed `/bin/*` paths, `set -f`,
  `cd /`, reads **only** `/sys/fs/pstore` + stat metadata/clock, never
  clears/writes, output is a `PSTORE-EXPORT-RO v1` line archive with per-record
  size/SHA-256 and byte-exact base64.
- **Prepared policy:** `tools/m2/sudoers/90-pmos-agent-diagnostics` (831 B,
  `86f9a8d3…08b8`), installed `/etc/sudoers.d/90-pmos-agent-diagnostics`
  root:root 0440, content exactly
  `pmos ALL=(root) NOPASSWD: /usr/local/sbin/pstore-export-ro ""`.
  No shell, interpreter, package/service manager, wildcard or file-modifying
  command; `""` = no arguments.
- **Verification (arm64 Alpine + the same sudo-rs 0.2.15, pmOS sudoers reproduced):**
  `visudo -c -f` and `visudo -c` → parsed OK; the allowed command runs as `pmos`
  via non-tty `sudo -n`; argument/shell/`cat /etc/shadow` all denied; `sudo -n -l`
  shows exactly the one entry; installer is idempotent; uninstaller removes the
  grant and `visudo -c` stays OK. Fake binary pstore records (NUL, 8 KiB random,
  empty, symlink) captured and verified byte-exactly by
  `tools/m2/verify-pstore-capture.py`. Evidence:
  `artifacts/m2-preflight/container-test*/`.
- **Artifacts:** generator `tools/m2/build-installer.py`; self-contained installer
  `tools/m2/install-pstore-helper.sh` (11152 B, `6494f747…2207c`, embeds helper +
  drop-in, hash-verifies into a root-only temp dir, checks `/etc/sudoers`
  includedir and parent-dir ownership/permissions, runs visudo + positive/negative
  tests, rolls back on failure); host wrapper `tools/m2/install-pstore-helper.ps1`;
  uninstaller `tools/m2/uninstall-pstore-helper.sh`; capture/verify
  `tools/m2/collect-pstore.ps1` + `tools/m2/verify-pstore-capture.py`.
- **M2 runbook updated:** crash-diagnostics step now prefers
  `sudo -n pstore-export-ro` via `collect-pstore.ps1` once the helper is approved
  and installed, with the interactive capture as fallback.
- **Live phone untouched (OBSERVED):** `/usr/local/sbin` absent, drop-in absent,
  `/etc/sudoers` unchanged (0440/503 B, mtime 2026-11-15), boot_id unchanged, no
  reboot. Evidence: `artifacts/m2-preflight/device-unmodified-20261122.txt`.
- **Authorization needed:** explicit owner approval to install the helper and the
  sudoers drop-in. Passwordless sudo is **not** flash authorization — GATE A and
  GATE B remain separately authorized. Future expansion (boot_a hash, dmesg
  export, DRM debugfs, UFS health helpers) is proposed only, not implemented.

---

## 20. 2026-11-22 15:41–15:45 local — restricted helper INSTALLED; pstore captured (0 records); preflight re-run

Owner authorized and installed the restricted passwordless diagnostic helper
(design/review: [sudo-diagnostics-policy.md](sudo-diagnostics-policy.md) §11).

- **Installed (OBSERVED):** `/usr/local/sbin/pstore-export-ro` (755 root:root,
  3156 B, `c347e53b…d188c`) and `/etc/sudoers.d/90-pmos-agent-diagnostics`
  (440 root:root, 831 B). `visudo -c -f` / `visudo -c` parsed OK; install-time
  functional tests passed; `/usr`, `/usr/local`, `/usr/local/sbin` root:root 0755.
  pmos policy is now `(ALL) ALL` (pre-existing wheel rule, still password-gated:
  `sudo -n /bin/true` fails) plus
  `(root) NOPASSWD: /usr/local/sbin/pstore-export-ro ""`.
- **Independent re-verification (read-only):**
  `artifacts/m2-validation/helper-install-verify-20261122.txt` — helper hash
  matches, `sudo -n /usr/local/sbin/pstore-export-ro` runs without a password,
  and argument/shell/`cat /etc/shadow`/`ls /root` are all denied (rc=1).
- **Wrapper bug fixed:** `ssh -t`'s normal "Connection to … closed" stderr line
  aborted the PowerShell wrapper after a successful install (PowerShell 5.1 +
  `$ErrorActionPreference=Stop`). The wrapper now uses `Continue` + exit-code
  checks and a `finally` cleanup; syntax-checked. Staged `/tmp/m2-install-*.sh`
  files were removed during verification.
- **pstore capture (OBSERVED, read-only):** `artifacts/m2-validation/pstore-20261122-154229.txt`
  → `TOTAL_FILES 0`, `TOTAL_BYTES 0`; `verify-pstore-capture.py` → `VERIFY PASS`.
  Ramoops is registered but holds **no records**, so no pre-reset kernel log
  exists for the display-freeze incident; the freeze remains UNKNOWN. Nothing was
  cleared (read-only helper).
- **GATE-A preflight re-run (2026-11-22T10:44:33Z,
  `artifacts/m2-preflight/gate-a-preflight-20261122-after-helper.txt`):**
  **17/17 PASS** — battery 89 %, 24.0 °C, voltage stable, slot `_a`, serial
  `37d5a1f7`, `boot_a` 100 663 296 B, DP controller okay, UFS HS-G3, 14/14
  protected hashes, 2 SSH peers (owner sessions). Device still booted in Linux;
  `boot_a` untouched.
- **Still required:** explicit owner authorization for GATE A (one `boot_a`
  flash) and the physical switch to fastboot; GATE B (reboot) separately.
  Passwordless sudo is not flash authorization.

---

## 21. 2026-11-22 15:56–15:59 local — GATE A EXECUTED: M2 flashed to `boot_a` (one operation, exit 0)

Owner confirmed GATE A authorization and placed the phone in fastboot manually.
Exactly one flash was executed; **no retry**, no slot switch, no other partition
touched; device left in fastboot (GATE B not authorized).

Pre-flash verification (all PASS, evidence
`artifacts/m2-validation/gate-a-fastboot-precheck-20261122.txt`):

| Check | Value |
|---|---|
| `fastboot devices` | `37d5a1f7  fastboot` (only device) |
| `getvar current-slot` | **a** |
| `getvar partition-size:boot_a` | `0x6000000` = 100 663 296 B |
| `getvar partition-type:boot_a` | raw |
| `getvar product` | `msmnile` (SM8150) |
| `getvar unlocked` | yes |
| `getvar battery-voltage` | **4266 mV** (safe; `battery-soc`/`battery` not exposed in fastboot) |
| battery/temperature (last Linux measurement, 10:44Z) | capacity 89 %, 24.0 °C, charger online, voltage stable 4.31→4.29 V |
| M2 image SHA-256 (recomputed) | `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95` (27 590 656 B) — matches authorized value |
| DP-2p rollback image | `build/matched/boot-dp2p-btf.img`, 27 586 560 B, SHA-256 `45055780…035df2` — matches rollback baseline |

Executed command (exactly once), full output and exit status in
`artifacts/m2-validation/gate-a-flash-20261122.txt`:

```
fastboot -s 37d5a1f7 flash boot_a build\m2-dp2p\boot-m2-dp2p.img
Sending 'boot_a' (26944 KB)                        OKAY [  0.690s]
Writing 'boot_a'                                   OKAY [  0.145s]
Finished. Total time: 0.867s
exit_status=0
```

Post-flash fastboot state (still in fastboot; evidence
`artifacts/m2-validation/gate-a-postcheck-20261122.txt`): device `37d5a1f7`
present, `current-slot: a` (unchanged), `partition-size:boot_a: 0x6000000`,
`product: msmnile`. No `set_active`, no erase, no other partition write.

Not verifiable in fastboot: read-back hash of `boot_a`. Read-back verification
becomes possible after GATE B boot (Linux + the restricted helper; a
`boot-a-hash-ro` helper is proposed but not yet approved/implemented), or via
`fastboot` if the bootloader exposes it (it does not for this ABL).

Rollback remains available, unchanged: re-flash DP-2p `45055780…` (primary),
then Candidate B `1fa6dabb…`, then Stage A `3b55051b…` — each as one authorized
`flash boot_a`, never a slot switch.

Next: separate explicit **GATE B** authorization to reboot and validate
(kernel, rootfs, modules, USB, Wi-Fi, BT, then the dock/DSI/DP/XFCE gates).

---

## 22. 2026-11-22 16:01–16:05 local — FIRST M2 BOOT: GATE C PASS

The owner rebooted the phone manually (GATE B physical action; no agent reboot
command, no retry). The phone came back on USB NCM and, a little later, Wi-Fi.
Full evidence: `artifacts/m2-validation/gate-c-first-boot-20261122.txt`,
`gate-c-refined-20261122.txt`.

**Boot identity (OBSERVED):**

| Item | Value |
|---|---|
| boot_id | `919c2b43-9351-44d0-8d74-9f172767eddd` (new) |
| kernel | **`7.0.0-sm8150-panel #5 SMP PREEMPT Sun Nov 22 06:56:08 UTC 2026`** — the M2 matched kernel |
| serial / slot | `37d5a1f7` / `_a` |
| rootfs | `/dev/loop0p2` ext4 rw on `/`, `/dev/loop0p1` ext2 on `/boot` |
| uptime at check | ~88 s, then ~133 s |

**GATE C checks (all PASS):**

* **Kernel/rootfs/modules:** running tree `/lib/modules/7.0.0-sm8150-panel` has
  **825** modules; `modinfo -F vermagic hid_generic` = `7.0.0-sm8150-panel SMP
  preempt mod_unload aarch64`; no module load/version/unknown-symbol errors;
  57 modules loaded.
* **USB recovery:** gadget NCM up (`usb0` 172.16.42.1), USB SSH works
  (`pmos@172.16.42.1`, kernel `7.0.0-sm8150-panel`); host sees
  `UsbNcm Host Device #2` Up.
* **Wi-Fi:** `wlan0` connected to `Izya12_5G`, `10.187.1.109/24`, default route;
  Wi-Fi SSH works again.
* **Bluetooth:** `hci0` UART `UP RUNNING`, no errors, `bluetoothd` running,
  rfkill unblocked (no peripherals connected yet).
* **Display:** DPU bound, `card0-DSI-1 connected`, DPMS On, backlight 1023;
  `card0-DP-1 disconnected/disabled` (dock not attached).
* **UFS:** `host0` present; DT `limit-hs-gear=3` preserved.
* **Faults:** `kernel panic = 0`, `Oops/BUG = 0`, `call trace = 0`,
  `dpu_encoder_helper_wait_for_irq = 0`, `vblank timeout = 0`, `[drm:...]` error
  = 0. The 10 `arm-smmu ... Unhandled context fault` lines at t≈0.88 s are the
  **same boot-handoff pattern as the DP-2p baseline** (iova 0x9c000000
  framebuffer), not a new regression.
* **Power:** capacity 90 %, `Charging`, 4.34 V, battery 24.0 °C, CPU max 43.4 °C,
  charger online.
* **Services:** OpenRC default runlevel all `started` (sshd, networkmanager,
  wpa_supplicant, bluetooth, chronyd, etc.); no Xorg/XFCE session running yet.
* **Protection intact:** `/etc/deviceinfo` `38f45d3c…`,
  `flash_kernel_on_update="false"`. `/boot` still holds the older
  vmlinuz/initramfs/boot.img (expected: M2 was flashed directly to `boot_a`;
  boot-deploy on update remains disabled).
* **Restricted helper:** still installed and working after reboot
  (`sudo -n pstore-export-ro` → `PSTORE-EXPORT-RO v1`, 0 records, no password).
  pstore is empty after this boot too.

**GATE C verdict: PASS** — M2 boots on the expected matched kernel with rootfs,
modules, USB recovery, Wi-Fi and Bluetooth working; no new display/UFS fault
signature.

**Next:** GATE D (owner connects the USB-C dock/HDMI and the desktop session;
DSI + external DP + XFCE) needs the owner's physical action and explicit
authorization; GATE E monitoring is running. No further flash/reboot without a
new explicit authorization. Rollback unchanged: DP-2p `45055780…`.

---

## 23. 2026-11-22 16:07–16:20 local — dock/HDMI connected; XFCE autostart prepared (root step pending)

Owner connected the USB-C dock + HDMI monitor and asked for XFCE autostart.

**Dock/display state (OBSERVED over Wi-Fi SSH; USB NCM is gone while the dock
occupies the port):**

* `card0-DSI-1 connected/enabled/DPMS On` (1080x2340).
* `card0-DP-1 connected/enabled/DPMS On`, 12 modes (EDID max 1024x768 via the
  `343c:0000 USB Type-C Digital AV Adapter`; GenesysLogic hubs visible).
* USB SSH is unavailable while the dock is attached; Wi-Fi SSH
  (`pmos@10.187.1.109`) works.

**Installed GUI stack (OBSERVED):** `xfce4` 4.20, `xorg-server` 21.1.26,
`xinit`, `xterm`, `xf86-video-fbdev` **and** `modesetting_drv.so`,
`dbus-run-session`; **no display manager** (lightdm/greetd/sddm absent);
`/etc/inittab` has BusyBox `getty` on tty1–tty6; util-linux `/sbin/agetty`
with `-a/--autologin` is available.

**Autostart design (prepared; details `docs/desktop-autostart.md`):**

* `/etc/inittab` tty1 → `agetty -a pmos -J tty1 38400 linux` (BusyBox getty has
  no autologin option; agetty does; `/bin/login -f` supports it).
* User files deployed (no root needed): `~/.profile` (start X only on
  `/dev/tty1`, with `~/.xfce-autostart-disabled` escape hatch and a fallback
  shell on failure), `~/.xinitrc` (**xterm-pty wrapper** — the plain
  `startxfce4` path reproduced the 09:25 SIGTTIN stop; the xterm + `</dev/null`
  pattern is the proven Gate 5 launch), `~/.xfce-session`
  (`dbus-run-session -- xfce4-session </dev/null`).
* Deploy script `tools/m2/deploy-xfce-user-files.ps1` ran successfully: three
  files written, hashes verified on the device.
* A trial `startx` over SSH was correctly refused by `Xorg.wrap` ("Only console
  users are allowed to run the X server"), so the real test is the console
  autologin path.
* Root step (owner, interactive password) prepared:
  `tools/m2/install-xfce-autostart-root.ps1` → stages
  `install-xfce-autostart-root.sh` (`161db19d…`), backs up `/etc/inittab`,
  replaces only the tty1 line, verifies all other inittab lines unchanged,
  `kill -HUP 1`, then polls and prints a verification report (Xorg/XFCE
  processes, no `T`-state, DSI+DP enabled, `xset q`, Xorg `(EE)` count, backup
  presence). Any failure restores the backup and re-signals init.
* **Not yet executed:** the root step needs the owner's sudo password, and the
  `kill -HUP 1` starts XFCE on tty1 immediately. Rollback/escape hatches are in
  `docs/desktop-autostart.md`. No reboot/flash was performed; M2 kernel remains
  `7.0.0-sm8150-panel`.

---

## 24. 2026-11-22 16:15–16:20 local — XFCE AUTOSTART ACTIVE; GATE D PASS (DSI + external DP + XFCE)

Owner ran the root step (interactive password). Evidence:
`artifacts/m2-validation/xfce-autostart-install-20261122-161532.log`,
`xfce-autostart-verify-20261122-*.txt`, `gate-d-xfce-20261122.txt`.

**What is active now:**

* `/etc/inittab` tty1: `tty1::respawn:/sbin/agetty -a pmos -J tty1 38400 linux`;
  backup `/etc/inittab.bak-xfce-20261122-111538`; every other inittab line
  verified unchanged by the installer.
* `~/.profile` starts `startx` only on `/dev/tty1`; `~/.xinitrc` uses the
  xterm-pty wrapper; `~/.xfce-session` runs
  `dbus-run-session -- xfce4-session </dev/null`.
* The SIGHUP-init reload started the session without a reboot, proving the same
  path a boot takes (agetty autologin -> login shell -> .profile -> startx).

**GATE D evidence (OBSERVED):**

| Check | Value |
|---|---|
| XFCE processes | `xfce4-session`, `xfwm4`, `xfce4-panel`, `xfdesktop`, `xfsettingsd`, `xfce4-power-manager`, `tumblerd`, `xterm` — all running |
| Stopped (`T`) GUI processes | **0** (SIGTTIN avoided by the xterm-pty wrapper) |
| Xorg | `/usr/libexec/Xorg :0 -nolisten tcp vt1`; `modeset(0)` driver; no fatal `(EE)` |
| Xorg `(EE)` lines | 4, all `BT5.2 Mouse: client bug: event processing lagging behind by 21–70 ms` (input lag warnings, not failures) |
| DSI-1 | connected / enabled / DPMS On / `1080x2340` |
| DP-1 | connected / enabled / DPMS On / **`2560x1080`** (external ultrawide monitor via dock) |
| X responsiveness | `DISPLAY=:0 xset q` works (`xdpyinfo`/`xrandr` not installed) |
| Session/seat | loginctl `c722 pmos seat0 tty1 active`, seat0 `CanGraphical=yes` |
| Kernel faults | panic/Oops/call-trace = 0; vblank timeouts = 0; `[drm:]` errors = 1 — the known `dpu_encoder_helper_wait_for_irq … encoder is disabled id=33` at **t=332 s, i.e. before X started** (dock hotplug), with **no freeze** |
| SMMU | 10 context faults at t≈0.88 s — unchanged boot-handoff baseline |
| Power | 87 %, **Discharging** (the `343c:0000` dock/AV adapter does not pass PD charging), 3.83–3.86 V, battery 24 °C, CPU ≤46 °C |

**Operational notes:**

* USB NCM to the PC disappears while the dock occupies the USB-C port; use
  Wi-Fi SSH (`10.187.1.109`). The USB SSH path returns when the dock is removed.
* The xterm window is the session holder (cosmetic; XFCE windows cover it).
* Disable autostart: `touch ~/.xfce-autostart-disabled`; temporary console:
  `Ctrl+Alt+F2`. Full revert:
  `cp -p /etc/inittab.bak-xfce-20261122-111538 /etc/inittab && kill -HUP 1`.
* The unresolved display-freeze incident still applies: the dock/DP path is the
  same stack, and the pre-X DPU error above recurred **without** a freeze
  (further evidence the error alone is insufficient). M2 does not fix it.
* Monitoring continues: `artifacts/m2-validation/m2-boot1-dmesg-stream.log`,
  `m2-boot1-heartbeat.log` (5 s heartbeat, reboot detection).
* No reboot or flash was performed in this step; M2 kernel
  `7.0.0-sm8150-panel` still running.

---

## 25. 2026-11-22 16:21 local — owner confirms desktop works; stable state recorded

Owner: "Всё работает хорошо" (visual desktop + input confirmed on the external
monitor and the phone). Read-only snapshot at 11:21:06Z
(`boot_id 919c2b43…`, uptime 1193 s):

| Item | Value |
|---|---|
| kernel | `7.0.0-sm8150-panel` (M2) |
| Xorg / XFCE | up; **0** stopped GUI processes; session `c722 pmos seat0 tty1 active` |
| Displays | DSI-1 connected, DP-1 connected, DP mode **2560x1080** |
| Kernel faults | panic/Oops/call-trace = 0; vblank timeouts = 0; `[drm:]` errors = 1 (the known `dpu_encoder_helper_wait_for_irq … id=33` at t=332 s, dock hotplug, **before X**, no freeze); SMMU = 10 boot-handoff baseline |
| Power/thermal | 85 %, Discharging (dock does not pass PD), 3.81 V, battery 24 °C, CPU max 51.1 °C, load 0.30 |

**Persistent changes on the device (all reversible):**

1. `/etc/inittab` tty1 → `agetty -a pmos -J tty1 38400 linux`
   (backup `/etc/inittab.bak-xfce-20261122-111538`).
2. `~/.profile`, `~/.xinitrc`, `~/.xfce-session` (deployed with hashes; see
   `docs/desktop-autostart.md`).
3. Restricted pstore helper + sudoers drop-in (installed earlier, §20).

**Nothing else changed:** no packages installed for the desktop, no flash/reboot
in the autostart step, M2 `boot_a` image and slot A untouched, slot B untouched,
`/etc/deviceinfo` intact.

**GATE status:** A (flash) PASS, B (reboot) PASS by owner action, C (kernel/rootfs/
modules/USB/Wi-Fi/BT) PASS, D (dock + DSI + external DP + XFCE autostart) PASS.
**GATE E (long-run stability) is in progress** — dmesg stream + 5 s heartbeat are
still capturing (`artifacts/m2-validation/m2-boot1-*.log`). The display-freeze
incident remains unexplained and M2 does not fix it; the DPU error recurred
pre-X without a freeze.

**Rollback / escape hatches:** `touch ~/.xfce-autostart-disabled`;
`Ctrl+Alt+F2`; full revert
`cp -p /etc/inittab.bak-xfce-20261122-111538 /etc/inittab && kill -HUP 1`;
kernel rollback = DP-2p `45055780…` -> Candidate B -> Stage A, single authorized
`flash boot_a`, never a slot switch.

---

## 26. 2026-11-22 17:25+ local — PHASE 5: Debian 13 arm64 migration, offline preparation (GATE 0 in progress)

Owner-approved direction: **native Debian 13 (trixie) arm64 userspace with the
existing M2 kernel, systemd, and eventually XFCE**, replacing Alpine/pmOS. This
phase is **offline only**: no device write, no reboot, no flash, no slot change.
The phone is untouched; read-only SSH only (firmware tree + public key pulled).

Documents (new): `docs/debian-migration/` —
`feasibility.md`, `kernel-systemd-audit.md`, `qualcomm-services.md`,
`desktop-anydesk.md`, `reversible-test-plan.md`, `_established-facts.md`
(`rootfs-storage-plan.md` still pending).

**Kernel verdict (OBSERVED):** the device's `/proc/config.gz` is **byte-identical**
to the audited `build/m2-dp2p/config-m2-dp2p.aarch64` (SHA-256 `498c7381…`), so the
audit describes the running kernel. systemd 257 requirement matrix: **PASS 40,
PASS\* 2, MARGINAL 2, N/A 3, FAIL 0**. cgroup v2 is unified and live
(`cpuset cpu io memory hugetlb pids`, all `/proc/cgroups` hierarchy=0,
`nsdelegate`). **No kernel rebuild and no config change are required.**
Runtime Debian/systemd boot remains UNTESTED until a Gate-2/3 hardware test.

**Staged acceptance (owner decision):** STAGE 1 minimal Debian (systemd PID 1,
rw root, initramfs handoff, USB NCM SSH, matched modules, basic networking/
logging) → STAGE 2 hardware (rmtfs/qcom_pd_mapper/tqftpserv, Wi-Fi, BT, DSI/DP,
charging/thermal) → STAGE 3 desktop (Xorg/XFCE) → STAGE 4 applications
(AnyDesk). Gates **GATE 0 offline → GATE 1 stage image on phone → GATE 2 one
temporary `fastboot boot` → GATE 3 system/storage/SSH → GATE 4 hardware/
desktop/apps → GATE 5 permanent (separately authorized)**. Each gate is a
separate owner authorization.

**Chosen storage architecture:** Debian lives as a sparse ext4 image file
`/var/lib/debian/debian-root.img` on the existing pmOS root ext4 (207 GB free),
mounted through a nested loop by a **wrapper initramfs** (`rdinit=/init.debian`,
original `/init` preserved byte-identically, fallback = original pmOS path).
Placing that file **is a modification of the live rootfs** and therefore needs
its own GATE 1 approval; it is reversible by deleting the file. No repartition.
Nested-loop finding (OBSERVED): a read-only outer mount forces the inner loop
read-only, so the wrapper must mount `loop0p2` **read-write**; evidence in
`artifacts/debian-migration/lead-nested-loop-test-20261122.txt`.

**Candidate boot image (current, wrapper frozen):** `build/debian-rootfs/boot-debian-test.img`,
25 808 896 B, SHA-256 `9062023E3698B50FC24460BCAB0036890A3F7FBBF49FE2F0F663F901DF28A49A`
(18:24:19 local; supersedes the 18:20:47 `d8391598…` build). Independently verified
by the validator: BOOT‑1…BOOT‑8 PASS (v0/page 4096 appended‑DTB geometry, kernel
part = M2 `Image.gz` `1ab5a8e1…`, DTB `8d194490…`, ramdisk zstd `dcaa9f49…`,
cmdline `… rdinit=/init.debian debian.boot=1 debian.image=/var/lib/debian/debian-root.img panic=30`,
single `root=`/`init=`, section end exact, size within `boot_a`), and WRAP‑1…WRAP‑10
ALL PASS on wrapper SHA‑256 `9e946b2b…` (740 lines): true read-only diagnostic mode
(`losetup -r` + `mount -o ro` on both layers), fatal outer‑mount preservation,
11/11 strict pre‑switch_root preconditions, rollback in the owner‑specified order
with per‑step verified state, `exec /init` only after verified cleanup, bounded
recovery (no retry loop), CASE A/B documented. Same image **without** the marker
boots pmOS unchanged (control).

**Transplanted offline (OBSERVED):** the proven 825-module tree
(`7.0.0-sm8150-panel`, `.ko.zst`, vermagic verified) and the device-verified
`/lib/firmware` tree (91 entries, 87.05 MB incl. `qca/` BT rampatch/NVM,
`ath10k/WCN3990`, `qcom/sm8150`, `regulatory.db`) are now on the host under
`artifacts/` and `build/`; both are baked into the Debian image. No Debian
kernel, `linux-image-*`, `flash-kernel` or `firmware-*` packages are installed.

**STAGE 1 Debian image (FROZEN, OBSERVED):** `build/debian-rootfs/debian-root1.img`
— logical 8 589 934 592 B (8 GiB), **SHA-256
`2f85a77b26d056b8317e08f2f0ffd722fa80fff97a659e2a71e3efe1e4263854`**, host-allocated
≈ 557 MB (sparse, NTFS ratio 15.4:1; re-hash independently confirmed by the lead).
`rootfs.tar` SHA-256 `cde7da84…49c3`. Build metadata validation **PASS=63 FAIL=0**,
including: 194 packages, arm64, glibc + `libsystemd.so.0` + aarch64 loader, 825
`.ko` (no `.ko.zst`) with depmod metadata and vermagic
`7.0.0-sm8150-panel SMP preempt mod_unload aarch64`, firmware 91 entries /
SHA256SUMS 91/91, `dpkg --audit` clean, `/boot` empty, no `linux-image`/
`flash-kernel`/bootloader binaries, `/etc/machine-id` empty, user `pmos`
uid/gid 10000, `authorized_keys` 0600 public-key only, **no baked host keys**,
**no NOPASSWD sudo**, **no tty1/serial autologin**, default `multi-user.target`,
`/etc/fstab` root `/dev/loop1`, setuid/`/etc/shadow` metadata OK, `e2fsck -fn`
clean twice, chroot into the image works, and the image SHA is unchanged by
read-only validation (frozen). `set-owner-password.sh` is the owner-run offline
helper that sets the `pmos` password into the image without storing it in the
repo.

**AnyDesk 8.1.1 arm64 (OBSERVED, offline):** incompatibility with trixie is
**metadata-only** — `libgcc1`, `libglib2.0-0`, `libgtk-3-0` are pre-`t64` names;
Debian 13's `Provides` (`libgcc-s1`, `libglib2.0-0t64`, `libgtk-3-0t64`) satisfy
them, all 34 NEEDED SONAMEs resolve, ABI floor ≤ trixie. No `--force-depends`,
dummy package or binary patch is needed or acceptable. **Incoming sessions are
PLAUSIBLE, NOT PROVEN.** AnyDesk is STAGE 4 and never a first-boot blocker.

**Qualcomm services (OBSERVED):** Debian trixie already ships `rmtfs`/`tqftpserv`
with the correct flags; the migration adds only ordering drop-ins plus 2 Stage-1
units (USB NCM gadget, optional zram). `rmtfs -r` is a hardware-safety flag
(prevents writes to shared Android `modemst*`/`fsg`). Real power nodes are
`/sys/class/power_supply/qcom-battery` and `pm8150b-charger` (there is **no**
`/sys/class/power_supply/battery/` and **no** `charge_control*` → the ≥60 %
battery gate stays procedural).

**Input reality (OBSERVED):** the internal touchscreen is **not bound** under M2;
the only input devices are `pm8941_pwrkey` + Bluetooth HID. If BT fails on a
Debian boot there is **no local input** → USB NCM SSH and Wi-Fi SSH are the
mandatory recovery channels.

**Security decisions:** Debian user is `pmos` (UID/GID 10000), public-key SSH
only, fresh host keys on first boot (use a **separate**
`.sshwork/known_hosts.debian-test`, never the pinned pmOS file), plain console
getty, **no autologin**, **no NOPASSWD sudo** (a `NOPASSWD: ALL` rule that
initially shipped was found and removed; the owner sets the password offline
with `tools/debian-migration/rootfs-build/set-owner-password.sh`).

**Gate 0 status: NOT CLOSED.** Open items: wrapper corrections (true RO mode,
fatal outer-mount preservation, strict pre-switch_root validation, CASE A/B
fallback docs), rollback ordering + fault-injection tests, final Stage-1 image
build + ext4 metadata validation, rebuilt boot image, and an independent
validator PASS on the exact final artifacts. `rootfs-storage-plan.md` pending.
**No Gate 1 request until Gate 0 is complete and independently validated; no
device modification is authorized.**

---

## 27. 2026-11-23 00:07 local — **GATE 0 CLOSED / GO** (Debian Stage-1 offline validation complete)

The owner-directed isolated-VM validation is finished. **No device operation was
performed in the entire phase; the phone was never touched; slot B was never
touched.**

**Frozen, independently verified artifacts** (host `Get-FileHash` before *and*
after all validation; all unchanged):

| Artifact | Size | SHA-256 |
|---|---|---|
| `build/debian-rootfs/debian-root1.img` (Debian 13 Stage-1 ext4, no partition table) | 8 589 934 592 B (sparse ≈530 MiB on NTFS) | `742e9adb8743c582399e9f03a08ab563c7c7e0c650e767a39971b7d6836bc560` |
| `build/debian-rootfs/boot-debian-test.img` (M2 kernel + DP-2p DTB + proven pmOS ramdisk + `/init.debian`) | 25 808 896 B | `9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a` |
| `tools/debian-migration/storage/initramfs/init.debian` (wrapper) | 28 857 B | `9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe` |

**Bootstrap of the Debian-local `debian-root1.img`:** on the phone it must be
staged at **`/var/lib/debian/debian-root.img`** (the filename differs; the
wrapper cmdline carries `debian.image=/var/lib/debian/debian-root.img`). The
boot image is never written to the device — it is only used with
`fastboot boot` (RAM only, GATE 2).

**Validation environment:** a **disposable WSL2 Debian 13 guest**
(`wsl -d Debian`, kernel `6.6.87.2-microsoft-standard-WSL2`, its own kernel).
Docker Desktop, its VM and `cortex` were **never restarted or modified**
(`cortex` stayed Up/healthy); the guest was reset afterwards. This was chosen
because the Docker LinuxKit kernel had accumulated 8 zombie loop devices
(`losetup -d` returns 0 but leaves AUTOCLEAR/partscan loops attached when the
owning mount namespace is gone) — those zombies are harmless to this milestone
and were deliberately **not** cleared (clearing needs a Docker VM restart).

**Results — independent validator pass (`artifacts/debian-migration/validation/FINAL-GATE0-REPORT.md`):**
BOOT 8/8 · WRAP 10/10 · INIT 10 PASS + 2 REVIEW(by design) · image audit 50/50
· runtime sandbox 49 PASS / 0 FAIL / 0 INFRA / 1 UNREACHABLE (RB-2) + 1 REVIEW
(LAB-12). Runtime used a tmpfs PID-1 sandbox with **real util-linux
`switch_root`**: control/fallback/image-absent/not-ext4/missing-init/noexec/
wrong-os-release/missing-modules/missing-firmware all hand back; RO mode truly
read-only; the successful path reached the Debian init with the inner root rw
and the outer pmOS mount preserved at `/mnt/debian-host`; repeated fallback does
not loop; switch_root failure is the documented **CASE B** boundary (no
automatic rollback/fallback after `exec`). Fault injection (RB-1/3/4/5/6)
produced real residual state and refused `/init`; RB-7 ordering proven; RB-8
covered. Zero owned loop/mount leaks; a foreign loop+mount created outside the
harness survived byte-identically; no global cleanup.

**Storage matrix (storage-planner, same guest):** 149 PASS / 0 WRAPPER FAIL /
0 HARNESS FAIL / 0 INFRA BLOCKED; per-case verified cleanup; final
`losetup -a` empty, 0 lab mounts.

**Honest caveats (carried forward, do not overstate):**
1. The validator's genuine finding: the storage matrix's **B13/B14** rows
   ("switch_root-fail produces verified rollback + `/init` + FATAL line") are
   **inconsistent with the frozen wrapper** — `go_switch_root()` ends in
   `exec "$SWITCH_ROOT"`, so after a failing switch_root the process is gone
   (CASE B). Those two specific PASS rows are treated as **unproven**; the
   behaviour itself is documented and correct.
2. **RB-2** (reverse `mount --move` failure) is **design-unreachable**; recorded
   with control-flow evidence, never counted as PASS.
3. The guest lacks aarch64 binfmt, so the wrapper logic ran on x86_64
   busybox/util-linux; the shipped aarch64 ramdisk binaries were exercised
   earlier by the Docker smoke (real `switch_root` → Debian init as PID 1).
4. The image ships **no firmware `SHA256SUMS`** (firmware verified against the
   independent device manifest instead: 83/83 hashes match).
5. **Real hardware is still UNTESTED**: no Debian boot, no systemd-on-device, no
   radios/display runtime on this rootfs. Gate 1/2 are the first device tests.
6. `tools/debian-migration/gates/owner-gates.ps1` is **defence-in-depth, not an
   enforceable boundary** (an agent with direct fastboot/SSH could bypass it);
   the real control is the owner running destructive commands personally.

**Approval boundary:** GATE 0 is closed; **GATE 1 is not authorized and not
requested here**. GATE 1 would be the single owner-authorized, reversible device
write `debian-root1.img` → `/var/lib/debian/debian-root.img` (no `boot_a` write,
no slot change, no repartition; rollback = delete the file). GATE 2 is a separate
authorization for one temporary `fastboot boot`.

---

## 28. 2026-11-23 07:45 local — Gate-0 documentation finalized; GATE-1 read-only preflight (NOT authorized)

**No device write was performed in this session.** Only bounded read-only SSH
queries were issued (plus `sudo` strictly for read-only superblock and `boot_a`
reads). The phone was **not** rebooted or reconfigured: `df -B1 /` before and
after is byte-identical (`1 758 375 936` used / `222 246 035 456` available),
`/var/lib/debian` is still absent, `losetup -a` still lists only `loop0`, uptime
is unbroken. Evidence: `artifacts/debian-migration/gate1-preflight-20261123/`
(includes `preflight-usb-20261123.txt`, `preflight-usb-part2-20261123.txt`,
`post-preflight-state.txt`).

### Gate-0 documentation corrections (accepted report, docs only)

Full text: [`debian-migration/gate0-documentation-corrections-20261123.md`](debian-migration/gate0-documentation-corrections-20261123.md);
matrix rows updated in [`debian-migration/rootfs-storage-plan.md`](debian-migration/rootfs-storage-plan.md) §11.0/§11.1/§11.3.

* **B13/B14 corrected** to the implemented CASE B: `exec switch_root` replaces
  PID 1; failure after that is an **irreversible PID 1 handoff** with no
  automatic rollback and no `/init` fallback (B13 → LAB-13 evidence), and the
  non-executable fallback target exits the shell before the FATAL line
  (B14 → LAB-14, REVIEW). Automatic rollback applies only **before** a
  successful switch_root (CASE A). Post-handoff recovery is external: force
  power-off → plain reboot → unchanged `boot_a` (M2) → pmOS; slot B is never a
  recovery target. Original `harness-final3.log` B13/B14 FAIL rows are preserved
  unchanged and re-attributed as test-specification defects, not wrapper defects.
* **RB-2 = DESIGN-UNREACHABLE**, never PASS (final matrix records `NOT RUN`):
  after a successful move the only next step is the `exec`; the reverse-move
  branch is defensive dead code.
* **Firmware reconciliation:** 91 manifest lines = **83 regular files + 8
  symlinks**; total nodes 119 incl. 28 directories; payload 91 273 817 B
  (87.05 MiB). Verified both on the device (`91/91 ok, 0 bad, 0 missing`) and in
  the frozen image, mounted read-only (`91/91 ok`; image has no `SHA256SUMS`
  file by design).
* **Frozen artifacts unchanged** (re-hashed 2026-11-23 before and after):
  image `742e9adb…` (8 589 934 592 B), boot image `9062023e…` (25 808 896 B),
  wrapper `9e946b2b…` (28 857 B), `rootfs.tar` `6ba1fa75…` (597 729 280 B,
  matches its `.sha256`; the `cde7da84…` value in §26 is a superseded
  intermediate build).
* Transfer method in plan §5.3 is now marked **superseded** by the sparse stream
  (see below).

### Gate-1 read-only preflight — storage facts (OBSERVED, this unit)

* UFS `/dev/sda` `KLUEG8UHDB-C2D1`, 251 532 410 880 B, 4096-byte logical sector.
  `sda19` userdata 243 561 607 168 B is **fully occupied** by the nested pmOS GPT
  (243 561 586 688 B image + 20 480 B backup GPT): no free space at userdata
  level; every free byte is inside the ext4.
* `loop0` → `/dev/sda19` (partscan=1, direct-io=1, autoclear=0, ro=0; loop1…7
  free). `loop0p1` ext2 503 316 480 B `pmOS_boot` → `/boot`;
  `loop0p2` ext4 **243 049 881 600 B** `pmOS_root` UUID `1068bfc7-…` → `/`.
* Capacity: total 236 172 738 560 B; used **1 758 375 936 B (1.64 GiB)**;
  **available 222 246 035 456 B (206.98 GiB)**; free blocks 57 230 069 (root) /
  54 259 286 (non-root); root-reserved 2 970 783 blocks = 11.33 GiB; free inodes
  26 698 196. `/boot` 372 359 168 B free.
* No overlayfs. tmpfs on `/run` (3.94 GB), `/tmp` (3.94 GB), `/dev/shm`,
  `/run/user/10000`; `zram0` swap ≈11.0 GiB (unused). `/var/lib/debian` absent;
  the mount containing that path is **`/` (loop0p2)**.
* `pmos` **cannot write `/var/lib`** (`root:root 0755`): the transfer must be
  two-phase — unprivileged transfer into a `pmos`-owned `staging` child, then an
  owner-interactive `sudo` atomic publish.
* **Rollback anchor verified:** `boot_a` = `/dev/sde11`, first 27 590 656 B
  SHA-256 `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95`,
  byte-identical to `build/m2-dp2p/boot-m2-dp2p.img`; slot A active
  (`androidboot.slot_suffix=_a`); `fastboot 37.0.0-14910828`;
  battery 89 % / Full / 24.0 °C.
* SSH recovery live on both paths: `usb0` 172.16.42.1/16 and `wlan0`
  10.187.1.109/24, key-only, pinned `SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`.
  (Debian first boot will generate fresh host keys → separate known_hosts.)

### Gate-1 transfer design prepared (NOT executed)

* Sparse-preserving 1 MiB-chunk SSH stream: only the **543 non-zero chunks** of
  the 8 GiB image are written → **569 376 768 B (0.53 GiB)** instead of an 8 GiB
  transient allocation; holes remain holes.
* Unique `staging/debian-root-<sha8>-<UTC>.img.partial` (`O_CREAT|O_EXCL|O_NOFOLLOW`,
  never overwrites), device-side full SHA-256 (`742e9adb…`), `fsync`;
  publication uses a **fd-frozen, two-phase `renameat2(RENAME_NOREPLACE)`**
  (staging→root-owned verify, same-inode proof, full fd hash, verify→final),
  `sync`, root:root 0600 **before** the final name exists, post-publish
  SHA/`stat`/`df`. The boot wrapper only ever opens the final path.
* Tool: `tools/debian-migration/gate1/sparse_transfer.py` (dry-run by default;
  `--setup`, `--execute`, `--publish-only`, `--verify`; `--simulate-local` for
  offline testing; no combined transfer+publish flag). Procedure:
  [`debian-migration/gate1-atomic-transfer-procedure.md`](debian-migration/gate1-atomic-transfer-procedure.md).
  Russian report: [`debian-migration/gate1-preflight-report-ru.md`](debian-migration/gate1-preflight-report-ru.md).
* Offline verification: (a) dry-run against the device is read-only and passes
  (`…/transfer-dry-run.txt`); (b) end-to-end `--simulate-local` on the real
  8 GiB image passes — device-side hash identical to the frozen value;
  (c) ext4 lab (same feature flags) proved hole preservation, no-clobber
  publication, ENOSPC (`rc=28`, partial only, `df` restored byte-exactly),
  interrupted-stream cleanup, and `fallocate -d` fallback
  (`…/lab-sparse-transfer.txt`); (d) hardened-publisher review lab: **42/42
  PASS** — existing destination intact, concurrent-creation race lost safely,
  malformed/traversal paths and symlink substitutions refused, checksum mismatch
  refused, power-loss-equivalent interruptions never publish a partial, final
  `root:root 0600`, sparse allocation preserved
  (`…/review-publish-tests.txt`).

### Approval boundary

* **GATE 0: CLOSED / GO** (offline artifacts; corrections are documentation-only).
* **GATE 1 is NOT authorized.** No file was created on the device, no space was
  allocated, nothing was transferred, no reboot/flash/slot change occurred.
  The first device-changing command (`sparse_transfer.py --setup`) requires a
  separate explicit owner approval and is executed by the owner in an
  interactive terminal (sudo password on the TTY).
* **GATE 2 (`fastboot boot`) remains a further separate authorization.** `boot_a`
  is never flashed; slot B is never touched.

---

## 29. 2026-11-23 08:05 local — GATE 1 SAFETY REVIEW DONE; **READY**, still NOT authorized

Focused review round per owner instruction. **No device write was performed**
(only read-only SSH checks and an offline laboratory on disposable local ext4).
Device after the review is unchanged: `/var/lib/debian` absent, `losetup -a` only
`loop0`, `df -B1 /` identical (1 758 375 936 used / 222 246 035 456 available),
slot A, battery 89 % Full, uptime unbroken. Evidence:
`artifacts/debian-migration/gate1-preflight-20261123/final-readonly-state-20261123.txt`.

**1. PID 1 recovery documentation corrected.** The claim that `init=/init`
restarts pmOS init after PID 1 exits is **withdrawn** (it appeared in
`rootfs-storage-plan.md` §8/§11.2/§11.3 and in the Gate-0 corrections §5).
Correct model: the kernel runs `rdinit=/init.debian`; if PID 1 exits (including a
failing `switch_root` after `exec`), the kernel panics and **`panic=30`** reboots
after 30 s into the unchanged `boot_a` (M2 → normal pmOS startup). Audit of the
frozen boot image (SHA-256 `9062023e…`, **not rebuilt**): cmdline contains
`panic=30`, `rdinit=/init.debian`, `debian.boot=1`,
`debian.image=/var/lib/debian/debian-root.img`; **no `init=` token**.
Evidence: `…/bootimg-cmdline-audit-20261123.txt`. Related files corrected:
`rootfs-storage-plan.md` §5.2/§5.5/§5.6/§7.9/§8/§11.2/§11.3,
`gate0-documentation-corrections-20261123.md` §5, `reversible-test-plan.md`,
`gate1-atomic-transfer-procedure.md`, `gate1-preflight-report-ru.md`.

**2. Sparse-transfer implementation audited and hardened.**
`tools/debian-migration/gate1/sparse_transfer.py`:
* receiver: `O_CREAT|O_EXCL|O_NOFOLLOW`, `ftruncate`, short-write loops,
  `fstat` regular/size, `fsync` file+dir, full-file SHA-256 with inode re-check;
* publisher: path validation (absolute, exact staging dir/name, final in parent,
  dirs not symlinks), opens the staged inode `O_NOFOLLOW`, requires regular file
  of exact size with `st_nlink == 1` and the staging owner, then
  `fchown(0,0)`+`fchmod(0600)`+`fsync` **through that fd before any move**;
  `renameat2(RENAME_NOREPLACE)` into the root-owned dir; re-opens with
  `O_NOFOLLOW` and requires the **same `(device, inode)`**; hashes the whole file
  through the fd; second `renameat2(RENAME_NOREPLACE)` creates the final name
  (already root:root 0600); directory `fsync` + `sync`; post-asserts
  size/inode/uid/gid/mode. `renameat2` via libc symbol or `syscall(276)`;
  preflight requires `RENAMEAT2=YES` (device: YES). **No reliance on `mv -n`**;
  no combined transfer+publish command (each modifying step is separate).
* staging-owner substitution is prevented by the fd freeze + root-owned move +
  inode equality; symlinks are never followed; checksum mismatch aborts.
* Evidence: `…/review-publish-tests.txt` — **42/42 PASS** on disposable ext4:
  existing destination intact (rc 27), concurrent-creation race lost safely
  (rc 36, no overwrite), malformed/traversal paths refused (rc 22/21),
  symlink substitution refused (receiver rc 1, publisher rc 29), SHA mismatch
  refused (rc 35), power-loss-equivalent crash before rename → destination
  absent, crash after rename → complete valid final, truncated stream → only
  staging partial, ENOSPC handled with space restored, final `root:root 0600`,
  sparse allocation preserved (6.29 MB allocated for 64 MiB nominal).
  `--simulate-local` on the real 8 GiB image passes (device-side SHA
  `742e9adb…`, 569 376 768 B); read-only dry-run against the phone passes.

**3. Owner commands corrected.** All `sudo` steps via `ssh -t` (real TTY,
`BatchMode` never used for sudo). Cleanup/rollback uses exact-file `rm -f`
followed by `rmdir` of verified-empty directories; **no recursive `rm -rf`**
(updated in `rootfs-storage-plan.md` §5.5/§5.6, `gate1-atomic-transfer-procedure.md`,
`gate1-preflight-report-ru.md`, `reversible-test-plan.md`). Each modifying step
(`--setup`, `--execute`, `--publish-only`) is a separate owner command.

**4. Frozen artifacts unchanged** (re-hashed after all edits):
image `742e9adb8743c582399e9f03a08ab563c7c7e0c650e767a39971b7d6836bc560`
(8 589 934 592 B), boot `9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a`
(25 808 896 B, not rebuilt), wrapper
`9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe` (28 857 B),
`rootfs.tar` `6ba1fa757e1cac7a87b962273531171b17db482027beb903711f3c760f6941f0`
(597 729 280 B). `boot_a` and slot B untouched.

**Verdict: GATE 1 READY** (all review findings closed) — but **Gate 1 is still
NOT authorized and not executed**. The first device-changing command
(`--setup`) requires fresh explicit owner approval and is run by the owner
personally in an interactive terminal; Gate 2 (`fastboot boot`) is another
separate authorization. Report:
[`debian-migration/gate1-readiness-report-ru.md`](debian-migration/gate1-readiness-report-ru.md).

