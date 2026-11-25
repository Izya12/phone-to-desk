# patches/kernel/sensors — kernel patches for the SLPI sensor path

Target: `build/kernel-src` (Linux 7.0.0, read-only reference tree).
Apply with `patch -p1 --binary -i <file> -d build/kernel-src`.

| File | Origin | Status |
|---|---|---|
| `0017-misc-fastrpc-allocate-sensors-messages-from-the-reserved-pool.patch` | `guacamole_nura` `device/testing/linux-postmarketos-qcom-sm8150/0017-…` = `hotdog-linux-bringup` `0148` without its `dev_info()` trace line | dry-run **PASS** (hunk 1 at line 1005, offset +51) |

## Why exactly one patch

The rest of the sensor path is already mainline in 7.0.0 (all OBSERVED in
`build/kernel-src`):

* `qcom,sm8150-slpi-pas` is supported: `drivers/remoteproc/qcom_q6v5_pas.c:1585`
  maps it to `sdm845_slpi_resource_init` (`pas_id 12`, `sysmon "slpi"`,
  `auto_boot`, `firmware-name` overridable at `:752`). No driver patch needed.
* `drivers/misc/fastrpc.c` already implements the sensors PD:
  `SENSORS_PD` (`:104`), `FASTRPC_IOCTL_INIT_ATTACH_SNS` (`:2151`),
  `qcom,vmids` parsing and `qcom_scm_assign_mem()` for the SDSP (`:2366`,
  `:2385-2399`), and the `memory-region` reserved-heap init (`:2363`).
  The DT bindings already document `memory-region`/`qcom,vmids`
  (`Documentation/devicetree/bindings/misc/qcom,fastrpc.yaml:35,60`).
* `CONFIG_QCOM_FASTRPC=m`, `CONFIG_QCOM_Q6V5_PAS=m`,
  `CONFIG_RPMSG_QCOM_GLINK_SMEM=m`, `CONFIG_QRTR=m`, `CONFIG_QCOM_PD_MAPPER=m`,
  `CONFIG_CMA=y`, `CONFIG_DMA_CMA=y` are all set in the tree's `.config`.
  No Kconfig patch needed.

What is missing is the one behavioural gap patch 0017 closes:
`fastrpc_get_args()` sends the sensors PD's message buffer through
`fastrpc_buf_alloc()`, i.e. a context-bank mapping with the session id folded
into the upper address bits (`fastrpc.c:1008`, `:467`). The sensor process does
not reach its buffers through that context bank; the reference port records
that a context-bank IOVA either faults (0x1fffff000) or stalls the interconnect
until the SoC watchdog resets, and that allocating the message buffers from the
reserved pool instead is what made the attach and the sensor conversation
succeed (`guacamole_nura/docs/PLAN.md:271-272`,
`hotdog-linux-bringup/docs/evidence/2026-08-10-slpi-sensor-dsp.md`,
`2026-08-20-sensor-pd-clock-and-island-control.md` r168/r172).

The patched condition keeps the old path for every other protection domain:

```c
-	if (ctx->fl->sctx->sid)
+	if (ctx->fl->sctx->sid && ctx->fl->pd != SENSORS_PD)
```

`fl->pd` is set by `fastrpc_init_attach()` (`fastrpc.c:1717`) from the ioctl
that hexagonrpcd issues (`-s` → `INIT_ATTACH_SNS`), so only the sensors PD is
affected.

## Dry-run record (2026-11-25, offline, no build)

```
$ patch -p1 --dry-run --binary -i patches/kernel/sensors/0017-...patch -d build/kernel-src
checking file drivers/misc/fastrpc.c
Hunk #1 succeeded at 1005 (offset 51 lines).
```

Note on the source bytes: the copy in the reference clone is checked out with
CRLF; GNU patch 2.8.1 rejects it on this Linux tree with
`Hunk #1 FAILED at 954 (different line endings)`. The file in this directory is
the same patch normalised to LF (no content change), which is why it applies.
