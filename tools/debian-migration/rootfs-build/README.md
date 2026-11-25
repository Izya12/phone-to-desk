# GM1901 Debian STAGE 1 build (offline rootfs + ext4 image)

Reproducible, network-independent-after-download build of a **Debian 13
"trixie" arm64** rootfs for the OnePlus 7 GM1901 native-Linux migration, baked
into a single sparse ext4 image with **no partition table**.

The image is deliberately **STAGE 1 = minimal**: systemd + sshd +
NetworkManager + BlueZ only. **No** Xorg, XFCE, display manager, AnyDesk or
browser. AnyDesk is a STAGE 4 item and never enters this image.

## Entry points

| Host | Command |
|---|---|
| Windows (documented) | `pwsh tools/debian-migration/rootfs-build/build-on-windows.ps1` |
| Any host with Docker + linux/arm64 binfmt | `bash tools/debian-migration/build-debian-rootfs.sh` |
| Inside the build container (called by the above) | `bash /tools/build-debian-rootfs.sh --inside` |

The Windows wrapper additionally creates/refreshes the NTFS **sparse**
placeholder and reports the real **allocated** size (Docker cannot report that
faithfully), then appends it to `manifest.txt`.

Everything runs in **exactly one** privileged `debian:trixie` **arm64** Docker
container. All staging happens in the container's own filesystem
(`/roots/debian`) so that uid/gid, modes, symlinks, hardlinks, device nodes,
xattrs, ACLs and file capabilities survive; only the final artifacts are
written to the Windows bind mount.

## Outputs

```
build/debian-rootfs/debian-root1.img      ext4, 8 GiB nominal, sparse, no partition table
build/debian-rootfs/rootfs.tar            same rootfs as tar (numeric owners/xattrs/ACLs)
build/debian-rootfs/manifest.txt          packages+versions+.deb/Release checksums, image
                                          SHA-256, module/firmware evidence, validation,
                                          free space, first-boot/SSH instructions
build/debian-rootfs/metadata-validation.txt   transcript of the inspection of the IMAGE
build/debian-rootfs/image.sha256
build/debian-rootfs/rootfs.tar.sha256
artifacts/debian-migration/rootfs/build-log.txt        full timestamped log
artifacts/debian-migration/rootfs/stage1-data/         dpkg -l, versions, checksums, verify
artifacts/debian-migration/rootfs/metadata-validation-stage1.txt
```

## Embedded device trees (offline sources, no device access)

* **Modules** — `build/m2-dp2p/staging/lib/modules/7.0.0-sm8150-panel`
  (825 `*.ko.zst`, verified M2 build output). Copied to
  `/lib/modules/7.0.0-sm8150-panel`, **decompressed to `.ko`** (removes any
  userspace-zstd dependency in libkmod), metadata regenerated with
  `depmod -b <rootfs> 7.0.0-sm8150-panel` (trixie kmod). The build asserts
  exactly **825** `.ko` and 0 `.ko.zst`, and records
  `modinfo -F vermagic` for three modules:
  `7.0.0-sm8150-panel SMP preempt mod_unload aarch64`.
* **Firmware** — `artifacts/debian-migration/firmware/lib-firmware`
  (91 entries = 83 files + 8 symlinks, 87.05 MB) copied verbatim to
  `/lib/firmware` and verified against
  `artifacts/debian-migration/firmware/SHA256SUMS` (91/91 OK).
  No Debian `firmware-*` package is installed.

## Configuration

* fstab: `/dev/loop1 / ext4 defaults 0 1` + devtmpfs/proc/sysfs/devpts/tmpfs
* hostname `gm1901-debian`, default target **multi-user.target** (no X)
* enabled: `ssh`, `NetworkManager`, `bluetooth`, `chrony`,
  `serial-getty@ttyMSM0` (PLAIN getty), `gm1901-ssh-hostkeys`
* **no autologin / no getty overrides** (asserted)
* user `pmos` UID/GID **10000**, `/home/pmos`, groups
  sudo,audio,video,render,plugdev,netdev,bluetooth,input
* **SSH is public-key only**: `/etc/ssh/sshd_config.d/10-gm1901-stage1.conf`
  sets `PasswordAuthentication no`, `KbdInteractiveAuthentication no`,
  `PermitRootLogin no`, `PubkeyAuthentication yes`; effective values are
  asserted with `sshd -T -C user=pmos,host=x,addr=1.2.3.4` inside the image
* **sensitive modes enforced + asserted** (Gate-0 META-6): `/root` 700,
  `/home/pmos`(+`.ssh`) 700, `authorized_keys` 600, `/etc/shadow`+`/etc/gshadow`
  640 root:shadow, `/etc/sudoers` 440, `/etc/sudoers.d` 750, `/etc/ssh` 755
* SSH: owner's **public** key at `/home/pmos/.ssh/authorized_keys` (0600
  pmos:pmos); host keys stripped from the image and generated on first boot
* credentials: **no password stored anywhere**; sudo is **normal
  password-required** sudo (pmos in `sudo` group) with a build assertion
  `grep -R NOPASSWD /etc/sudoers /etc/sudoers.d = 0`
* `/etc/machine-id` empty (generated on first boot)
* `/lib/modules/7.0.0-sm8150-panel/README` documents the tree provenance

### Setting the pmos password before GATE 1 (owner, offline)

`tools/debian-migration/rootfs-build/set-owner-password.sh` — **interactive
only** (refuses non-TTY stdin/stdout), mounts the image read-write, runs
`chroot … passwd pmos` (+ optional root), unmounts. The password is never
written to the repo, a log or an artifact — only into the image's
`/etc/shadow`:

```
docker run --rm -it --privileged --platform linux/arm64 \
  -v C:\AI\phone-to-desk\build\debian-rootfs:/work \
  -v C:\AI\phone-to-desk\tools\debian-migration\rootfs-build:/tools:ro \
  debian:trixie bash /tools/set-owner-password.sh
```

In-image rotation/verification: `sudo /usr/local/sbin/gm1901-firstboot-setup`.

## Build method / key checks

1. `debootstrap --variant=minbase` trixie arm64 into `/roots/debian`
   (container-local), then one `apt-get update` + one package install
   (`--no-install-recommends`, exact set in `packages-stage1.txt`).
2. `policy-rc.d` blocks daemon starts during install; static configs, account,
   services, machine-id/SSH-key hygiene; anti-kernel-hook verification
   (`linux-image-*`, `linux-headers-*`, `flash-kernel`, `u-boot-tools`,
   `initramfs-tools*`, `firmware-*` are forbidden and fail the build).
3. Module and firmware trees embedded and verified.
4. Offline validation in the arm64 chroot: `dpkg --audit`, `apt-get check`,
   `ldconfig -p` + glibc/libsystemd/`ld-linux-aarch64.so.1` (AnyDesk
   prerequisites), `systemd-analyze verify` over all installed units
   (expected noise documented), enabled-unit checks, no-kernel/-firmware
   checks, no-autologin and no-NOPASSWD assertions.
5. `rootfs.tar` written.
6. Image: `truncate -s 8G` (NTFS-sparse placeholder) then
   `mke2fs -t ext4 -F -L gm1901-debian1 -U <fixed-uuid> -m 0 -d /roots/debian`
   and `e2fsck -f`. Then the **produced image is loop-mounted and inspected**:
   setuid bits (`/usr/bin/passwd`, `/usr/bin/sudo` = 4755), `/etc/shadow`
   0640 root:shadow, `/sbin/init -> systemd`, `/etc/mtab`, unit file modes,
   `getcap -r /`, module/firmware counts + in-image SHA256SUMS check,
   `dpkg --root=<mnt> --audit`, CRLF/case-collision checks, metadata diff
   staging vs image, and a chroot sanity run.
7. The validated image is copied with `cp --sparse=always` (only allocated
   extents written, so the NTFS file stays sparse) and the SHA-256 is
   compared container-local vs host.

## Notes / limitations

* Package content comes from `deb.debian.org` at build time; exact versions
  and installed `.deb` SHA-256 checksums are recorded in `manifest.txt`.
  Bit-identical rebuilds are not promised (install timestamps, apt state),
  but the package set and checksums are pinned in the manifest.
* `systemd-analyze verify` over every installed unit prints "Failed to"
  lines for units of optional components that are not installed; the build
  fails only on syntax-level errors (see `stage1-data/systemd-analyze-*`).
* **UNTESTED**: the image has never been booted on the phone. Boot wiring
  (`fastboot boot` initramfs → loop1) is the next hardware gate. Console
  serial name is assumed `ttyMSM0` (Qualcomm GENI UART); the getty there is
  plain (login requires the password set offline).
* The WiFi/Bluetooth firmware works only with the matching M2 kernel; the
  image ships the verified blobs from the device but nothing here proves
  radio operation on this rootfs.
