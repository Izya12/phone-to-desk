# patches/kernel/audio — provenance and regeneration

Two patches port the proven OnePlus 7 Pro (guacamole) audio enablement to this
tree's kernel 7.0.0.  Both carry a provenance header naming the reference
project and reference patch numbers.  Neither changes behaviour that is not
required for speakers/microphone on guacamoleb.

| # | Patch | Origin | What it does |
|---|-------|--------|--------------|
| 0001 | `asoc-codecs-add-tfa9874-speaker-amplifier-driver` | guacamole_nura / oneplus7pro-postmarketos `0007` (from hotdog-linux-bringup `0038`/`0039`/`0041`) | adds `SND_SOC_TFA9874` and `sound/soc/codecs/tfa9874.c` (OxygenOS 0x0c74 register profile, per-address stereo TDM slot, muted-until-playback), drops the `nxp,tfa9874` compatible from `tfa9872.c` so the dedicated driver binds |
| 0002 | `asoc-sm8150-map-every-slimbus-link` | guacamole_nura / oneplus7pro-postmarketos `0008` (from hotdog `0045`) | `sm8150_dai_init()` maps the WCD934x SLIMbus channel list for every SLIMbus link, not only the first; jack registration stays per-component. Fixes silent "SLIM Capture 1" |

The quaternary-MI2S half of reference patch `0008` is **not** in this series:
this 7.0.0 tree already handles `QUATERNARY_MI2S_RX` in `hw_params`, `startup`
(3.072 MHz BCLK, BP_FP) and `shutdown` (`sound/soc/qcom/sm8150.c`).

Reference patch `0006` (i2c-qcom-geni FIFO mode, diagnostic) is **not** ported:
at v7.0.0 most of its hunks fail and audio does not depend on it — TFA9874 and
WSA/FSA register accesses are 2-3 bytes, below the 32-byte DMA threshold it
works around.  See `docs/audio/recon.md`.

## Regeneration

`_staging/gen_patches.py` rebuilds both patches from the pristine kernel tree
and the reference patches in `artifacts/ksrc/tmp/github/guacamole_nura/`.  It
asserts that every text replacement matched exactly once, keeps LF endings, and
does not write to `build/kernel-src`.  Run from the repository root:

```
python patches/kernel/audio/_staging/gen_patches.py
```

then re-run the dry-run checks:

```
docker run --rm -v "C:/AI/phone-to-desk:/w" -w /w pmos-kbuild:7.0 \
  patch -p1 --dry-run --binary -d /w/build/kernel-src \
  -i /w/patches/kernel/audio/0001-asoc-codecs-add-tfa9874-speaker-amplifier-driver.patch
```

Kernel config needed by the patches: `CONFIG_SND_SOC_TFA9874=m`
(already requested by `tools/bringup/config-fragment.aarch64`).  `TFA9872=m`
may stay enabled; after 0001 it no longer matches `nxp,tfa9874`.
