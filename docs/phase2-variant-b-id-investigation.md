# Variant B — boot image `id` field investigation (offline)

Date: 2026-11-20. Scope: offline only. No hardware boot, flash, erase, slot change,
kernel rebuild or Control A repeat was performed.

Trigger: the review note that Android boot image header v2 defines `id` as a SHA-1
over the payload sections, so Variant B's one-byte DTB change could leave a stale
`id` and a failed boot might then reflect an integrity check instead of DTBO
overlay failure.

**Outcome: the stock image itself does not follow the AOSP `id` algorithm, so no
corrected Variant B was produced (per instruction 5). Variant B stays byte-exact
to its audited hash; the `id` is unchanged and identical to the Control A image
that already booted successfully.**

## 1. The AOSP algorithm (verified against source)

From `system/tools/mkbootimg/mkbootimg.py` (`refs/heads/main`):

```python
def update_sha(sha, f):
    if f:
        sha.update(f.read())                    # whole payload, from position 0
        f.seek(0)
        sha.update(pack('I', filesize(f)))      # little-endian uint32 size
    else:
        sha.update(pack('I', 0))                # empty section -> size only

sha = sha1()
update_sha(sha, args.kernel)
update_sha(sha, args.ramdisk)
update_sha(sha, args.second)
if args.header_version > 0: update_sha(sha, args.recovery_dtbo)
if args.header_version > 1: update_sha(sha, args.dtb)
img_id = pack('32s', sha.digest())               # 20-byte SHA-1, zero-padded
```

So for header v2 with no recovery_dtbo:

```
id = SHA1( kernel  ‖ LE32(kernel_size)
         ‖ ramdisk ‖ LE32(ramdisk_size)
         ‖ second  ‖ LE32(second_size)
         ‖ LE32(0)                      # recovery_dtbo absent: size only
         ‖ dtb     ‖ LE32(dtb_size) )
```

Implementation: [`tools/check_bootimg_id.py`](../tools/check_bootimg_id.py).

**Algorithm validation (independent control):** a LineageOS 24.0 image built with
AOSP `mkbootimg` reproduces its stored id exactly, so the implementation matches
AOSP byte for byte:

| Image | Stored id (SHA-1 part) | AOSP v2 computed | Match |
|---|---|---|---|
| LineageOS 24.0 `boot.img` (AOSP-built control) | `0868fe234f79de962ef60b964d399d9b468a9fda` | `0868fe234f79de962ef60b964d399d9b468a9fda` | **yes** |

## 2. Stock, Control A and Variant B: stored vs expected

All three images have the identical 32-byte `id` field:
`d8beceae87bfb28d4a1b704937740ffb41403c65` followed by 12 zero bytes
(`pack('32s', …)` padding), i.e. the SHA-1 prefix is
`d8beceae87bfb28d4a1b704937740ffb41403c65`.

| Image | Stored id (SHA-1 part) | AOSP v2 computed | Match |
|---|---|---|---|
| Stock `boot_b.img` | `d8beceae87bfb28d4a1b704937740ffb41403c65` | `a658d0aacb38baf5ad1220a1433cc1de33f566da` | **no** |
| Control A `control-a-diagtest.img` (booted, O1) | `d8beceae87bfb28d4a1b704937740ffb41403c65` | `a658d0aacb38baf5ad1220a1433cc1de33f566da` | **no** |
| Variant B `variant-b-cpuq.img` | `d8beceae87bfb28d4a1b704937740ffb41403c65` | `5c98c5b58f40d600ad3b3a5aa2b33e01f792f894` | **no** |
| Stock `boot_a.img` (different content) | `a46f1f59fa155c72ba81c39db83eb3e92ec42168` | (different content) | **no** |

Evidence: [`bootimg-id.json`](evidence/2026-11-20-phase2-variant-b/bootimg-id.json),
[`bootimg-id-aosp-controls.json`](evidence/2026-11-20-phase2-variant-b/bootimg-id-aosp-controls.json).

## 3. Investigation: what the vendor digest covers

`boot_a` and `boot_b` have different payloads **and** different ids
(`a46f1f59…` vs `d8beceae…`), so the field is content-derived at build time — it
is not a constant.

A broad offline probe ([`tools/probe_bootimg_id.py`](../tools/probe_bootimg_id.py),
output [`bootimg-id-probe.txt`](evidence/2026-11-20-phase2-variant-b/bootimg-id-probe.txt))
tried, against both dumps:

- AOSP v2 exactly; AOSP-style without the empty recovery slot; v1/v0-style
  (kernel + ramdisk + second with sizes); sizes-only (files read at EOF);
- all 24 permutations of kernel/ramdisk/second/dtb;
- raw and page-padded payloads; sizes little-endian and big-endian; sizes before
  or after payloads;
- per-section SHA-1 digests concatenated; every single section; section pairs;
- whole header page, header+payload, whole pre-AVB content, whole partition image,
  each with and without zeroing the `id` field first;
- the OnePlus `UNCOMPRESSED_IMG` wrapper: the inner arm64 `Image`
  (`ARMd` magic at 76, inner size 50 057 904 B) instead of the wrapper.

**No construction reproduces the stored digest.** Cross-artifact SHA-1s
(`vbmeta_*`, `dtbo_*`, full partition dumps) do not match either.

Interpretation: the stored `id` was produced by a vendor build step over
build-time inputs that are not the stored payload (or a proprietary scheme), and
the field is therefore *stale/opaque relative to the image bytes*. The OnePlus
images carry a 20-byte custom kernel wrapper (`UNCOMPRESSED_IMG` + 4 bytes) that
is plausibly added after the AOSP id was computed, which alone would make the
field stale.

## 4. Consequence for the experiment

1. **The AOSP `id` is not enforced by this ABL (OBSERVED logic).** The stock image
   itself violates the AOSP digest (`a658d0aa…` computed vs `d8beceae…` stored)
   yet boots on this device; Control A booted with the same non-AOSP value.
   Therefore the ABL cannot be recomputing and enforcing the AOSP SHA-1.
2. **A corrected Variant B is not applicable.** Recomputation would only be valid
   if stock and Control A matched the AOSP digest. They do not, and instruction 5
   forbids blindly writing a value that the vendor format does not use. Setting
   the AOSP digest would introduce 20 bytes of change with no evidence behind it,
   and would differ from the value the ABL has already accepted.
3. **Keeping the `id` unchanged is the conservative, auditable choice.** Variant B
   remains the Control A image with exactly one modified DTB byte; its `id` is the
   same value that Control A booted with. The `id` is therefore a **constant, not
   an experimental variable** — which is also the design requirement.
4. **Residual, non-eliminable-offline caveat.** A vendor-specific self-consistency
   check of unknown semantics that covers the DTB cannot be reconstructed or
   ruled out offline. If such a check existed, any DTB modification would fail it
   regardless of the `id` value we could write (we cannot compute the vendor
   digest). This is exactly why a Variant B failure is classified as **supporting
   evidence for the DTBO hypothesis, not proof excluding other ABL checks**
   ([matrix §6a](phase2-experiment-matrix.md)).

## 5. Decision

- **No corrected Variant B image is produced.**
- **Variant B remains** `artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img`,
  size 78 893 056 B, **SHA-256
  `4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34`**,
  differing from Control A by exactly one byte (offset 71 267 366).
- The image verifier now asserts the `id` field identity explicitly, and the
  Variant B launcher's preflight checks the stored `id` in addition to the whole
  image SHA-256, so an accidental `id` change cannot slip through.
- The experiment is **valid as designed**, with the caveat in §4.4 stated in the
  runbook and in the evidence matrix.

## 6. Reproduce

```powershell
python tools/check_bootimg_id.py `
  --image artifacts/device/2026-11-20-slot-b/boot_b.img `
  --image artifacts/pmos/2026-11-20-diag/control-a-diagtest.img `
  --image artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img `
  --json docs/evidence/2026-11-20-phase2-variant-b/bootimg-id.json

python tools/check_bootimg_id.py `
  --image artifacts/lineageos/lineage-24.0-20261115/boot.img `
  --json docs/evidence/2026-11-20-phase2-variant-b/bootimg-id-aosp-controls.json

python tools/probe_bootimg_id.py artifacts/device/2026-11-20-slot-b/boot_b.img `
  artifacts/device/2026-11-20-slot-b/boot_a.img
```
