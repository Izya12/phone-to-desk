# XFCE installation record — GM1901 (postmarketOS "Nura edge")

Date: 2026-11-21 16:50–16:54 UTC (21:50–21:54 local). Requested by the owner:
"install xfce4 and all mandatory dependencies".

## 1. Result (OBSERVED)

| Item | Value |
|---|---|
| Package manager | `apk-tools 3.0.10`, aarch64, repos: pmOS main + Alpine edge main/community/testing |
| Command | `sudo apk update` then `sudo apk add --no-interactive xfce4` |
| APK exit status | `0` |
| Packages | 388 → **609** installed (`OK: 968.6 MiB in 609 packages`) |
| Key packages present | `xfce4`, `xfce4-session`, `xfwm4`, `thunar`, `xfce4-panel`, `xfce4-appfinder`, `xfce4-settings`, `xfce4-power-manager`, `xfdesktop`, `xfconf`, `exo`, `garcon`, `tumbler`, `thunar-volman`; session entry `/usr/share/xsessions/xfce.desktop` |
| Binary | `/usr/sbin/startxfce4` |
| Disk | `/` 1.0 GiB → 1.6 GiB used; 207.0 GiB free |
| Log | `artifacts/xfce/xfce4-install.log`, `artifacts/xfce/xfce4-install.err` |

Not installed by the `xfce4` metapackage: an X server (`xorg-server` absent),
display manager (`lightdm`/`greetd` absent), and input/video X drivers. XFCE is
installed, but a session cannot be started until an X server (and a usable
display/DRM path) exists. Current display state: no `/dev/dri` (mdss/DP disabled),
only `/dev/fb0` from simple-framebuffer.

## 2. Side effect: boot_a was automatically re-flashed by pmOS (IMPORTANT)

The `apk add` transaction executed the `postmarketos-mkinitfs` trigger, which
regenerated the initramfs and ran `boot-deploy`. `boot-deploy` rebuilt the
Android boot image from the **packaged** kernel/DTB and flashed it to `boot_a`
(log: `==> Flashing boot image`, `Flashing boot.img to 'boot_a'`,
`27566080 bytes copied`). This write was **not requested** by the owner and was
not covered by any display/slot approval.

| Artefact | SHA-256 | Notes |
|---|---|---|
| `boot_a` image now | `220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9` | 27 566 080 B, generated 16:51:38 UTC; identical to `/boot/boot.img` |
| DTB inside it | `8bcbe47d60a2f07299cb891699c492d01a80c73bbe34acc0d342ffef85f55e6a` (98 028 B) | equals the **packaged stock** `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` |
| Previous `boot_a` (validated Stage A) | `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` | 27 570 176 B; still on device as `/home/pmos/ufs-production-stageA.img` |
| Production BT/G3 image | `8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b` | `/home/pmos/ufs-production-bt4.img` |
| Android-era boot_a rollback | `470b330172236b3dcf872886cbc3d9139e91609fead706990bb8b585152a3e1d` | `/home/pmos/boot_a-rollback.img` |

Semantic diff of the new stock DTB against the working ones (offline, `libfdt`):

* **UFS `limit-hs-gear = <3>` is gone** (stock DTB has no such property) — the
  original HS-G4/UFS failure risk returns on the next boot;
* **Bluetooth fix is gone**: `geniqup@cc0000` and `serial@c8c000` are
  `disabled`, `/aliases/hsuart0` is missing, the `bluetooth` node is absent —
  no Bluetooth HID on the next boot;
* the Stage A Type-C/connector/USB-role additions are also absent.

The running kernel is unaffected (still the Stage A image in RAM; boot ID
unchanged), but **a reboot now would boot the stock-DTB image**. Do not reboot
until `boot_a` is restored.

## 3. Mitigation options (status)

**Phase 1 of the boot-deployment safety policy applied 2026-11-21 17:27 UTC**
(`/etc/deviceinfo` + protected Stage A DTB); full record and hashes:
`docs/boot-deployment-policy.md` §8. Earlier:

**Applied 2026-11-21 ~17:04 UTC under the owner recovery authorization:** (1)
`boot_a` restored from the verified Stage A image and read back as
`3b55051b…9586c`; (2) the boot-deploy DTB source
`/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` now holds the verified Stage A
DTB `e23b31e0…` (stock original backed up as
`…dtb.stock-20261121T1704Z`). Remaining risk and prepared (not applied)
prevention options are documented in `docs/recovery-2026-11-21-boot-a.md` §6.

Original option list:

1. **Restore `boot_a`** from the validated Stage A image (device copy
   `/home/pmos/ufs-production-stageA.img`, SHA-256 `3b55051b…`): a slot-A write,
   no reboot required. Verify with `head -c 27570176 /dev/disk/by-partlabel/boot_a | sha256sum`.
2. **Prevent recurrence:** place the known-good DTB (production `cca0e95e…` or
   Stage A `e23b31e0…`) at `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` so a
   future `boot-deploy` trigger appends the fixed DTB instead of the stock one.
   This is a rootfs write (package-owned file; a later kernel-package upgrade
   can overwrite it again).
3. Operational rule: after any `apk add/upgrade/del`, re-check
   `head -c <image-size> /dev/disk/by-partlabel/boot_a | sha256sum` and restore
   if it changed.

## 4. Evidence

`artifacts/xfce/`: `xfce4-install.log`, `xfce4-install.err`,
`20261121-1648-preflight.txt`, `20261121-1651-simulate.txt`,
`20261121-1653-boot-a-audit.txt`, `20261121-1654-boot-artifacts.txt`,
`20261121-1655-boot-a-prefix.txt`, `20261121-1656-restore-assets.txt`,
`20261121-1657-xfce-verify.txt`, `boot/new-boot.img`, `boot/new-boot-deploy.dtb`
(with `SHA256SUMS`).
