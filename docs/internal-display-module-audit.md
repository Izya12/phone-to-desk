# Kernel/module compatibility audit — internal panel candidate

Date: 2026-11-22. Scope: **offline/read-only audit only.** No flash, reboot,
package install, module load, or active-system change was performed. The
internal display is currently working; it was not touched.

## 1. Objects compared

| Object | Identity | Evidence |
|---|---|---|
| Installed rootfs kernel (`/boot/vmlinuz`) | SHA-256 `47ae11ef122b0da4c7dd7051ba30abac25460eea67fbbcab8744360cdec5311a`; release `7.0.0-sm8150` | matches the Stage A boot-image kernel prefix exactly; `/boot/vmlinuz` is 16 998 183 B |
| Installed rootfs modules | 826 `.ko.zst` files, 17.9 MiB, directory `/lib/modules/7.0.0-sm8150`; no `Module.symvers` | module tree inventory; 20-module representative set + dependency closure copied for offline analysis |
| Installed Stage A DTB | `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` (99 165 B) | `/boot/sm8150-oneplus-guacamoleb.dtb` and the audit copy |
| Candidate A (currently booted panel kernel) | boot image `2139e5064bafe5e4fa9b6a7c8bff9ca0ee5cdeb412263454c0bdd4da4e254ebc`; `Image.gz` `c753eeade47bacb613db8a32462e0a9ed44be18ff86a17f0a96db75c24fe80e2`; config `config-panel.aarch64` | built from tag `v7.0.0-sm8150` (commit `8e126dbc4044`), Debian clang/LLD 19.1.7, pahole 1.30; exact running-device config + panel symbol |
| Candidate B (not flashed) | boot image `1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263`; `Image-btf.gz` `e84116eba258d6cbd9ea401067d4970ec63b6007c972308d5fbcaae5b8aac0d8`; config `config-b.aarch64` | Candidate A config + `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y`; same source/toolchain/DTB |

Exact audit inputs and evidence: `artifacts/internal-display/audit/`.

## 2. Kernel configuration / ABI checks

| Check | Result |
|---|---|
| Kernel release | installed modules and both candidates: `7.0.0-sm8150` |
| Module vermagic | 20 sampled modules: **all exactly** `7.0.0-sm8150 SMP preempt mod_unload aarch64`; Candidate B vmlinux embeds exactly the same string |
| `CONFIG_MODVERSIONS` | **not set** in installed config, Candidate A and Candidate B |
| Module symbol CRCs / `__versions` | **no `__versions` section** in any sampled module; `check_version()` returns success immediately when `crc == NULL` (`kernel/module/version.c:25`); no CRCs to compare |
| `Module.symvers` | absent on rootfs and absent in the local build tree; not used with `CONFIG_MODVERSIONS=n` |
| `CONFIG_MODULE_SIG` | not set (no signature check) |
| `CONFIG_TRIM_UNUSED_KSYMS` | not set (export set not trimmed) |
| `CONFIG_RANDSTRUCT` | `CONFIG_RANDSTRUCT_NONE=y` |
| LTO / CFI | `CONFIG_LTO_NONE=y`; `CONFIG_CFI` not set |
| `module_layout` check | `check_modstruct_version()` calls `check_version()`; with no CRCs it cannot reject the module on CRC grounds |
| Kernel exported symbols | Candidate B vmlinux: 14 610 `__ksymtab_*` exports |
| Module imports | representative set of 20 modules + all their dependencies: **every undefined symbol resolves** either to a kernel export or a dependency module export; `TOTAL_MISSING 0` (`symbol-audit.txt`) |
| Old config vs Candidate A | 70-line diff, all compiler-capability/version lines, `CONFIG_LOCALVERSION_AUTO`, and the panel symbol (`config-diff-old-vs-A.txt`); no module ABI option changed |
| Candidate A vs Candidate B | **exactly one line**: `# CONFIG_MODULE_ALLOW_BTF_MISMATCH is not set` → `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y` (`config-diff-A-vs-B.txt`) |

## 3. Why module loading fails

* `/proc/modules` is empty; dmesg contains **85** `failed to validate module
  [..] BTF: -22` lines for 14 distinct modules. There are **zero**
  `Unknown symbol`, `disagrees about version`, `invalid module format`,
  `version magic` or `no symbol version` messages
  (`module-load-evidence.txt`).
* Kernel module load order (`kernel/module/main.c`):
  `check_modstruct_version` → `simplify_symbols` → `apply_relocations` →
  `post_relocation` → `complete_formation` → `prepare_coming_module`.
  The BTF notifier runs in `prepare_coming_module`, i.e. **after** the module
  passed structure-version, symbol resolution and relocation checks. A BTF
  notifier error aborts the load at that point; the observed failures are all at
  this stage.
* Root cause (INFERRED, high confidence): the rootfs modules carry **split
  BTF** generated against the old vmlinux BTF (Alpine clang 23.1.5/pahole 1.32).
  Our kernels were built with Debian clang 19.1.7/pahole 1.30; the new vmlinux
  BTF type IDs differ, so `btf_parse_module()` returns `-EINVAL`. The kernel
  Kconfig help describes this exact option: *"For modules whose split BTF does
  not match vmlinux, load without BTF rather than refusing to load."*
* No ABI incompatibility was found: same source tag, same release/config apart
  from compiler-capability/BTF lines and the panel symbol, exact vermagic, no
  MODVERSIONS/CRCs, no symbol or version errors, and all sampled imports resolve.

## 4. What `CONFIG_MODULE_ALLOW_BTF_MISMATCH` does

Source evidence (`kernel/bpf/btf.c`, `lib/Kconfig.debug`):

* the symbol is referenced **only** in `kernel/bpf/btf.c` (three `IS_ENABLED`
  sites) and in `lib/Kconfig.debug`; no module-loader, vermagic, CRC,
  relocation or symbol-resolution code consults it;
* at `btf.c:8327`, with the option enabled, a failed `btf_parse_module()` is
  downgraded from a fatal error to the one-time warning *"Kernel module BTF
  mismatch detected, BTF debug info may be unavailable for some modules"*;
* all other module checks remain in force: `early_mod_check` /
  `check_modstruct_version`, `simplify_symbols`, `apply_relocations`,
  `post_relocation`, `complete_formation`, and the normal module init path still
  run. The option **relaxes BTF validation only**, not ABI compatibility.

## 5. Candidate B delta

* Candidate A and B were built from the same source tree/toolchain; config diff
  is exactly the one BTF line.
* The DTB is byte-identical (`cddb43da…`); the initramfs is byte-identical
  (`6559c500…`); cmdline and extra_cmdline are byte-identical. Only the kernel
  payload (and consequently the boot-image `kernel_size`, `id` and hashes)
  differs — see `ab-image-diff.txt`.
* Kernel release/vermagic are unchanged; the only intended behavioral change is
  that a split-BTF mismatch no longer aborts module loading.

## 6. DTB preservation

Semantic diff of the installed Stage A DTB vs the final panel DTB
(`dtb-diff.txt`, `dtb-features.txt`):

* **removed nodes: 0**; **added nodes: 5**, all display-related
  (`/panel-poc-1p8`, DSI `panel@0`, its port/endpoint, TE pinctrl state);
* **changed properties: 10**, all display-related (MDSS/DPU/DSI0/PHY status,
  DSI `vdda-supply`, PHY `vdds-supply`, DSI output endpoint phandle/data-lanes/
  remote-endpoint, LDO14 phandle);
* `/soc@0/ufshc@1d84000`: unchanged, including **`limit-hs-gear = 3`**;
* `/soc@0/geniqup@cc0000/serial@c8c000/bluetooth`: unchanged (all 7 properties);
* `/soc@0/wifi@18800000`: unchanged (all 13 properties);
* Type-C Stage A nodes (`typec@1500`, `usb-vbus-regulator@1100`,
  `usb@a600000`): unchanged;
* `/chosen` and the `simple-framebuffer` topology: unchanged;
* internal DSI panel node present and status `okay`; display currently works.

## 7. Preferred long-term solution: matched kernel + complete module set

Build a new kernel and **all its modules** from the same source, config,
`Module.symvers` and toolchain, under a **distinct release** so the old kernel's
modules remain available for Stage A rollback:

1. Same source tag `v7.0.0-sm8150`; config from the installed kernel; set
   `CONFIG_LOCALVERSION="-sm8150-panel"` and `CONFIG_LOCALVERSION_AUTO=n`
   (expected release `7.0.0-sm8150-panel`), keep the panel driver symbol.
2. Same toolchain for kernel and modules (clang/LLD + pahole from one image).
3. Build `Image.gz` **and** `modules`; run `modules_install` into a staging root;
   keep the generated `Module.symvers` with the build record.
4. Install the module set into the rootfs as `/lib/modules/7.0.0-sm8150-panel/`
   (never overwrite `/lib/modules/7.0.0-sm8150/`, which belongs to the Stage A
   rollback kernel), run `depmod -b <rootfs> 7.0.0-sm8150-panel`.
5. Rebuild the initramfs for the new release (or confirm all boot-critical
   drivers are built-in) and package the new `Image.gz` + the verified panel DTB
   into a new `boot_a` image.
6. Flash/boot only with separate owner authorization; verify `uname -r`,
   `/proc/modules`, Wi-Fi/BT/input, and display; rollback remains Stage A
   `3b55051b…` plus the untouched old module directory.

This removes the BTF warning and the reliance on old module binaries entirely.

## 8. Recommendation

Because the static audit shows **only split-BTF validation failure** and no
demonstrable module ABI incompatibility, the lowest-risk next hardware step is
**one controlled Candidate B test** as a temporary recovery (restores Wi-Fi,
Bluetooth and keyboard with the existing modules, keeps the working display),
followed by the matched kernel+modules build as the durable solution.

### Candidate B one-test contract

* Image: `artifacts/internal-display/panel/boot-panel-btf.img`
  SHA-256 `1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263`,
  27 586 560 B.
* Kernel: `Image-btf.gz` `e84116eba258d6cbd9ea401067d4970ec63b6007c972308d5fbcaae5b8aac0d8`.
* DTB: `cddb43da69b446a4f7469efaca7674f8bcbbccb6f43ec16a26c765ad9e1aeba1`.
* Operation: flash `boot_a` only, then one reboot.
* Expected: fastboot `Sending/Writing boot_a OKAY`; display remains alive
  (boot animation/login prompt); `/proc/modules` non-empty; dmesg contains the
  one-time BTF-mismatch warning but **no** unknown-symbol/version/vermagic
  errors; `wlan0`, HCI/Bluetooth and keyboard input appear.
* Stop conditions: flash failure; no display after boot; `/proc/modules` still
  empty; any `Unknown symbol`, `disagrees about version`, `invalid module
  format`, `version magic`, module relocation error; kernel panic/oops.
* Rollback: flash Stage A `ufs-production-stageA.img`
  (`3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0`) to
  `boot_a`, reboot; slot B and userdata untouched.
* One experiment only; no automatic retry without new evidence.

**No hardware action has been taken in this audit. Explicit owner authorization
is required for the `boot_a` flash and separately for the reboot.**
