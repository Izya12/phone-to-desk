# M2 consolidation: matched kernel + modules with the validated DP-2p change set

Date: 2026-11-22 (offline work; no device writes in this step)
Owner reference: current `boot_a` image = DP-2p temporary-boot-validated image,
SHA-256 `45055780f4757f4d70e6d3a4e785891199a7e243b49c468c561b4f9968035df2`
(**protected baseline; must not be modified**).

Status labels: OBSERVED (this unit / this build), SOURCE-VERIFIED (kernel
tree), INFERRED, UNTESTED.

## 1. Validated DP-2p baseline

| Item | Value | Status |
|---|---|---|
| Boot image (in `boot_a`, validated with HDMI + XFCE, both displays) | `boot-dp2p-btf.img` = `45055780…`, 27 586 560 B | OBSERVED |
| Kernel payload | `Image-btf.gz` = `e84116eb…` (release `7.0.0-sm8150`, Candidate B config) | OBSERVED |
| Appended DTB | `dp2p-panel.dtb` = `8d194490…`, 100 618 B | OBSERVED |
| Config | `artifacts/internal-display/audit/config-b.aarch64` (`93dd1a96…` `.config.candidateB` in tree) | OBSERVED |
| Boot header | legacy v0, page 4096, Stage A cmdline + initramfs `6559c500…` byte-identical | OBSERVED |
| Rollback references | Candidate B `1fa6dabb…`, Stage A `3b55051b…` (host, hashes re-verified) | OBSERVED |

Verification tool: `tools/m2/verify_boot_image.py` (legacy SHA-1 id, kernel/DTB
split, cmdline, ramdisk identity). DP-2p image: ALL CHECKS PASS.

## 2. M2 build (single build: kernel + modules, pinned config/toolchain)

Build configuration = DP-2p kernel config (`config-b`) with exactly two
changes, verified by config diff (4 diff lines total):

* `CONFIG_LOCALVERSION="-sm8150"` → `"-sm8150-panel"` (distinct release);
* `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y` → **not set** (workaround removed).

Everything else is identical (diff tool output: only those lines). The build
tree held `.config.panel-matched` = `.config` = `498c7381…`, and the tree was
restored to that pinned config before building (a failed earlier attempt had
rewritten `.config` without `ARCH=arm64 LLVM=1`; it was restored and verified
by hash before the build).

Toolchain (container `pmos-kbuild:7.0`): Debian clang 19.1.7, LLD 19.1.7,
pahole 1.30, zstd 1.5.7, kmod 34.2; `ARCH=arm64 LLVM=1`, `CONFIG_LTO_NONE=y`,
`CONFIG_MODULE_COMPRESS_ZSTD=y`, `CONFIG_MODVERSIONS` off, `CONFIG_MODULE_SIG`
off, `CONFIG_DEBUG_INFO_BTF=y`, `CONFIG_DEBUG_INFO_BTF_MODULES=y`.

Build result (`build/m2-dp2p/`, log in `build.log`):

| Artifact | SHA-256 | Size |
|---|---|---|
| `Image-m2-dp2p.gz` | `1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb` | 17 017 577 B |
| `Image-m2-dp2p` (uncompressed) | `4a6a018a…` | 44 591 616 B |
| `System.map-m2-dp2p` | `2fde75cf…` (identical to the earlier matched build) | 7 812 400 B |
| `config-m2-dp2p.aarch64` | `498c7381…` | 252 641 B |
| `modules-7.0.0-sm8150-panel.tar.zst` | `d5957374…` | 14 416 259 B |
| `modules-7.0.0-sm8150-panel.tar` | `068bce88…` | 16 814 080 B |
| **`boot-m2-dp2p.img`** (new M2 boot image) | **`f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95`** | 27 590 656 B |

Kernel release: `7.0.0-sm8150-panel` (verified via `make kernelrelease` and
embedded banner `#5 SMP PREEMPT Sun Nov 22 06:56:08 UTC 2026`).

Note on the Image hash difference vs the earlier matched build (`488ace81…`):
the embedded version banner carries the build number/timestamp
(`#5 … 06:56:08`), so the compressed image hash necessarily differs, while
`System.map` (symbol addresses/layout) is **identical**. The functional code is
equivalent; this is not a silent code change.

Module install: 825 `.ko.zst`, 17 MB, `depmod` clean, `STRIP=llvm-strip`
(required override: the distro `/usr/bin/strip` cannot process AArch64 ELF;
`make STRIP=/usr/lib/llvm-19/bin/llvm-strip`). The serial install (`-j1`) is
required — parallel `modules_install` races between the STRIP and ZSTD steps.

## 3. Exact DTB differences (panel DTB → DP-2p DTB)

Tool: `tools/m2/fdt_semantic_compare.py` (pure-Python FDT walker with an
explicit allowlist). Result: **869 → 878 nodes, 9 added, 0 removed, all
differences inside the expected DP-2p/ramoops allowlist** (exit 0):

Added nodes:
* `/reserved-memory/ramoops@a9800000` (vendor region from the stock DTBO)
* `/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42` (+ `port`, `port/endpoint`)
* `/soc@0/pinctrl@3100000/fsa-usbc-ana-en` (gpio100 ana-en state)
* `connector/altmodes` + `altmodes/displayport`
* `connector/ports/port@2` (+ endpoint → FSA4480 SBU)

Added properties: `displayport-controller/ports/port@1/endpoint:data-lanes =
<0 1>`, `i2c@890000:clock-frequency = <100000>`.

Changed properties: `displayport-controller@ae90000:status` disabled→okay,
`geniqup@8c0000:status` disabled→okay, `i2c@890000:status` disabled→okay.

Everything else is byte-identical, including the protected nodes: UFS
(`limit-hs-gear = <3>`), GENI UART13/Bluetooth (GPIO46 fix), WLAN, Type-C
Stage A (`tcpm`, connector `port@0`/`port@1`), DSI panel (`panel@0`, TE
states), DPU/MDSS graph and regulators.

The M2 boot image embeds this **exact** DTB: verifier extracts it from
`boot-m2-dp2p.img` and reports `8d194490…` (expected), kernel `1ab5a8e1…`,
ramdisk `6559c500…`, legacy id valid — ALL CHECKS PASS.

## 4. BTF / ABI: M1 vs M2 relationship (not assumed from the release string)

* **Single-build guarantee:** the M2 kernel and the 825 M1 modules were built
  in one kbuild invocation from the same tree, config (`498c7381…`), toolchain
  and pahole version; `CONFIG_MODULE_ALLOW_BTF_MISMATCH` is not set, so the
  module loader will validate module BTF against the kernel BTF instead of
  skipping it.
* **Module set equality (OBSERVED):** all 825 `.ko.zst` files in the new M2
  tarball are **byte-identical** to the M1 tarball installed on the device
  (`MODULE_CONTENT_IDENTICAL_TO_M1=YES`; aggregate sorted-hash set
  `7d181ae4…`). Therefore the modules already present in
  `/lib/modules/7.0.0-sm8150-panel` **are** the M2 modules; no module
  replacement is needed for M2.
* **Vermagic:** samples (`ath10k_snoc`, `btqca`, …) report
  `7.0.0-sm8150-panel SMP preempt mod_unload aarch64`; `modules.dep`/`.alias`
  regenerate cleanly (`depmod` OK); module compression zstd; no
  MODVERSIONS/CRCs (config off), so vermagic is the ABI gate.
* **BTF:** `.BTF` present in the kernel (`vmlinux`) and in module ELF files
  (checked on `ath10k_snoc.ko`, `btqca.ko`); modules were produced by the same
  pahole run as the kernel BTF, which is the structural fix for the earlier
  `failed to validate module [...] BTF: -22` failure (Candidate A kernel +
  Stage A modules).
* **Device/in-tree drivers** (`msm.ko`, `fsa4480.ko`) are built-in (`=y`), so
  no module exists for them — expected, not a missing artifact.
* Residual risk (INFERRED): BTF validation can only be proven at module-load
  time; the M2 deploy verification must assert no `BTF:` errors in dmesg and a
  fully loaded module set.

## 5. DRM `vblank wait timed out on crtc 0` — source-level analysis

Observed evidence:
* DP-2p temporary boot (dock and console phase): 43 × WARNING
  `drm_crtc_wait_one_vblank+0x388` `vblank wait timed out on crtc 0`,
  workqueue `drm_fb_helper_damage_work` (saved log evidence).
* DP-1p boot: none.
* Current permanent boot (X running): 0 vblank timeouts, but one
  `[drm:dpu_encoder_helper_wait_for_irq] *ERROR* encoder is disabled id=33,
  callback=dpu_encoder_phys_cmd_ctl_start_irq, IRQ=[1, 9]` at t≈332 s.

Source trace (SOURCE-VERIFIED, 7.0.0 tree):
1. fbcon flush → `drm_fb_helper_fb_dirty()` → `drm_client_modeset_wait_for_vblank(client, 0)`
   (drm_fb_helper.c:227/236). That helper acquires the DRM master lock; if no
   other master exists it does `drm_crtc_vblank_get()` + `drm_crtc_wait_one_vblank()`
   on the console's first modeset CRTC (here DSI crtc-0). If a master (X) is
   present, it returns `-EBUSY` and **skips** the wait — explains why the spam
   is absent while X runs.
2. `drm_crtc_wait_one_vblank()` waits up to 1000 ms for the vblank counter to
   change, then `drm_WARN`s (drm_vblank.c:1301-1320).
3. DSI is command mode: vblank is generated by the panel TE/rd_ptr IRQ →
   `dpu_encoder_phys_cmd_te_rd_ptr_irq()` → `dpu_encoder_vblank_callback()` →
   `dpu_crtc_vblank_callback()` → `drm_crtc_handle_vblank()`.
4. The commit error points at the cmd encoder being disabled while an atomic
   enable path waited for `ctl_start`: `dpu_encoder_helper_wait_for_irq()` returns
   `-EWOULDBLOCK` when `phys_enc->enable_state == DPU_ENC_DISABLED`
   (dpu_encoder.c:461-480), called from
   `_dpu_encoder_phys_cmd_wait_for_ctl_start()` during
   `dpu_encoder_phys_cmd_enable()`. That is a **commit/disable race**, not a DP
   link error.

Interpretation (INFERRED): a failed/aborted atomic commit during console
reconfiguration leaves the command-mode DSI encoder without a running
TE/vblank IRQ while the CRTC remains marked enabled; every subsequent fbcon
flush then blocks 1 s and WARNs. With a DRM master present the console flush
does not wait, so the warning disappears but the underlying partial state can
still freeze the panel until a later successful commit (X start, mode set,
reboot). DP-2 increases exposure because it adds a second CRTC and
HPD-driven commits (fbdev client) racing with console flushes.

No invasive patch is proposed yet. Next step (needs a separate authorized
session, non-invasive): boot with `drm.debug=0x0e` (or enable ftrace events
`drm_vblank_*`, `dpu_crtc_vblank_cb`, `dpu_encoder_*`, `dpu_crtc_commit`)
**without X**, hot-plug the dock and capture the commit sequence to identify
which commit disables the cmd encoder. Candidate fixes after that, in order of
invasiveness: (a) avoid the fbdev-client vblank wait when the connector has no
operating TE; (b) re-enable TE on a failed `ctl_start` wait instead of returning
`-EWOULDBLOCK`; (c) serialize the HPD-driven fbdev commit with console flushes.

## 6. DisplayPort hotplug / reprobe — kernel vs Xorg

Source trace (SOURCE-VERIFIED):
* HPD (from `qcom_pmic_typec` → `drm_dp_hpd_bridge` → msm DP) runs
  `msm_dp_display_process_hpd_high()` → `msm_dp_panel_read_sink_caps()`:
  DPCD caps **and** `drm_edid_read_ddc()` + `drm_edid_connector_update()` — so
  the EDID is read and stored at HPD time (`dp->link_ready` set).
* `msm_dp_bridge_detect()` returns connected purely from `dp->link_ready`.
* `msm_dp_bridge_get_modes()` → only when `link_ready` →
  `msm_dp_panel_get_modes()` → `drm_edid_connector_add_modes(connector)`
  (uses the EDID cached at HPD).
* DRM hotplug uevent is emitted, but **modes are refreshed only on a userspace
  connector probe** (GETCONNECTOR). The DRM fbdev console client does not
  re-probe modes on hotplug on this driver; Xorg's modesetting probe does.

Evidence (OBSERVED): after dock attach, connector status flipped to connected
and the EDID sysfs blob had 256 B, yet `card0-DP-1/modes` still showed the
no-EDID fallback set. After re-plugging the dock the list stayed stale; after
Xorg started, the same file started with `2560x1080`. Conclusion: **kernel HPD
works** (status + EDID), and the stale list is a userspace-reprobe artifact,
not an Xorg configuration bug. Operational consequences: run a compositor (X)
or force a probe (e.g. `modetest -c`) after docking when using the console
only.

## 7. Boot-deploy safety audit (OBSERVED, read-only)

* `/etc/deviceinfo` = `38f45d3c…`, unchanged:
  `deviceinfo_flash_kernel_on_update="false"`,
  `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"`.
* `/usr/share/boot-deploy/boot-deploy-functions.sh` = `016eb727…`;
  `os-customization` = `e0772c63…`.
* Consequence: `flash_updated_boot_parts` returns before any `dd`/flash when an
  update would regenerate boot parts; the staged M2 image is deployed
  explicitly via fastboot, never through boot-deploy.
* `/boot` state: `boot.img` `7883d0fa…` (17:31 stale), `initramfs` `cc516cd5…`,
  `linux.efi` `965391df…`, `sm8150-oneplus-guacamoleb.dtb` `e23b31e0…` (Stage A
  DTB), `vmlinuz` `47ae11ef…` (Stage A kernel). The Stage A DTB and image
  fallback remain untouched; `/boot` is not modified by the M2 plan.
* The M2 boot image embeds the DP-capable DTB (verified in §3), so a future
  re-generation must use `boot-m2-dp2p.img`/`dp2p-panel.dtb`, not the Stage A
  DTB.
* Slot policy respected: only `boot_a` is proposed; slot B never touched; no
  slot switch; `persist`/`fsg`/`modemst*` untouched.
* Device module state: `/lib/modules/7.0.0-sm8150` (826) untouched,
  `/lib/modules/7.0.0-sm8150-panel` (825) already the M2 set (byte-identical,
  §4).

## 8. One controlled M2 deployment proposal (needs explicit owner approval)

Preconditions: fastboot link verified (`fastboot devices` → `37d5a1f7`), fresh
`getvar` set, battery > 40 %, slot `a`, no other pending write.

Image: `build/m2-dp2p/boot-m2-dp2p.img`
SHA-256 `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95`,
27 590 656 B ≤ `boot_a` 100 663 296 B. Contains: matched `7.0.0-sm8150-panel`
kernel + the validated DP-2p DTB + Stage A cmdline/initramfs.

Procedure (single write, no retry):
1. Reboot to bootloader; verify identity/slot/battery/partition size and the
   local image hash.
2. `fastboot flash boot_a boot-m2-dp2p.img` — exactly one write.
3. `fastboot reboot`.
4. Verify (OBSERVED required): boot ID changed; `uname -r` =
   `7.0.0-sm8150-panel`; `dmesg` has no `BTF:` errors and no module load
   failures; module count/paths from `/lib/modules/7.0.0-sm8150-panel`; DSI
   panel works; `displayport-controller status = okay`; dock attach →
   `card0-DP-1` connected with `2560x1080`; XFCE starts; Wi-Fi/BT/HID work; UFS
   HS-G3 preserved; `/etc/deviceinfo` hash unchanged.
5. If any check fails: **rollback** = one authorized flash of the protected
   DP-2p reference `45055780…` (or Candidate B `1fa6dabb…`) to `boot_a` and
   reboot; Stage A `3b55051b…` as the last-resort image. No slot changes.

Rollback artifacts (all on host, hashes re-verified in this step):
* DP-2p reference `build/matched/boot-dp2p-btf.img` = `45055780…`
* Candidate B `artifacts/internal-display/panel/boot-panel-btf.img` = `1fa6dabb…`
* Stage A `artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img`
  = `3b55051b…`
* M1/M2 modules already installed on the device (no rollback needed) and the
  M2 tarball in `build/m2-dp2p/`.

## 9. Evidence index

* `build/m2-dp2p/` — build log, hashes, M2 image, module tarballs, module hash
  lists vs M1 (`m1-module-hashes.txt`, `m2-module-hashes.txt`).
* `tools/m2/fdt_semantic_compare.py`, `tools/m2/verify_boot_image.py`.
* `artifacts/displayport/20261122-dp/` — DP-2p DTBs/boot images, HDMI/XFCE
  evidence, `SHA256SUMS`.
* `artifacts/displayport/20261122-incident/display-state-after-freeze-20261122.txt`
  — vblank/encoder-race evidence.
* `build/matched/` — protected DP-2p reference and earlier M1/M2 artifacts.
