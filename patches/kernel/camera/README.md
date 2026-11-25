# Kernel patches: SM8150 CAMSS / CCI / IMX586 / IMX471 / LC898217XC for OnePlus 7 (guacamoleb)

Ported to the project's Linux **7.0.0** tree (`build/kernel-src`). Reference
source: `artifacts/ksrc/tmp/github/guacamole_nura` patches 0025–0047
(themselves a rebase of `hotdog-linux-bringup` 0055–0139 onto 6.17, with the
hotdog board DTS hunks stripped), re-derived against 7.0 and re-cut with git.

Apply order is the `series` file. All files are LF, `git format-patch` style;
apply from the kernel tree root:

```sh
while read -r p; do patch -p1 --binary -i "$p" || break; done < series
# or: git am --whitespace=nowarn < <(cat $(cat series))
```

## Files

| File | Subject | Touches |
|---|---|---|
| 0001 | media: camss: add SM8150 support | camss.c (SM8150 resource tables, `qcom,sm8150-camss`) |
| 0002 | media: camss: give sm8150 its own CSIPHY generation | camss.h, camss.c, camss-csiphy-3ph-1-0.c, camss-vfe.c |
| 0003 | media: camss: report VFE interrupt status during bring-up | camss-vfe-17x.c |
| 0004 | media: camss: keep sm8150 DMA inside the addressable range | camss.c |
| 0005 | media: camss: vote camera NoC bandwidth on sm8150 | camss.c |
| 0006 | media: camss: program the sm8150 CAMNOC quality of service | camss-vfe-17x.c |
| 0007 | media: camss: vote the internal sm8150 CAMNOC path | camss.c |
| 0008 | media: camss: enable the SM8150 HF AXI bridge | camss.c |
| 0009 | media: qcom: camss: add SM8150 C-PHY support | camss-csid*.c/h, camss-csiphy*.c/h, camss.c |
| 0010 | media: qcom: camss: unwind failed stream starts | camss-vfe.c, camss-video.c |
| 0011 | media: i2c: add Sony IMX586 main camera | Kconfig, Makefile, imx586.c (new) |
| 0012 | media: i2c: complete IMX586 userspace metadata | imx586.c |
| 0013 | media: i2c: add OnePlus IMX471 front camera | Kconfig, Makefile, imx471.c (new) |
| 0014 | media: i2c: add LC898217XC lens actuator support | Kconfig, Makefile, ak7375.c, lc898217xc.c (new) |
| 0015 | media: lc898217xc: use the documented ready transaction | lc898217xc.c |
| 0016 | media: qcom: camss: hold the VFE required-opp only while the domain is on | camss.c |
| 0017 | dt-bindings: i2c: add SM8150 CCI compatible | Documentation/.../qcom,i2c-cci.yaml |

`SHA256SUMS` covers every patch.

## Verification performed (offline; no hardware, no kernel build here)

Method: a pristine mirror of every touched 7.0.0 file was assembled
(`drivers/media/platform/qcom/camss/*`, `drivers/media/i2c/{Kconfig,Makefile,
ak7375.c}`, the CCI binding), the series applied in order with
`patch -p1 --binary`, and reject/backup files checked.

| Patch | Standalone `patch --dry-run` vs pristine 7.0 | In-series |
|---|---|---|
| 0001, 0003, 0004, 0006, 0007, 0009, 0010, 0011, 0014, 0016, 0017 | PASS | PASS |
| 0002, 0005, 0008 | needs prior 0001 (they edit the tables/struct 0001 adds) | PASS |
| 0012, 0013, 0015 | need the file created by 0011/0014 (and 0013 the Makefile line) | PASS |

Result: **17/17 apply in series, exit 0, no rejects, no fuzz.**

Deliberately not ported, with reasons: nura 0035/0036 (S5K3M5 already upstream
in 7.0 — patch reverses; no telephoto on this board), 0039/0040 (IMX481
absent), 0042 (telephoto AF), 0045 (AK7374 absent), 0047 (drm/msm GEM fix
already upstream), hotdog 0056/0057 DTS hunks and 0059–0139 board/pop-up work
(GM1901 rails and front-camera hardware differ; see docs/cameras/recon.md).

Three hunks required genuine re-porting to 7.0: the compatible-table hunk of
0001 (7.0 grew `qcom,sm6150-camss`), the Makefile hunk of 0013 (7.0's
`drivers/media/i2c/Makefile` reordered), and the `camss_probe` hunk of 0016
(7.0 replaced `camss_of_parse_ports()` with `camss_parse_ports()`).

Not compile-tested (explicitly out of scope for this task: no kernel or Docker
builds were run). The DT fragment is compile-tested separately with bare dtc
(`dts/drafts/camera-check.dts`).
