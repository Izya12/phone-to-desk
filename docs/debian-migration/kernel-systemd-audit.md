# Debian 13 arm64 + systemd on the M2 kernel — kernel/systemd compatibility audit

**Phase A deliverable (task-2).** Date: 2026-11-22. Author role: kernel/systemd compatibility auditor.
Status: **kernel-side support verified on the running M2 kernel; Debian 13 + systemd boot NOT performed
and NOT claimed (UNTESTED Stage-1 hardware gate, §0/§8.3).** No device writes were made (all device
access was read-only SSH). No containers are used after the owner's resource direction of 2026-11-22
(§1.2). Companion raw evidence: `artifacts/debian-migration/kernel/` (index in `EVIDENCE-INDEX.md`).

Evidence labels used throughout: **OBSERVED** (measured on this unit / this exact tree), **UPSTREAM**
(upstream source/docs), **INFERRED** (logical derivation with stated basis), **UNTESTED** (not executed;
explicitly not claimed), **FAILED** (attempted and failed).

---

## 0. Verdict

> **KERNEL-SIDE VERDICT: YES — the M2 kernel (`7.0.0-sm8150-panel #5`) provides every kernel
> requirement that systemd 257 documents, in the required state, hardware-verified on this device
> (the running kernel's `/proc/config.gz` is byte-identical to the audited config; the interfaces are
> live in `/proc`/`/sys` right now). No kernel rebuild and no kernel-config change is required for
> systemd.**
>
> **WHAT IS NOT CLAIMED: Debian 13 has not been booted with systemd on this device and is therefore
> NOT claimed to be "verified" or "compatible" end-to-end.** This document establishes only that
> *nothing in the kernel blocks* a Debian 13 arm64 + systemd boot; proof requires the Stage-1 hardware
> test defined in §8.3. Any statement of the form "systemd compatibility verified" would be premature
> and is explicitly avoided.

Precise decomposition of the verdict:

| Layer | Status | What "status" means here |
|---|---|---|
| Kernel support for systemd's documented requirements | **PASS — hardware-verified** | every required `CONFIG_*` is in the required state in the *running* kernel; interfaces observed live |
| Kernel support for Debian's kernel-independent userspace (udev, journald, seccomp/BPF, PSI, kmod, cgroups) | **PASS — interfaces verified on device** | the kernel interfaces exist and behave; Debian's userspace has not yet run against them |
| Debian 13 + systemd actually booting (Stage 1) | **UNTESTED** | hardware gate, not performed; §8.3 defines the minimal test |
| Desktop / full "phone as a desk" (Xorg, audio, touch, GPU) | **UNTESTED / partly unsupported by DT** | out of scope of the Stage-1 claim; §6 lists the DT gaps |

The systemd requirement matrix has **zero FAIL items**. All required interfaces are present; the
deviations from upstream recommendations and from Debian's own arm64 config are either non-functional
(RT group scheduling, missing `sch_fq_codel`) or optional feature absences (classic LSMs, hibernate,
signed verity, WEXT, cgroup misc/rdma/`io.weight`) and are documented below as
MARGINAL/cosmetic/feature-absence rather than inflated into blockers.

Precise statement of the result:

| Question | Answer | Basis |
|---|---|---|
| Does systemd 257 meet its own minimum kernel baseline (≥ 5.4 recommended)? | **Yes** — kernel 7.0.0 | UPSTREAM README v257.13 + OBSERVED `uname -a` |
| Are all systemd *required* `CONFIG_*` options set as required? | **Yes** — every one present in the required state | OBSERVED config (`/proc/config.gz`, SHA-256 identical to the build config) |
| Is cgroup v2 available with the controllers systemd needs (`cpu memory io pids`)? | **Yes** — unified hierarchy already mounted, all four controllers live and functional | OBSERVED `/proc/cgroups`, `/sys/fs/cgroup`, child-cgroup files |
| Are the kernel interfaces Debian's kernel-independent userspace needs (udev 257, journald, seccomp/BPF, PSI, oomd, kmod) present? | **Yes — interfaces present and live on the device** | OBSERVED config + runtime; running Debian userspace itself is UNTESTED |
| Is any kernel rebuild required to satisfy systemd's kernel requirements? | **No** | this audit |
| Is any kernel rebuild *recommended* for a better Debian match? | **No — not worth a rebuild.** The single upstream recommendation that is not met (`CONFIG_RT_GROUP_SCHED=n`) has no boot/functional impact on this device | §4 |

**Conditions attached to the verdict** (these are boot-integration/userspace items, not kernel defects;
they are the practical boundary of "unchanged kernel"):

1. The new Debian boot image must replace the Android-shaped command line. The current M2 cmdline
   contains `skip_initramfs`, `init=/init` and an Android `root=PARTUUID=…` (OBSERVED, §1); a
   `fastboot boot` image that carries those tokens cannot start a Debian initramfs. The kernel needs
   no change — only the boot-image cmdline (this belongs to the Phase B initramfs task).
2. The Debian rootfs must carry the exact M2 module tree (`/lib/modules/7.0.0-sm8150-panel`, 825
   `.ko.zst`, vermagic `7.0.0-sm8150-panel SMP preempt mod_unload aarch64`) and the verified
   `/lib/firmware` tree (OBSERVED in §1.1/§6; decompression fallback in §8.4 D4).
3. Qualcomm userspace (`rmtfs`, `tqftpserv`, `qcom_pd_mapper`) is needed for **modem/WLAN firmware**
   bring-up, not for systemd. Without it the machine still boots systemd; it may simply have no Wi-Fi
   (remote-access risk, §10 R1).

### 0.1 Kernel-side PASS vs Debian-side adaptation (required distinction)

To keep the claim honest and actionable, every item in this audit is one of the two:

| Class | Meaning | Examples from this audit |
|---|---|---|
| **KERNEL-SIDE — PASS, no change** | the running M2 kernel already provides it; nothing to do | devtmpfs/tmpfs/proc/sysfs/devpts/mqueue, unified cgroup v2 + `cpu memory io pids cpuset`, namespaces, seccomp+filter, inotify/fhandle/uevent, autofs, EXT4/loop/overlay, USB gadget/NCM, DRM/MDSS/DSI/DP, PSI/MEMCG, BPF+BTF, audit/keys/watchdog/RTC driver, in-kernel `zstd` module decompression (`/sys/module/compression=zstd`), firmware `.zst` decompression (`FW_LOADER_COMPRESS_ZSTD=y`) |
| **DEBIAN-SIDE — adaptation required** | Debian userspace must be prepared/ordered to use the kernel as-is; no kernel change | transplant the 825-file M2 module tree (and/or decompress it — see §8.4 item D4); transplant the 87.4 MB `/lib/firmware`; install **no Debian kernel and no `linux-image-*`**; accept AppArmor/SELinux inertness (don't rely on them); start `rmtfs`/`tqftpserv` and load `qcom_pd_mapper` before NetworkManager; keep NetworkManager+wpa_supplicant as the network stack; `systemd-timesyncd` + `hwclock --systohc` for the RTC offset; custom initramfs + boot-image cmdline |
| **OUT OF SCOPE / UNTESTED** | not claimed by this audit | actual Debian boot; desktop; audio; touch; USB host; GPU |

---

## 1. Evidence base and identity chain

### 1.1 Inputs used

| Input | Identifier / SHA-256 | Label |
|---|---|---|
| M2 build config `build/m2-dp2p/config-m2-dp2p.aarch64` | `498c7381…a41fe3`, 252 641 B | OBSERVED |
| Running-kernel config from device `/proc/config.gz` | **byte-identical** to the build config (line-by-line compare: no differences; SHA-256 `498c7381…a41fe3`) | OBSERVED |
| Running kernel | `Linux 7.0.0-sm8150-panel #5 SMP PREEMPT Sun Nov 22 06:56:08 UTC 2026 aarch64`, tainted=0 | OBSERVED |
| M2 boot image `build/m2-dp2p/boot-m2-dp2p.img` | `f92c067e…5a04b95`, 27 590 656 B (flashed once, currently running) | OBSERVED |
| Kernel source `build/kernel-src` | git tag `v7.0.0-sm8150`, commit `8e126dbc…` (pristine SM8150 fork tree) | OBSERVED |
| Debian 13 arm64 kernel config | `linux-config-6.12` 6.12.117-1, `config.arm64_none_arm64` (4K pages), extracted in `debian:trixie-slim` Docker | OBSERVED |
| Debian 13 systemd/udev/kmod packages | systemd/udev `257.13-1~deb13u1`, kmod `34.2-2`, apparmor `4.1.0-1` (trixie archive, inspected in Docker) | OBSERVED |
| systemd requirements list | upstream `README` at tag `v257.13` (fetched 2026-11-22, HTTP 200) | UPSTREAM |
| Prior initramfs audit | `artifacts/m2-preflight/initramfs-audit.txt` | OBSERVED (prior session) |
| Shared ground truth | `docs/debian-migration/_established-facts.md` | mixed, re-verified where used |

**Identity proof (decisive for the whole document).** `/proc/config.gz` is enabled
(`CONFIG_IKCONFIG=y`, `CONFIG_IKCONFIG_PROC=y`) and the decompressed running config is **byte-for-byte
identical** to `build/m2-dp2p/config-m2-dp2p.aarch64`. Therefore every config claim below describes the
kernel that is actually running, not merely a build-side file. Raw proof:
`artifacts/debian-migration/kernel/device/running-kernel-config.txt` and §2 of
`00-BUILD-IDENTITY.txt`.

### 1.2 Method

* Config: every symbol read from the config text, including `# CONFIG_X is not set` lines (4438 such
  lines parsed; 7537 `CONFIG_*` symbols total). Curated matrices:
  `02-systemd-requirements-matrix.tsv`, `03-config-gaps-vs-debian.tsv`, `config-matrix.tsv`.
* Runtime: four read-only SSH probe batches (`device/probe.sh`, `device/probe2.sh`, plus one-liners for
  taint sysctls and for module-decompression/firmware state); no writes, no sudo, no reboot, no module
  load. Outputs under `device/`.
* Source: `build/kernel-src` used to confirm drivers exist and to read Kconfig, DT and cgroup
  documentation (e.g. `block/blk-iocost.c`, `drivers/soc/qcom/qcom_pd_mapper.c`,
  `Documentation/admin-guide/cgroup-v2.rst`).
* Debian: real trixie packages inspected in `docker run --platform linux/arm64 debian:trixie-slim`
  (version candidates, unit files, sysctl.d contents, kernel config). **Per the owner's resource
  direction of 2026-11-22, container/emulated-arm64 work was stopped after that inspection; all
  container processes started by this task were terminated and no further container research was
  done.** Everything essential was already captured; the one remaining Debian-package uncertainty is
  recorded as an open question in §12 (O1) rather than pursued in a container.
* Nothing was executed as Debian-on-device. The actual first boot is an **UNTESTED** hardware gate
  owned by Phase C/D; this document is static + config + live-kernel evidence.

### 1.3 Limitations (stated honestly)

1. **No systemd instance was ever run on this device.** The verdict is derived from the exact running
   kernel's interfaces/config plus Debian's actual packages and systemd's documented requirements.
   A real boot remains the only proof of end-to-end integration (hardware gate).
2. `build/kernel-src` is the **pristine fork tree**, not the patched M2 build tree. The two M2-local
   additions (built-in `guacamoleb_panel_*` driver, libfdt-edited DTB) are documented in
   `docs/internal-display-drm-panel.md`; their presence in the running image is evidenced by
   `System.map` symbols (59 `guacamoleb_panel*` hits) and runtime DRM state, not by that source tree.
3. `/sys/fs/pstore` contents and `ramoops` parameters are root-only; read attempt returned
   `Permission denied` (FAILED for that read, UNTESTED content). `CONFIG_PSTORE_RAM=y` itself is
   OBSERVED in config and pstore is mounted.
4. systemd's `--version` feature string could not be executed from the extracted package
   (`libsystemd-core-257.so` lives in a separate Debian binary package); the compile-time
   AppArmor/SELinux/seccomp linkage is nevertheless proven by `systemd`'s `Depends: libapparmor1,
   libselinux1, libseccomp2` (OBSERVED).

### 1.4 Two corrections to `_established-facts.md` §4 (found during this audit)

| Established fact said | What the audit found | Impact |
|---|---|---|
| "LSM order is `landlock,lockdown,yama,loadpin,safesetid,ipe,bpf`" | That is the **`CONFIG_LSM` ordering string**, but only `CONFIG_BPF_LSM=y` is actually compiled in; `SECURITY_LANDLOCK/YAMA/LOADPIN/SAFESETID/LOCKDOWN_LSM/IPE/APPARMOR` are all `n` (`SECURITY_SELINUX` absent). Runtime `/sys/kernel/security/lsm` = **`capability,bpf`** (OBSERVED). | None for systemd; the string was misleading, the effect is "no classic LSM". |
| Battery/fuel-gauge sysfs "not exposed" | Probe now shows `qcom-battery` (capacity 60 %, temp 24.0 °C, voltage 4 193 348 µV) and `pm8150b-charger` (OBSERVED, `runtime-probe…txt` §power). Prior read was probably taken before the fuel-gauge module bound. | Positive; no blocker either way. |

---

## 2. systemd requirement matrix (kernel side)

Source of requirements: **UPSTREAM** systemd `README` v257.13 (full requirement list stored verbatim in
`artifacts/debian-migration/kernel/01-SYSTEMD-README-REQUIREMENTS-v257.13.txt`). Config values are
**OBSERVED** from the running kernel's config; runtime states are **OBSERVED** from the probes.
The machine-readable version of this table is
`artifacts/debian-migration/kernel/02-systemd-requirements-matrix.tsv`.

### 2.1 Mandatory interfaces

| # | systemd requirement (upstream wording) | Config symbol | M2 | Runtime proof | Verdict |
|---|---|---|---|---|---|
| 1 | `CONFIG_DEVTMPFS` | `DEVTMPFS` | `y` | `/dev` mounted `devtmpfs` (`/proc/mounts`) | **PASS** |
| 2 | `CONFIG_CGROUPS` ("OK to disable all controllers") | `CGROUPS` | `y` | `/proc/cgroups`, cgroup2 mounted | **PASS** |
| 3 | `CONFIG_INOTIFY_USER` | `INOTIFY_USER` | `y` | `max_user_watches=60782`, `max_user_instances=128` | **PASS** |
| 4 | `CONFIG_SIGNALFD` | `SIGNALFD` | `y` | config (syscall, no sysfs probe) | **PASS** |
| 5 | `CONFIG_TIMERFD` | `TIMERFD` | `y` | config | **PASS** |
| 6 | `CONFIG_EPOLL` | `EPOLL` | `y` | `max_user_watches=1 712 550` | **PASS** |
| 7 | `CONFIG_UNIX` (requires `CONFIG_NET`) | `UNIX`/`NET` | `y`/`y` | config; socket stack in use by SSH | **PASS** |
| 8 | `CONFIG_SYSFS` | `SYSFS` | `y` | `/sys` mounted | **PASS** |
| 9 | `CONFIG_PROC_FS` | `PROC_FS` | `y` | `/proc` mounted | **PASS** |
| 10 | `CONFIG_FHANDLE` (libudev, mount handling) | `FHANDLE` | `y` | config | **PASS** |
| 11 | `CONFIG_SYSFS_DEPRECATED=n` (udev fails otherwise) | `SYSFS_DEPRECATED` | symbol absent in 7.0 (cannot be enabled) | n/a | **PASS** |
| 12 | `CONFIG_UEVENT_HELPER_PATH=""` (legacy hotplug off) | `UEVENT_HELPER` / `_PATH` | `y` / `""` | config: exactly the required state | **PASS** |
| 13 | `CONFIG_FW_LOADER_USER_HELPER=n` | `FW_LOADER_USER_HELPER` | `n` | config | **PASS** |
| 14 | `CONFIG_DMIID` (udev rules, virt detection) | `DMIID` | `y` | config (non-DMI platform; udev does not require actual SMBIOS) | **PASS\*** |
| 15 | `CONFIG_BLK_DEV_BSG` (`/dev/disk` symlinks) | `BLK_DEV_BSG` | `y` | `/dev/bsg` exists | **PASS** |

`*` PASS\*: the option is enabled as systemd asks; on this devicetree platform there is no SMBIOS
content, which only affects `systemd-detect-virt`/credential-from-SMBIOS features. Cosmetic.

### 2.2 Namespaces, security, cgroup controllers

| # | systemd requirement | Config symbol | M2 | Runtime proof | Verdict |
|---|---|---|---|---|---|
| 16 | `CONFIG_NET_NS` — **effectively required** (`systemd-localed` etc. use `PrivateNetwork=`) | `NET_NS` | `y` | `/proc/self/ns/net=4026531833` | **PASS** |
| 17 | `CONFIG_USER_NS` (`PrivateUsers=`) | `USER_NS` | `y` | `/proc/self/ns/user`; `max_user_namespaces=31476` | **PASS** |
| 18 | cgroup namespace (kernel ≥ 4.6) | `CGROUPS`+`NAMESPACES` | `y`/`y` | `/proc/self/ns/cgroup=4026531835` | **PASS** |
| 19 | time namespace (kernel ≥ 5.6) | `TIME_NS` | `y` | `/proc/self/ns/time` | **PASS** |
| 20 | `CONFIG_SECCOMP` + `CONFIG_SECCOMP_FILTER` (seccomp support) | both | `y`/`y` | `actions_avail = kill_process kill_thread trap errno user_notif trace log allow` | **PASS** |
| 21 | `CONFIG_KCMP` (kcmp syscall; not needed after 6.10) | `KCMP` | `y` | config | **PASS** |
| 22 | `CONFIG_PSI` + `CONFIG_MEMCG` (systemd-oomd) | both | `y`/`y` | `/proc/pressure/{cpu,io,memory,irq}` live; `cgroup.pressure=1`; `memory.max/stat` in cgroups | **PASS** |
| 23 | `CONFIG_CGROUP_SCHED` + `CONFIG_FAIR_GROUP_SCHED` (`CPUShares=`) | both | `y`/`y` | `cpu.weight=100` in child cgroup | **PASS** |
| 24 | `CONFIG_CFS_BANDWIDTH` (`CPUQuota=`) | `CFS_BANDWIDTH` | `y` | `cpu.max="max 100000"` in child cgroup; `cpu.max.burst` present | **PASS** |
| 25 | `CONFIG_BPF_SYSCALL`, `CONFIG_BPF_JIT`, `CONFIG_HAVE_EBPF_JIT`, `CONFIG_CGROUP_BPF` (`IPAddressDeny=`, `SocketBind=`, device cgroup) | all four | `y`,`y`,`y`,`y` | `/sys/fs/bpf` mounted; BPF JIT default on | **PASS** |
| 26 | `CONFIG_BPF_LSM` + `CONFIG_DEBUG_INFO_BTF` + LSM contains `bpf` (`RestrictFileSystems=`) | `BPF_LSM`,`DEBUG_INFO_BTF`,`LSM="…,bpf"` | `y`,`y`, string yes; only bpf LSM built | `/sys/kernel/security/lsm=capability,bpf`; `/sys/kernel/btf/vmlinux` 7 276 856 B | **PASS** |
| 27 | `CONFIG_RT_GROUP_SCHED=n` (upstream **recommendation**, not requirement) | `RT_GROUP_SCHED` | **`y`** | config | **MARGINAL** — see §4.1 |

### 2.3 Filesystems, networking, power, misc

| # | systemd requirement | Config symbol | M2 | Runtime proof | Verdict |
|---|---|---|---|---|---|
| 28 | `CONFIG_IPV6` (strongly recommended) | `IPV6` | `m` | module `ipv6` loaded; `/proc/sys/net/ipv6/conf/all/disable_ipv6=0` | **PASS** |
| 29 | `CONFIG_AUTOFS_FS` | `AUTOFS_FS` | `y` | autofs in `/proc/filesystems`; `/dev/autofs` | **PASS** |
| 30 | `CONFIG_TMPFS_XATTR` | `TMPFS_XATTR` | `y` | config | **PASS** |
| 31 | `CONFIG_TMPFS_POSIX_ACL`, `CONFIG_EXT4_FS_POSIX_ACL` | both | `y`/`y` | config; ext4 root mounted rw | **PASS** |
| 32 | `CONFIG_NET_SCHED` (+ optional `NET_SCH_FQ_CODEL`) | `NET_SCHED` / `NET_SCH_FQ_CODEL` | `y` / **`n`** | config | **PASS** for NET_SCHED; **MARGINAL** for fq_codel (optional) — §4.2 |
| 33 | `CONFIG_SUSPEND` (systemd sleep/suspend) | `SUSPEND` | `y` | `/sys/power/state = freeze mem`, `mem_sleep=[s2idle]` | **PASS** |
| 34 | `CONFIG_AUDIT` (systemd uses audit; container caveat only) | `AUDIT` | `y` | config | **PASS** |
| 35 | `/dev/kmsg` for journald | `PRINTK` (default on) | on | `/dev/kmsg` `crw-r--r-- 1,11`; `dmesg_restrict=0` | **PASS** |
| 36 | `CONFIG_KEYS` | `KEYS` | `y` | `/proc/sys/kernel/keys/maxkeys=200`, `maxbytes=20000` | **PASS** |
| 37 | `CONFIG_COREDUMP` + `CONFIG_ELF_CORE` (systemd-coredump) | both | `y`/`y` | config | **PASS** |
| 38 | `CONFIG_BINFMT_MISC` (systemd-binfmt) | `BINFMT_MISC` | `m` | module present (`…/fs/binfmt_misc.ko.zst`), not loaded at probe; module auto-load by mount | **PASS** (module) |
| 39 | `CONFIG_CHECKPOINT_RESTORE` (systemd-nspawn only) | `CHECKPOINT_RESTORE` | `y` | config | **PASS** (optional) |
| 40 | `CONFIG_WATCHDOG_CORE` (`RuntimeWatchdogSec=`) | `WATCHDOG_CORE` | `y` | `/dev/watchdog`, `/dev/watchdog0`; `qcom_wdt` loaded | **PASS** |
| 41 | RTC for initial clock (`CONFIG_RTC_CLASS`, `RTC_HCTOSYS`) | both | `y`/`y` | `/dev/rtc0` (`rtc-pm8xxx`), **time reads 1970-01-04** | **PASS\*** — config yes; clock content broken, see §4.9 / R2 |
| 42 | `CONFIG_EFIVAR_FS`, `CONFIG_EFI_PARTITION` (UEFI systems) | `EFIVAR_FS`,`EFI_PARTITION` | `y`,`y` | no `/sys/firmware/efi` → not a UEFI system | **N/A** (EFI_PARTITION used for GPT: pass) |
| 43 | `CONFIG_DM_VERITY_VERIFY_ROOTHASH_SIG` (signed Verity) | `DM_VERITY` | `n` | not used by this target | **N/A** |
| 44 | `CONFIG_DMI`+`DMI_SYSFS` (SMBIOS credentials) | `DMI=y`,`DMI_SYSFS=n` | non-x86, no SMBIOS | **N/A** |
| 45 | systemd taint pre-conditions: `/run` exists, `/var/run→/run`, overflowuid/gid=65534, UID range 0…65534, unified cgroups | — | `/run` dir; `/var/run → ../run`, `/var/lock → ../run/lock`; `overflowuid=65534`, `overflowgid=65534`; `cap_last_cap=40`; cgroup2 unified | **PASS** (no taint flag would be raised on these) |

**Matrix summary: PASS 40, PASS\* 2, MARGINAL 2, N/A 3, FAIL 0.**

---

## 3. cgroup v2 analysis (systemd's most critical dependency)

### 3.1 Live hierarchy state — OBSERVED

```
/proc/mounts:
  cgroup2 /sys/fs/cgroup cgroup2 rw,nosuid,nodev,noexec,relatime,nsdelegate 0 0
/proc/self/mountinfo:
  43 27 0:33 / /sys/fs/cgroup rw,nosuid,nodev,noexec,relatime - cgroup2 cgroup2 rw,nsdelegate
/sys/fs/cgroup/cgroup.controllers        = cpuset cpu io memory hugetlb pids
/sys/fs/cgroup/cgroup.subtree_control    = cpuset cpu io memory hugetlb pids
/sys/fs/cgroup/cgroup.stat               = nr_descendants 1317  nr_subsys_cpuset 1318  nr_subsys_cpu 1318
```

* **Unified hierarchy only** — exactly one cgroup mount, type `cgroup2` (OBSERVED).
* **No controller is pinned to a v1 hierarchy.** `/proc/cgroups` lists the legacy controller names
  (`cpu cpuacct blkio devices freezer net_cls perf_event net_prio hugetlb pids`) but **every one has
  `hierarchy 0`** — i.e. none is attached to a v1 hierarchy; the controllers are available to the
  unified hierarchy (OBSERVED, `runtime-probe-20261122.txt` §cgroups-proc).
* 1318 child cgroups exist today (created by the pmOS OpenRC `cgroups` service) — this is a live
  functional demonstration that cgroup v2 creation and controller attachment work on this kernel, not
  just a mount.
* `nsdelegate` mount option is present (kernel ≥ 5.7 feature): cgroup-namespace-scoped delegation is
  supported. systemd mounts `/sys/fs/cgroup` itself with `nsdelegate`; the kernel capability is
  demonstrated by the current mount.

### 3.2 Controllers systemd actually requires — all present and functional

systemd's slice/resource-control model needs **`cpu`, `memory`, `io`, `pids`** (plus `cpuset` for
`AllowedCPUs=`); the requirement is stated in systemd's own code/NEWS and confirmed by the runtime file
inventory of a real child cgroup (`/sys/fs/cgroup/c1/`, OBSERVED):

| Controller | Child-cgroup files observed | systemd feature enabled | Verdict |
|---|---|---|---|
| `cpu` | `cpu.max="max 100000"`, `cpu.max.burst`, `cpu.weight=100`, `cpu.weight.nice`, `cpu.stat`, `cpu.idle`, `cpu.pressure` | `CPUQuota=`, `CPUShares=`, `CPUWeight=` | **PASS** |
| `memory` | `memory.max="max"`, `memory.current`, `memory.stat`, `memory.peak`, `memory.oom.group`, `memory.reclaim`, `memory.swap.{current,max,high,peak}`, `memory.pressure` | `MemoryMax=`, `MemoryHigh=`, `MemorySwapMax=`, systemd-oomd | **PASS** |
| `io` | `io.max` (throttling), `io.stat`, `io.bfq.weight` | `IOReadBandwidthMax=`, `IODeviceWeight=` (BFQ form) | **PASS** (see §3.4 for `io.weight` nuance) |
| `pids` | `pids.max="max"`, `pids.current`, `pids.peak` | `TasksMax=` | **PASS** |
| `cpuset` | `cpuset.cpus.effective=0-7`, `cpuset.cpus.exclusive*`, `cpuset.partition` | `AllowedCPUs=`, CPU pinning | **PASS** |
| `hugetlb` | `hugetlb.*` per-size files | unused by Debian defaults | present |

Generic cgroup-v2 management files are present in non-root cgroups:
`cgroup.kill`, `cgroup.freeze`, `cgroup.events` (`populated 0 / frozen 0`), `cgroup.pressure`,
`cgroup.type=domain`, `cgroup.procs`, `cgroup.threads`, `cgroup.max.{depth,descendants}` — OBSERVED.
This means systemd's modern kill/freeze/pressure paths (`KillUnit`, `FreezeUnit`, `MemoryPressureWatch=`,
`cgroup.kill` fast teardown) have the interfaces they probe for. (`cgroup.type/cgroup.kill/cgroup.freeze`
are intentionally absent at the **root** cgroup itself and were correctly absent there.)

### 3.3 `nsdelegate` and delegation

`nsdelegate` makes delegation robust inside cgroup namespaces: a delegated subtree root cannot be
escaped via `..`, and namespace-root controllers behave properly with `CLONE_INTO_CGROUP` (kernel ≥
5.7). Both `CONFIG_CGROUP_BPF` and `CONFIG_CLONE_INTO_CGROUP`-equivalent support are present
(`CONFIG_CGROUP_BPF=y`; kernel 7.0). systemd 257 uses `CLONE_INTO_CGROUP` for `systemd-executor`
spawning — kernel 7.0 is far above the ≥ 5.7 needed. **PASS.**

### 3.4 Two honest nuances, neither a blocker

1. **`io.weight` is absent** on this kernel (OBSERVED: child cgroups expose `io.bfq.weight`,
   `io.max`, `io.stat` but not `io.weight`). Cause: the generic proportional `io.weight` file is
   implemented by the iocost controller — `block/blk-iocost.c:3510` defines `.name = "weight"` — and
   `CONFIG_BLK_CGROUP_IOCOST` is **not set** on M2; BFQ's group scheduling (`CONFIG_BFQ_GROUP_IOSCHED=y`)
   provides its own `io.bfq.weight` instead. Effect: a unit setting `IOWeight=`/`IODeviceWeight=` would
   be a no-op (systemd logs, does not fail). **No Debian 13 default unit sets these.** Cosmetic.
2. **Root `cgroup.subtree_control` is currently pre-enabled** by the pmOS `cgroups` service. On a clean
   Debian boot systemd performs this itself from scratch (the initramfs does not enable controllers);
   controllers remaining enabled is also acceptable to systemd. There is no v1 residue to clean up
   (`cgroup_no_v1` is not needed). **PASS.**

**§3 verdict: kernel-side cgroup v2 support is complete for systemd on this kernel — PASS.
Whether systemd itself uses it successfully is UNTESTED (Stage-1 hardware gate, §8.3).**

---

## 4. Kernel-config gaps vs Debian 13 expectations

Comparison basis: **UPSTREAM/OBSERVED** Debian 13 arm64 kernel config (`linux-config-6.12`
6.12.117-1, 4K-page variant) extracted in Docker, vs the OBSERVED M2 config. Full row-by-row table:
`artifacts/debian-migration/kernel/03-config-gaps-vs-debian.tsv`. Below are the differences that
actually exist; each is assessed for real impact. (Cosmetic differences with zero behavioural impact —
`DEVTMPFS_MOUNT`, `IKCONFIG`, `KEXEC_FILE`, `TMPFS_INODE64`, `CGROUP_MISC`, `CGROUP_RDMA`,
`SECURITY_DMESG_RESTRICT`, `SECURITY_PERF_EVENTS_RESTRICT` — are listed in the TSV and not inflated here.)

### 4.1 `CONFIG_RT_GROUP_SCHED=y` — the only unmet upstream *recommendation* (MARGINAL)

* M2 `y`; Debian `n`; systemd README: *"We recommend to turn off Real-Time group scheduling … CONFIG_RT_GROUP_SCHED=n"* (UPSTREAM).
* Consequence with `=y`: RT scheduling bandwidth is accounted per cgroup, so a service that wants
  `LimitRTPRIO=`/RT policy must also be given an RT runtime budget; otherwise RT scheduling is
  effectively unavailable to userspace. systemd is expected to boot and work normally (documented
  upstream behaviour — this is an RT-budget limitation only; not device-verified, since no boot has
  occurred); no service in a Debian default install requests RT scheduling (PipeWire JACK-RT is the
  usual exception — audio is not functional on M2 anyway, §6).
* Minimal change if a rebuild ever happened: set `CONFIG_RT_GROUP_SCHED=n` and rebuild (`Image.gz` +
  DTB only; no module set change). **Recommendation: do NOT rebuild for this.**
* Verdict: **MARGINAL / cosmetic**, no boot impact.

### 4.2 `CONFIG_NET_SCH_FQ_CODEL=n` (optional upstream item)

* M2 `n`; Debian `y`. Upstream lists it under "optional but strongly recommended".
* Debian's own userspace tolerates it explicitly: `/usr/lib/sysctl.d/50-default.conf` (package
  `linux-sysctl-defaults` 4.12.1) contains `-net.core.default_qdisc = fq_codel` — the leading `-`
  means "ignore failure if unsupported" (OBSERVED package content). Without the module the sysctl
  write fails and is ignored; no boot error, no systemd failure.
* Verdict: **MARGINAL / cosmetic**.

### 4.3 Security modules: AppArmor / SELinux / Yama / Landlock / Lockdown / SafeSetID / LoadPin / IPE all absent

This is the largest *apparent* difference from Debian's kernel, and it is **inert**, in detail:

| Module | M2 | What Debian userspace does when absent | Verdict |
|---|---|---|---|
| AppArmor | `# CONFIG_SECURITY_APPARMOR is not set`; `/sys/kernel/security/apparmor` absent | `apparmor.service` in trixie's `apparmor` 4.1.0-1 package carries **`ConditionSecurity=apparmor`** and `AssertPathIsReadWrite=/sys/kernel/security/apparmor/.load` (OBSERVED unit file in Docker); condition first → unit is **skipped**, not failed. systemd (built `+APPARMOR`, `Depends: libapparmor1`) probes the kernel and simply reports no AppArmor. No Debian default unit uses `AppArmorProfile=`. | **No functional impact.** Optional cleanup: do not install `apparmor`, or mask the unit. |
| SELinux | `CONFIG_SECURITY_SELINUX` absent; `SELINUX` disabled | Debian default installs no SELinux policy/`selinux-basics`; `libselinux1` linked into systemd but kernel reports SELinux off → no-op. | **No functional impact.** |
| Yama | `# CONFIG_SECURITY_YAMA is not set`; `kernel.yama.ptrace_scope` does not exist | No Debian-shipped sysctl file writes yama keys (`systemd` ships only `10-coredump-debian.conf`, `50-pid-max.conf`; `linux-sysctl-defaults` ships `50-default.conf`, OBSERVED — none mention yama). So **no systemd-sysctl warning at boot** either. DebConf hardening options that assume Yama are only advisory. | **No functional impact.** |
| Landlock | `# CONFIG_SECURITY_LANDLOCK is not set` | systemd's `RestrictFileSystems=` uses **BPF LSM**, not Landlock (systemd README: requires `BPF_LSM` + `DEBUG_INFO_BTF` + `lsm=…,bpf` — all satisfied, §2.2 row 26). No Debian default unit needs Landlock. | **No functional impact.** |
| Lockdown | `# CONFIG_SECURITY_LOCKDOWN_LSM is not set` | Only meaningful with UEFI Secure Boot. This device is `verifiedbootstate=orange`, no `/sys/firmware/efi`. | N/A |
| SafeSetID, LoadPin, IPE | all `n` | Not referenced by Debian default units. | N/A |

The resulting LSM stack is `capability,bpf` (OBSERVED). The BPF LSM being the only active LSM is
unusual but **functional** — and it is what makes `RestrictFileSystems=` available (see
`/sys/kernel/btf/vmlinux` + BTF config).

### 4.4 `CONFIG_MODULE_SIG=n` (Debian has `=y`)

M2 modules are unsigned and the kernel performs no signature check; Debian's kmod does not require
signatures either, so loading the verified M2 module tree works (and 61 modules are already loaded).
This is only relevant if someone wanted lockdown/Secure Boot — impossible here (no UEFI). **No action.**

### 4.5 `CONFIG_CFG80211_WEXT=n` (Debian `=y`)

WEXT is the legacy wireless-extensions ioctl API. M2 provides nl80211 only; Wi-Fi is proven on this
kernel (wlan0 up, SSH over Wi-Fi). Modern `wpa_supplicant`/`NetworkManager`/`iw` on Debian use nl80211;
only ancient tools (`iwconfig`, old WEXT-only daemons) would fail. **No action.**

### 4.6 `CONFIG_HIBERNATION=n`, `CONFIG_DM_VERITY=n`, `CONFIG_IMA=n`

Feature absences, not systemd requirements: no suspend-to-disk, no signed Verity root, no IMA
measurement. `systemctl hibernate` will report "Sleep verb not supported" (graceful); suspend-to-RAM
works (`freeze mem`, `[s2idle]`). Not needed for the migration. **No action.**

### 4.7 Modules vs built-ins where it matters (M2 is *better* than Debian here)

| Item | Debian arm64 | M2 | Why M2 is right for this project |
|---|---|---|---|
| `EXT4_FS` | `m` | **`y`** | required before switch_root in the proposed initramfs |
| `BLK_DEV_LOOP` | `m` | **`y`** | required to `losetup -Pf` the userdata partition before switch_root |
| `OVERLAY_FS` | `m` | `m` | present as module for container/overlay userspace |
| `IPV6`, `NF_CONNTRACK`, `NF_TABLES`, `OVERLAY_FS`, `ZRAM`, `BINFMT_MISC` | `m`/`y` | `m` | all load correctly on M2 (several already loaded, §6) |

### 4.8 Kernel version and ABI shape

* Linux 7.0.0 vs systemd's minimum 3.15 / recommended 5.4 → far above both. **PASS** (UPSTREAM + OBSERVED).
* arm64 ABI: **4K kernel pages** (`CONFIG_ARM64_4K_PAGES=y`, matches Debian arm64), **52-bit VA**
  (`CONFIG_ARM64_VA_BITS=52`; superset of Debian's 48-bit; userland ABI unaffected), `CONFIG_COMPAT=y`.
  No userspace compatibility concern. **PASS** (INFERRED from ABI rules + observed config).

### 4.9 One non-config runtime gap: RTC does not hold wall-clock time (G1)

`/sys/class/rtc/rtc0/date` reads **1970-01-04** (`since_epoch=263 499`), while system time is correct
(2026-11-22T12:50Z, supplied by chrony/swclock on pmOS). The kernel side is fine (`CONFIG_RTC_CLASS=y`,
`RTC_HCTOSYS=y`, `rtc-pm8xxx` driver bound); the PMIC RTC offset (Android-managed / UEFI-nvmem
fallback in `rtc-pm8xxx`) is uninitialised on this mainline boot. Effect: **Debian first boot starts
with a 1970 clock until NTP syncs**. This is a userspace/time-source issue, not a systemd-kernel
requirement gap; mitigations in §9/§10 (R2). `hwclock --systohc` after an NTP sync initialises the RTC
offset for subsequent boots.

---

## 5. Boot-path capabilities (already proven on M2 — unchanged)

All of these were proven by the running M2 boot and remain exactly as they were; this audit confirms
the config + live state again (OBSERVED).

| Capability | Config | Live evidence | Verdict |
|---|---|---|---|
| UFS storage | `SCSI=y`, `SCSI_UFSHCD=y`, `SCSI_UFS_QCOM=y` | `/dev/sda` at `1d84000.ufshc`; `/` mounted from `/dev/loop0p2` | PASS |
| GPT partition parsing | `EFI_PARTITION=y`, `MSDOS_PARTITION=y` | nested GPT inside `/dev/sda19` → `loop0p1/p2` | PASS |
| loop devices | `BLK_DEV_LOOP=y` | `/dev/loop0…loop7`, `losetup -a` shows loop0 → `/dev/sda19` | PASS |
| ext4 root | `EXT4_FS=y`, `EXT4_FS_POSIX_ACL=y` | `/dev/loop0p2 / ext4 rw` | PASS |
| devtmpfs / devpts / mqueue / tmpfs | `DEVTMPFS=y`,`DEVTMPFS_MOUNT=y`,`TMPFS=y` | `/dev`, `/dev/pts`, `/dev/mqueue`, `/dev/shm`, `/run`, `/tmp` mounts | PASS |
| initramfs decompression | `RD_ZSTD=y` | current initramfs is zstd, boots | PASS |
| USB gadget / NCM (recovery path) | `USB_GADGET=y`,`USB_CONFIGFS=y`,`USB_LIBCOMPOSITE=y`,`USB_F_NCM=y`,`USB_DWC3=y`,`USB_DWC3_QCOM=y` | UDC `a600000.usb`; configfs gadget `g1` with `ncm.usb0`, `UDC` bound; `usb0` netdev | PASS |
| DRM/KMS DSI (internal panel) | `DRM=y`,`DRM_MSM=y`,`DRM_MSM_DSI=y`,`DRM_FBDEV_EMULATION=y`,`FB=y`,`FRAMEBUFFER_CONSOLE=y`,`DRM_PANEL_SAMSUNG_S6E3FC2X01_GUACAMOLEB=y` + built-in `guacamoleb_panel_*` (System.map) | `card0-DSI-1 connected`, `msm_dpu` driver, Xorg runs on tty1 | PASS |
| DRM/KMS DP (dock output) | `DRM_MSM_DP=y`, `TYPEC_DP_ALTMODE=m` (loaded), `TYPEC_MUX_FSA4480=y` | `card0-DP-1` exists (currently `disconnected`, dock not attached); DP proven earlier on this unit (facts §1) | PASS |
| ramoops / pstore | `PSTORE=y`,`PSTORE_RAM=y` | `/sys/fs/pstore` mounted, `ramoops` module + params exist (root-only content) | PASS |
| zram swap | `ZRAM=m`,`ZSMALLOC=m`,`ZRAM_DEF_COMP_ZSTD=y` | `zram0` 11.8 GB, comp `[zstd]`, swap priority 300; loaded | PASS |
| watchdog | `WATCHDOG_CORE=y`,`QCOM_WDT=m` | `/dev/watchdog`, `/dev/watchdog0`, `qcom_wdt` loaded | PASS |
| RTC | `RTC_CLASS=y`,`RTC_HCTOSYS=y`,`RTC_DRV_PM8XXX` | `/dev/rtc0 = rtc-pm8xxx` (time content wrong, §4.9) | PASS (driver) / G1 (content) |
| suspend-to-RAM | `SUSPEND=y`,`PM_SLEEP=y` | `/sys/power/state = freeze mem`, `[s2idle]` | PASS |

**§5 verdict: no boot-path regression risk from the kernel. PASS.**

---

## 6. Driver / firmware readiness for Debian userspace

Status is about *hardware bring-up under Debian*, not about systemd booting. Everything below is
OBSERVED on the running M2 boot unless noted.

| Subsystem | Kernel side (OBSERVED config/runtime) | Firmware/userspace | Status for Debian |
|---|---|---|---|
| **Wi-Fi (main uplink)** | `ATH10K=m`,`ATH10K_SNOC=m`,`CFG80211=m`,`MAC80211=m`,`RFKILL=m`; modules loaded; wlan0 UP; driver `ath10k_snoc` | `/lib/firmware/ath10k/` tree + `regulatory.db`/`.p7s` present; works today with wpa_supplicant/NetworkManager | **READY** — must copy firmware tree + module tree; NetworkManager+wpa_supplicant recommended for parity |
| **Bluetooth** | `BT=m`,`BT_HCIUART=m`,`BT_QCA=m`; hci0 (UART) up | `/lib/firmware/qca/crbtfw21.tlv`, `crnv21.bin` present; BT keyboard/mouse proven | **READY** (userspace: bluez) |
| **Display (internal)** | `msm_dpu` + built-in `guacamoleb_panel` driver; DSI-1 connected | none needed | **READY** (software-rendered desktop) |
| **Display (USB-C DP)** | DP + `typec_displayport` + FSA4480 built-in + `TYPEC_QCOM_PMIC=y`; DP connector present | none | **READY** (proven earlier; dock not attached at probe time) |
| **Touchscreen** | driver built in (`CONFIG_TOUCHSCREEN_STM_FTS_DOWNSTREAM=y` + `_SPI=y`), but the guacamoleb DT deliberately **has no touchscreen node** ("Touchscreen is left disabled (headless bring-up)" — `0004-…-guacamoleb.patch`) | none | **NOT ENABLED** (DT gap; needed for a phone UI, not for systemd) |
| **GPU** | `DRM_MSM` present but `&gpu { status = "disabled" }` in `sm8150-oneplus-common.dtsi`; `msm_dpu: no GPU device was found` warning expected | — | **NOT ENABLED** — llvmpipe/software rendering only (desktop works, slow) |
| **Audio** | `SND_SOC_SM8150=m`, `SND_SOC_WCD934X=m`, `SND_SOC_QDSP6*` present; **`&remoteproc_adsp { status = "disabled" }`**, cdsp/slpi disabled; `/proc/asound/cards` = "no soundcards" | ADSP firmware would be needed but ADSP remoteproc is off | **NOT FUNCTIONAL** (DT/phase-D item; no systemd impact) |
| **Modem / remoteproc** | `&remoteproc_mpss { status = "okay"; firmware-name = "qcom/sm8150/oneplus7/modem.mdt"; }`; `remoteproc0` = **modem running**; `qrtr_smd`, `qcom_q6v5_pas/mss`, `qcom_sysmon`, `qcom_pil_info`, `qcom_pd_mapper` loaded; glink rpmsg endpoints present | firmware `qcom/sm8150/oneplus7/modem.*` present in `/lib/firmware` | **DEPENDS ON USERSPACE** (rmtfs, tqftpserv; §7) |
| **USB role** | `&usb_1_dwc3 { dr_mode = "peripheral"; }`; only UDC `a600000.usb`; no xHCI host controller active | — | **HOST MODE NOT ENABLED** (no USB dock hub/HID; Bluetooth input works; gadget/NCM recovery works) |
| **Type-C** | `TYPEC=y`,`TYPEC_TCPM=y`,`TYPEC_QCOM_PMIC=y`,`TYPEC_MUX_FSA4480=y`; `port0` + `port0-partner` | — | **READY** |
| **Charger / battery / thermal** | `CHARGER_QCOM_SMB2=y` (pm8150b-charger), `BATTERY_QCOM_FG=y` (qcom-battery), `QCOM_TSENS=y`, 28 thermal zones, 30 hwmon | — | **READY** (battery capacity/voltage/temp exposed) |
| **Watchdog/RTC** | see §5 | — | READY / RTC content G1 |

**Note on audio:** this is not an M2 regression — the port is headless by design (the reference
`regueiroangel/oneplus7-postmarketos` port is headless; see `docs/internal-display-drm-panel.md` §1).
It does not affect "can systemd run", and it should not be inflated into a migration blocker.

---

## 7. Qualcomm userspace dependencies (Phase D hand-off, not a systemd dependency)

The kernel does not require these to boot or to run systemd, but the modem/WLAN bring-up does
(OBSERVED evidence + UPSTREAM Kconfig/DT reading):

1. **`rmtfs`** (userspace daemon). The DT contains a `qcom,rmtfs-mem` reserved-memory node
   (`memory@f2901000`, 2 MiB, `qcom,client-id=1`, `sm8150-oneplus-common.dtsi` lines 59-66) and the
   kernel has `CONFIG_QCOM_RMTFS_MEM=y`. The modem firmware expects a remote-filesystem server for
   its NV/calibration access; `rmtfs` either runs as a daemon or the kernel-side memory node is used by
   the modem. On the proven pmOS boot `rmtfs` is running (`/usr/bin/rmtfs -s -P -r`).
2. **`tqftpserv`** (QRTR TFTP server for remote-processor firmware requests). Running on the proven
   boot (`/usr/bin/tqftpserv --`). Needed by the firmware-loading path of Qualcomm remote processors
   that request blobs over QRTR instead of the filesystem.
3. **`qcom_pd_mapper` kernel module** (`CONFIG_QCOM_PD_MAPPER=m`, loaded). Its Kconfig says:
   *"The Protection Domain Mapper maps registered services to the domains and instances handled by the
   remote DSPs. This is a kernel-space implementation of the service. It is a simpler alternative to the
   userspace daemon."* (UPSTREAM Kconfig, `drivers/soc/qcom/Kconfig`). It selects `QCOM_QMI_HELPERS` +
   `QCOM_PDR_MSG`, depends on `NET && QRTR`. So on this tree the PD-map service is **kernel-side**; the
   userspace `qcom-pd-mapper` daemon is not needed. **Ordering still matters:** the module must be
   loaded before/while the remoteproc users attach; on pmOS it is in `/etc/modules`
   (`af_packet ipv6 uhid qcom_pd_mapper`), i.e. early boot.
4. **Ordering that must be re-expressed in systemd:** modules (`qcom_pd_mapper`, `qrtr_smd`, …) →
   `rmtfs` → `tqftpserv` → modem/WLAN userspace. On a Debian rootfs this maps to
   `modules-load.d` + small units with `After=`/`Before=`; the pmOS OpenRC ordering is documented in
   `_established-facts.md` §5.

**Consequence if these are missing on the first Debian boot:** systemd still boots; the modem/proc
firmware fails to initialise (deferred/failed probes) and **Wi-Fi may not come up** → remote access lost
until the USB-NCM gadget path is used (kernel built-in, §5). This is the R1 risk in §10.

---

## 8. Verdict, precise gap list, and config-change recommendation

### 8.1 Gap list (nothing here blocks systemd; categories are explicit)

| ID | Gap | Category | Blocking for Debian/systemd? | Exact item / minimal change | Rebuild needed? |
|---|---|---|---|---|---|
| G-deviations | `CONFIG_RT_GROUP_SCHED=y` | kernel config (recommendation) | **No** — RT budgets only, no default unit uses RT | `CONFIG_RT_GROUP_SCHED=n` *if ever rebuilding*; otherwise ignore | No (would be optional) |
| G2 | `CONFIG_NET_SCH_FQ_CODEL=n` | kernel config (optional) | **No** — Debian's sysctl is `-`-prefixed (ignore) | none | No |
| G3 | AppArmor/SELinux/Yama/Landlock/Lockdown/SafeSetID/LoadPin/IPE absent | kernel config (security) | **No** — Debian units/components degrade or skip gracefully (§4.3) | userspace: don't install `apparmor` (or leave it; unit is conditioned) | No |
| G4 | `CONFIG_HIBERNATION=n` | feature | **No** | none (suspend works) | No |
| G5 | `CONFIG_DM_VERITY=n`, `CONFIG_IMA=n` | feature | **No** (not used) | none | No |
| G6 | `CONFIG_CFG80211_WEXT=n` | feature (legacy) | **No** — nl80211 works | none | No |
| G7 | `CONFIG_CGROUP_MISC=n`, `CGROUP_RDMA=n`, `BLK_CGROUP_IOCOST=n` (→ no `io.weight`) | kernel config (cosmetic) | **No** | none | No |
| G8 | `CONFIG_MODULE_SIG=n` | kernel config | **No** — no signature enforcement anywhere | none | No |
| G9 | RTC does not hold wall-clock time (`rtc0` = 1970-01-04) | runtime/time source | **No** for systemd; yes for TLS/apt until NTP | userspace: `systemd-timesyncd` (in Debian standard task) + `hwclock --systohc` after first sync; optionally check `rtc-pm8xxx` nvmem offset | No |
| G10 | DT limits: touch disabled, ADSP disabled (no audio), GPU disabled, USB peripheral-only | device tree / phase-D scope | **No** for systemd; yes for "desk" usability | separate Phase D bring-up (DT patch), not this audit | DT only |
| G11 | Boot-integration contract: new boot image must not carry `skip_initramfs`/`init=/init`/Android `root=`; initramfs must mount `/proc`, `/sys`, `/dev` and hand over; M2 module tree + firmware tree must be copied | boot image / initramfs / userspace | **This is the only true "can it boot Debian" risk area**, and it is not a kernel defect | Phase B (initramfs builder) + Phase C image assembly | No |
| G12 | Debian 13.7 kmod compressed-module pass-through for `.ko.zst` unverified (libkmod2 has no userspace zstd; kernel has in-kernel zstd decompression) | Debian userspace | **No** — has a guaranteed userspace fallback | Verify with `modprobe zram` on the Debian rootfs (or `modprobe --version` feature flags); if it fails, decompress the tree (`*.ko.zst→*.ko`, `depmod`) — no kernel change (open question O1) | No |

### 8.2 Config-change recommendation

**Recommendation: do not rebuild the M2 kernel.** The audit found **no FAIL** and no missing *required*
capability. Rebuilding with `CONFIG_RT_GROUP_SCHED=n` (the single defensible change) buys nothing for
systemd or Debian boot, costs a full revalidation of a proven boot image, and would invalidate the
GATE-A baseline. Keep M2 as the kernel; do the work in the initramfs/rootfs/userspace layers.

If a future requirement *did* justify a rebuild, the minimal delta would be exactly
`# CONFIG_RT_GROUP_SCHED is not set` (Image/DTB change only, modules unchanged) — documented here so
the decision is traceable.

---

### 8.3 Stage-1 minimal boot scope and what the kernel already guarantees

The owner's acceptance gate for the first Debian boot is a **minimal** system: **systemd as PID 1,
root filesystem read-write, sshd, NetworkManager, module loading, and logging** — nothing else.
This section fixes that scope so the Stage-1 test plan can rely on it, and states, per unit, what is
already guaranteed by the **running M2 kernel** (kernel-side PASS) versus what Debian's own
userspace/rootfs must provide (Debian-side adaptation).

**Stage-1 unit/target set (minimal multi-user boot; `graphical.target` is explicitly NOT part of Stage 1):**

| Unit / target | Purpose in Stage 1 | What the kernel must provide | M2 kernel state (OBSERVED) | Kernel-side verdict |
|---|---|---|---|---|
| `systemd` (PID 1) | init, cgroups, mount setup | `CGROUPS`, `DEVTMPFS`, `TMPFS`, `PROC_FS`, `SYSFS`, `FHANDLE`, `SECCOMP_FILTER`, `EPOLL`, `SIGNALFD`, `TIMERFD`, `UNIX`/`NET` | all `=y`; cgroup2 unified mounted today; `/run`, `/dev`, `/proc`, `/sys`, `/dev/pts`, `/dev/shm`, `/dev/mqueue` all live | **PASS** |
| `systemd-journald.service` (logging) | persistent/volatile journal | `/dev/kmsg`, tmpfs `/run`, `AUDIT` (for audit records), `PRINTK` | `/dev/kmsg` `crw-r--r--`; `/run` tmpfs; `CONFIG_AUDIT=y` | **PASS** |
| `systemd-udevd.service` (+ `systemd-udev-trigger`, `systemd-udev-settle`) | device nodes/links, module autoload | `DEVTMPFS`, `INOTIFY_USER`, `FHANDLE`, `NET` (netlink uevents), `TMPFS` | devtmpfs at `/dev`; inotify/limits live; udev database already populated by pmOS udev | **PASS** |
| `systemd-tmpfiles-setup.service` / `-dev.service` | `/run`, `/dev` tree population | `TMPFS`, `TMPFS_XATTR`, `DEVTMPFS` | `=y`/`=y`/`=y` | **PASS** |
| `systemd-modules-load.service` | loads `/etc/modules-load.d/qcom.conf` etc. | `MODULES`, module tree for `uname -r`, in-kernel decompression if `.ko.zst` | `CONFIG_MODULES=y`, `CONFIG_MODULE_DECOMPRESS=y`, runtime `/sys/module/compression=zstd`; 825 `.ko.zst` tree, vermagic matches | **PASS (kernel)**; Debian-side module-tree task (§8.4 D4) |
| `systemd-remount-fs.service` + root mount unit | root filesystem **read-write** | `EXT4_FS` (built-in preferred) | `CONFIG_EXT4_FS=y`, root mounted from `/dev/loop0p2` ext4 rw today | **PASS** |
| `systemd-sysctl.service` | apply `/usr/lib/sysctl.d` | `PROC_SYSCTL`, `SYSCTL`; unsupported keys must be tolerable | `=y`; Debian's shipped sysctls do not require absent features (yama not referenced; `fq_codel` line is `-`-prefixed = ignore) | **PASS** |
| `systemd-machine-id-setup`, `systemd-sysusers`, `systemd-random-seed`, `systemd-update-utmp` | first-boot identity, users, seed | no special kernel feature (random, /proc, /var) | standard | **PASS** |
| `dbus.service` / `dbus.socket` | IPC (required by NetworkManager, logind, sshd PAM) | `UNIX`, `NET` sockets | `=y`/`=y`; D-Bus runs today under OpenRC | **PASS** |
| `systemd-logind.service` | sessions, seat management | cgroup2, **pidfd** (kernel ≥ 5.4), pid/cgroup namespaces, `/proc`, `DEVTMPFS` | kernel 7.0; cgroup2 live; all namespaces present | **PASS** |
| `ssh.service` (`openssh-server`) | **remote access — the Stage-1 lifeline** | `INET`, `UNIX`, `IPV6` (module), `SECCOMP_FILTER` (sshd sandbox optional), `/dev/pts` | `=y`/`=y`/`=m` (module loads), `devpts` mounted; ssh works today | **PASS** |
| `NetworkManager.service` (+ `wpa_supplicant.service`) | bring up `wlan0` (and `usb0`) | `CFG80211`/`MAC80211`/`ATH10K_SNOC` modules, `RFKILL`, nl80211; firmware blobs | modules present (loaded today), `wlan0` up, `ath10k_snoc` bound; firmware tree verified | **PASS (kernel)**; needs Qualcomm userspace for modem/WLAN firmware (§7) — Debian-side |
| `systemd-timesyncd.service` | set the clock from NTP | `clock_settime`, `INET`/`IPV6`; RTC for later boots | interfaces present; RTC content wrong → starts at 1970 until sync (G1/R2) | **PASS (interfaces)**; time-content issue userspace |
| `getty@tty1` (optional) | local console on the internal panel | `VT`, `VT_CONSOLE`, `FRAMEBUFFER_CONSOLE`, `DRM`/`DRM_MSM`/`DRM_MSM_DSI`, `FB` | all `=y`; `card0-DSI-1 connected`, fbcon works | **PASS** |
| `sysinit.target` → `basic.target` → `multi-user.target`; `network.target` | ordering skeleton | no kernel feature beyond the above | — | **PASS** |

**Explicitly outside Stage 1 (do not test/claim at this gate):** `graphical.target`, Xorg/Wayland,
audio, touchscreen, GPU acceleration, USB host, modem/data. Those are §6/Phase-D items.

**What the kernel guarantees for Stage 1 without any module loading at all** — the reason a Stage-1
failure is unlikely to be a kernel/interface problem:
`DEVTMPFS`+`DEVTMPFS_MOUNT` (kernel mounts `/dev` before init), `TMPFS` (systemd mounts `/run`),
`EXT4_FS=y` (root), `BLK_DEV_LOOP=y` (the Debian image is loop-mounted), `USB_GADGET`/`CONFIGFS`/`NCM`
all built in (USB SSH recovery), `DRM_MSM`/`DSI`/`FB`/`FRAMEBUFFER_CONSOLE` built in (panel console),
`PROC_FS`/`SYSFS`/`DEVPTS`/`MQUEUE`/`CGROUP2`/`SECCOMP`/`PSI`/`AUDIT`/`KEYS`/`WATCHDOG` built in.
Only **Wi-Fi, Bluetooth, zram, nf_tables/conntrack and the Qualcomm PD mapper are modules**, so the
only Stage-1 function that depends on successful module loading is the **Wi-Fi SSH path** (module tree
+ firmware + rmtfs userspace — the R1 risk).

**Suggested Stage-1 acceptance observations** (mirror of the owner's gate): `cat /proc/1/comm` =
`systemd`; `systemctl is-system-running` not `failed`/`degraded` for the units above;
`systemctl --failed` empty for Stage-1 units; `findmnt / -o TARGET,SOURCE,FSTYPE,OPTIONS` shows the
Debian ext4 root **rw**; `systemctl is-active ssh NetworkManager systemd-journald` = active;
`ss -lntp | grep :22`; `lsmod` non-empty and `modprobe zram` succeeds (module path proof);
`journalctl -b -p err` free of cgroup/fs/systemd-fatal messages; `/proc/sys/kernel/tainted` has no
systemd taint flags. All of these tools are Debian userspace; the kernel prerequisites behind them are
what §2/§3 verified.

### 8.4 Debian-side adaptation list (kernel unchanged — what the rootfs/initramfs work must do)

| ID | Debian-side item | Why it is needed | Kernel change? |
|---|---|---|---|
| D1 | Do **not** install a Debian kernel: no `linux-image-*`, no `flash-kernel`, no initramfs hook expecting `/boot/vmlinuz-$(uname -r)`; pin/omit kernel packages so `apt` never tries to satisfy a kernel dependency | the kernel is externally provisioned in `boot_a`; release `7.0.0-sm8150-panel` is not a Debian ABI release | No (by design) |
| D2 | Accept **AppArmor/SELinux inertness**: don't install `apparmor` (or leave `apparmor.service` to be skipped by `ConditionSecurity=apparmor`); no SELinux policy | kernel has no AppArmor/SELinux/Landlock/Yama/Lockdown (§4.3) | No |
| D3 | Transplant the verified 87.4 MB `/lib/firmware` tree (ath10k WCN3990 `hw1.0/`, `qca/crbtfw21.tlv`+`crnv21.bin`, `qcom/sm8150/oneplus7/`, `regulatory.db`+`.p7s`) | Wi-Fi/BT/modem firmware loading; paths already verified on the device | No (kernel `FW_LOADER_COMPRESS_ZSTD=y` handles `.zst` blobs) |
| D4 | Transplant the 825-file `/lib/modules/7.0.0-sm8150-panel` tree **or** decompress it (`*.ko.zst → *.ko`, then `depmod -a`) | modules are needed for Wi-Fi/BT/zram/nf_tables/qcom_pd_mapper. M2 kernel **can** decompress zstd modules in-kernel (`CONFIG_MODULE_DECOMPRESS=y`, `/sys/module/compression=zstd` — OBSERVED), but Debian 13.7's `libkmod2 34.2-2` has no userspace zstd dependency (OBSERVED metadata) and its compressed-module pass-through is unverified (O1). Decompressing the tree is the guaranteed, kernel-independent path | No |
| D5 | Order Qualcomm userspace before the network: load `qcom_pd_mapper` early (`modules-load.d`), start `rmtfs`, then `tqftpserv`, then `NetworkManager`/`wpa_supplicant` | modem/WLAN firmware needs `rmtfs` + PD map; kernel-side PD mapper is a module that must be present during remoteproc bring-up (§7) | No |
| D6 | Keep **NetworkManager + wpa_supplicant** as the network stack (parity with the proven pmOS path); `systemd-networkd` is possible (nf_tables modules present) but less proven here | easier survival path for Stage 1 | No |
| D7 | Clock: `systemd-timesyncd` enabled, ordered after network; after first successful sync run `hwclock --systohc` to initialise the PMIC RTC offset | RTC reads 1970-01-04 (G1/R2) | No |
| D8 | Custom initramfs + new boot image: must mount the loop chain to the Debian root image and **must not** carry `skip_initramfs`/`init=/init`/Android `root=PARTUUID` in the cmdline | kernel is unchanged; boot shape is Android-image based | No |
| D9 | zram swap: re-create with systemd (`zram-generator`/unit) instead of OpenRC's `postmarketos-zram-swap` | kernel module is present (loaded today); policy is userspace | No |
| D10 | Do not enable/hope for hibernate, dm-verity/IMA, WEXT, RT scheduling budgets, `io.weight` | absent in kernel (§4) | No |

## 9. Debian-13-specific concerns

Facts about Debian 13 used below are OBSERVED from real trixie packages inspected in Docker before the
owner's resource restriction (`debian:trixie-slim`, Debian **13.7**; archive snapshot of 2026-11)
unless marked UPSTREAM/INFERRED. No containers are used any more (§1.2).

| Topic | Finding | Verdict |
|---|---|---|
| systemd version | trixie ships **systemd 257.13-1~deb13u1** (udev same version). Kernel 7.0.0 satisfies systemd's ≥ 5.4 recommended baseline (UPSTREAM README) | PASS |
| Debian's kernel for comparison | trixie uses Linux 6.12.117 (arm64 config inspected). M2 7.0.0 is newer; no systemd-visible incompatibility | PASS |
| `systemd-boot`/UKI | Not used and not usable: the device boots via Android boot image; `/sys/firmware/efi` does not exist (OBSERVED). `bootctl` reports non-EFI gracefully. The custom initramfs is the boot path | N/A |
| Secure Boot / lockdown | Impossible/inapplicable: `androidboot.verifiedbootstate=orange` (OBSERVED cmdline), no UEFI, no lockdown LSM. Nothing to configure | N/A |
| udev migration | Debian rootfs will run **udev 257** (fresh install, no database migration). The current pmOS udev is 251; kernel interfaces udev needs (devtmpfs, inotify, uevent/netlink, `FHANDLE`) are all present and already exercised | PASS |
| `/etc/machine-id` | Kernel-independent: systemd generates a new machine-id at first boot (`systemd-machine-id-setup`). The pmOS machine-id lives in the other rootfs and is irrelevant | PASS (userspace) |
| AppArmor inertness | Absent in kernel; `apparmor.service` is gated by `ConditionSecurity=apparmor` → **skipped, not failed** (OBSERVED trixie unit file). Debian's default "standard" task does **not** include `apparmor` (OBSERVED `tasksel --task-packages standard`); desktop tasks may pull it, in which case it is inert. systemd stays functional without it | PASS (cosmetic) |
| SELinux | No policy installed by default; kernel reports disabled; systemd no-op | PASS |
| `systemd-oomd` | Needs PSI + MEMCG → both present (`/proc/pressure/*`, memory cgroup files). Package `systemd-oomd` is a separate trixie package (not installed by default in `standard`). If installed it works | PASS |
| `systemd-resolved` | Separate trixie package, not in `tasksel` `standard` set. Kernel needs nothing special (AF_INET/AF_INET6/AF_UNIX/AF_NETLINK; IPv6 is a module and loads). If used, works | PASS (userspace choice) |
| `systemd-networkd` vs NetworkManager | Both kernel-compatible. networkd's NAT/firewall path needs `nf_tables` + `nft_ct`/`nft_masq`/`nft_chain_nat` — module files present on M2 and `nf_tables`/`nf_conntrack` already loaded (OBSERVED). `nft_bridge_*` modules are absent, but only bridge-netfilter scenarios need them. **Recommendation: keep NetworkManager + wpa_supplicant** — it is the proven path on this device (pmOS runs NetworkManager) and the Debian desktop default | PASS (recommend NM) |
| cgroup v2 / slices | Fully ready (§3) | PASS |
| `systemd-udevd` + `systemd-binfmt` | `BINFMT_MISC=m` present; module auto-loads when `systemd-binfmt` mounts the filesystem. No qemu-user needed for native arm64 | PASS |
| journald | `/dev/kmsg`, `/run` tmpfs, audit present | PASS |
| seccomp/BPF hardening of units | `SECCOMP_FILTER=y`, `CGROUP_BPF=y`, BTF present; systemd's default hardening primitives work | PASS |
| System clock at boot | RTC reads 1970 (G9): first boot has a wrong wall clock until `systemd-timesyncd` (present in Debian `standard` task, OBSERVED) syncs via network. Order NTP after network; journal/apt/TLS affected until then | **Risk R2** |
| Audit subsystem | `CONFIG_AUDIT=y`; upstream notes audit+containers interaction only, no action for a normal boot | PASS |
| Package tooling / module loading | M2 tree: 825 `.ko.zst`, vermagic `7.0.0-sm8150-panel SMP preempt mod_unload aarch64` matches the running kernel (OBSERVED). **Kernel side is ready for compressed modules:** `CONFIG_MODULE_DECOMPRESS=y` and the running kernel advertises `/sys/module/compression = zstd` (OBSERVED). Debian side is **not yet proven**: trixie's `libkmod2 34.2-2` package metadata lists dependencies only `libc6, libssl3t64` — i.e. **no userspace libzstd/liblzma decompression** (OBSERVED package metadata), so it must rely on kernel-side decompression via `MODULE_INIT_COMPRESSED_FILE` (UAPI flag 4, present in the 7.0 headers) for `.ko.zst`; whether trixie's `modprobe` sets that flag is **open question O1**. Guaranteed fallback: decompress the transplanted tree to plain `.ko` and re-run `depmod` — pure userspace, no kernel change | PASS (kernel) / verify O1 |

---

## 10. Three riskiest items for the first Debian boot

These are deliberately *not* kernel-config items (the kernel side is ready); they are the places where
the **Stage-1 minimal boot** (§8.3: systemd PID 1, rw root, sshd, NetworkManager, modules, logging) can
realistically fail or strand the device. Desktop/audio/touch are not part of this gate.

**R1 — No network on first boot (Wi-Fi depends on Qualcomm userspace).**
`rmtfs`/`tqftpserv` use the `qcom,rmtfs-mem` DT node and the modem/WLAN firmware path; on pmOS they run
from OpenRC before NetworkManager. On a fresh Debian rootfs they must be installed and ordered *before*
the network stack. If they are missing or mis-ordered, the kernel still boots systemd but WLAN may never
come up → **loss of the Wi-Fi SSH path**. Mitigation: the kernel's built-in USB gadget/NCM recovery path
(`usb0`, 172.16.42.1/16) is available; keep `boot_a` = M2/pmOS untouched as rollback; verify `rmtfs`
starts before `NetworkManager`/`wpa_supplicant` in the first boot image. (OBSERVED basis: DT
`rmtfs-mem`, loaded `qcom_pd_mapper`, pmOS service list; not a kernel defect.)

**R2 — Wall clock starts at 1970 (RTC offset not initialised).**
`/sys/class/rtc/rtc0/date` = 1970-01-04 while the correct time is 2026-11-22 (OBSERVED). Debian will
start with that clock; `systemd-timesyncd` (in the Debian `standard` task) fixes it **only after
network is up** (which is R1). Until then: TLS/HTTPS and `apt` over HTTPS may fail, journal timestamps
are wrong, and some services may log "time jumped". Mitigation: order timesync after network; consider
seeding the clock once from the host at image build/first boot; after first successful sync run
`hwclock --systohc` so the PMIC RTC offset is initialised for later boots. No kernel change needed.

**R3 — Initramfs/boot-image integration contract (kernel-independent).**
The kernel is unchanged and needs nothing, but the new `fastboot boot` image must (a) NOT carry the
Android cmdline tokens `skip_initramfs`, `init=/init`, Android `root=PARTUUID=…` (present in the
current M2 image, OBSERVED); (b) mount `/proc`, `/sys`, `/dev` and hand over cleanly to systemd (systemd
mounts `/run`, `/sys/fs/cgroup`, etc. itself; a pre-mount of cgroup **v1** or a missing `/proc`/`/sys`
would abort PID1); (c) expose the M2 module tree and the verified `/lib/firmware` tree to the Debian
rootfs. This is exactly the Phase B/C work; it is listed here because a failure there would look like a
"kernel problem" when it is not.

---

## 11. Reproducibility — where every claim comes from

| Claim family | Evidence file |
|---|---|
| Build/config/runtime identity, SHA-256 chain, module ABI | `artifacts/debian-migration/kernel/00-BUILD-IDENTITY.txt` |
| systemd upstream requirements (verbatim) | `01-SYSTEMD-README-REQUIREMENTS-v257.13.txt` (source URL in header) |
| Requirement-by-requirement matrix (machine readable) | `02-systemd-requirements-matrix.tsv` |
| Config vs Debian 6.12 arm64 comparison | `03-config-gaps-vs-debian.tsv` |
| Curated M2 config symbol matrix (236 symbols) | `config-matrix.tsv` |
| Full config family dump (654 lines: QCOM/DRM/NET/cgroup/…) | `config-families.txt` |
| Live runtime: identity, cgroups, namespaces, seccomp, LSM, PSI, BTF, filesystems, mounts, modules, pstore, zram, power, thermal, hwmon, remoteproc, rpmsg, qrtr, DRM, net, typec, BT, sound, USB, UDC, gadget, watchdog, RTC, suspend, EFI, module tree, udev, firmware | `device/runtime-probe-20261122.txt`, `device/runtime-probe2-20261122.txt`, `device/runtime-probe3-20261122.txt` |
| Running-kernel config (from `/proc/config.gz`) | `device/running-kernel-config.txt` |
| Module vermagic + kmod/depmod versions | `device/module-abi-20261122.txt` |
| Probe scripts (re-run exactly) | `device/probe.sh`, `device/probe2.sh` |
| Debian 13 kernel config subset | `debian/debian-trixie-kernel-config-and-defaults.txt`, `debian/debian-trixie-arm64-kernel-config-grep.txt` (note: the latter's first attempt failed — `xzcat` missing in slim; superseded by the former) |
| Debian systemd/apparmor unit inspection | `debian/debian-trixie-systemd-package-inspection.txt` |
| Debian default tasks/sysctl/kmod/systemd features | `debian/debian-trixie-systemd-features-tasks.txt`, `debian/debian-trixie-kmod-zstd-systemd-version.txt` (kmod/libkmod dependencies; systemd `Depends`) |
| In-kernel module decompression capability (`CONFIG_MODULE_DECOMPRESS`), firmware zstd support | `device/runtime-probe4-20261122.txt` (`/sys/module/compression=zstd`, firmware tree listing; the first attempt at `/sys/module/module/compression` in the same file is a wrong-path FAILED read — the correct path is recorded there) |
| Index of everything above | `EVIDENCE-INDEX.md` + `SHA256SUMS` |

Commands used (device access exactly as mandated by `_established-facts.md` §9, read-only):

```
ssh -i C:\AI\phone-to-desk\.sshwork\id_ed25519 -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile=C:\AI\phone-to-desk\.sshwork\known_hosts.displayport \
    -o BatchMode=yes -o ConnectTimeout=10 pmos@10.187.1.109 'sh -s' < artifacts\debian-migration\kernel\device\probe.sh
```

No writes, no sudo, no reboot, no module loads, no `set_active`, no partition/filesystem changes were
performed. Slot B was not touched.

---

## 12. Open questions (kept open deliberately, per the resource rule)

| ID | Question | Why it is still open | How to close it (cheap, non-container) | Impact if unfavourable |
|---|---|---|---|---|
| **O1** | Does Debian 13.7's kmod (`modprobe 34.2`) pass a zstd-compressed `.ko.zst` to the kernel with `MODULE_INIT_COMPRESSED_FILE`, so the M2 kernel's in-kernel decompression (`/sys/module/compression=zstd`) is used? | Debian package was inspected before the container stop; its metadata shows no userspace zstd library, and the pass-through behaviour cannot be read from package metadata alone. Not pursued in a container. | On the first Debian rootfs: `modprobe --version` (feature flags), then `modprobe zram` and read `dmesg`. Fallback is deterministic. | Wi-Fi/BT/zram/nf_tables modules would fail to load **with the compressed tree only**; the fallback (decompress tree to `.ko` + `depmod`) removes the issue completely. Kernel side is unaffected. |
| O2 | systemd's exact compile-time feature string (`systemd --version`) for trixie | `libsystemd-core-257.so` lives in a separate Debian binary package; extracting/executing it was not necessary. Compile-time AppArmor/SELinux/seccomp support is already proven by `systemd`'s `Depends:` (libapparmor1, libselinux1, libseccomp2) | optional: `systemd --version` on the Debian rootfs | none expected — no kernel requirement depends on the feature string |
| O3 | The actual Stage-1 Debian boot (systemd PID 1, rw root, sshd, NetworkManager, modules, logging) | never executed — hardware gate owned by Phase C/D (and each boot needs explicit owner authorization per `AGENTS.md`) | execute the Stage-1 plan in §8.3 and capture `journalctl -b`, `systemctl --failed`, `lsmod`, `findmnt /` | if it fails, the failure will be in integration/userspace (G9–G12, R1–R3), not in the documented kernel requirement set |
| O4 | pstore/ramoops content readability | `/sys/fs/pstore` and ramoops parameters are root-only; the non-root read failed (FAILED read, not absent subsystem) | root read during Phase C if crash evidence is needed | none for systemd |

## Appendix A — one-paragraph executive answer for the migration plan

The proven M2 kernel is not the critical path for Debian 13. Its configuration is a superset/adequate
equivalent of Debian's own arm64 kernel for every interface systemd 257 needs: unified cgroup v2 with
`cpu/memory/io/pids` live and delegated, all required mounts and namespaces, seccomp+BPF+BTF, PSI,
inotify/fhandle/uevent, autofs/tmpfs/ext4, devtmpfs, loop, watchdog, RTC and the Qualcomm
display/WLAN/BT/modem drivers. There is exactly one upstream *recommendation* not met
(`CONFIG_RT_GROUP_SCHED=n`) and a handful of optional security/feature absences (AppArmor/SELinux/Yama/
Landlock/Lockdown, hibernate, signed verity, WEXT, cgroup misc/rdma/io.weight) that Debian tolerates by
design. Therefore the honest conclusion is: **the kernel supports every systemd 257 requirement
(hardware-verified on the device), so nothing in the kernel blocks a Debian 13 + systemd boot; the
Debian boot itself is an untested Stage-1 hardware gate (§8.3), not a claimed result.** The real risk
is not the kernel but the boot-image/initramfs contract, the clock/RTC, and the Qualcomm userspace
ordering needed for Wi-Fi — all Phase B/C/D work.
