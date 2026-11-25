# Modem / cellular-data kernel patches (Linux 7.0.0-sm8150)

Apply in `series` order to the project kernel baseline, **without building**:

```sh
patch -p1 --dry-run --binary -i patches/kernel/modem/<name>.patch -d build/kernel-src   # check
patch -p1          --binary -i patches/kernel/modem/<name>.patch -d build/kernel-src   # apply
```

Both patches below were generated from the actual `build/kernel-src` (7.0.0)
sources and pass `patch -p1 --dry-run --binary` (GNU patch 2.7.6, Git for
Windows `usr/bin/patch.exe`). Kernel files are LF; these patches are LF too.

## Result of the nura port (0013–0016 -> 7.0)

The reference project carries four IPA-studies patches
(`artifacts/ksrc/tmp/github/guacamole_nura/device/testing/linux-postmarketos-qcom-sm8150/`).
Against the 7.0 tree, **three of the four are already upstream** — the 7.0
tree ships the whole IPA v4.1 enablement:

| nura patch | 7.0 status | Evidence |
|---|---|---|
| 0013 add IPA v4.1 platform data | **already applied** — `Reversed (or previously applied) patch detected!` for Makefile/ipa_data.h/ipa_main.c; `data/ipa_data-v4.1.c` already exists | `drivers/net/ipa/data/ipa_data-v4.1.c` (483 lines, © 2025 Andrew Gigena), `IPA_DATA_VERSIONS := ... 4.1 ...`, `ipa_match[]` has `qcom,sm8150-ipa` -> `ipa_data_v4_1` |
| 0014 add v4.1 register definitions | **already applied** — same rejection; `reg/ipa_reg-v4.1.c` exists; `ipa_regs()`/`gsi_regs()` already carry `IPA_VERSION_4_1` | `drivers/net/ipa/reg/ipa_reg-v4.1.c` (541 lines), `ipa_reg.c:117`, `gsi_reg.c:99` |
| 0015 bound `gsi_trans_commit_wait()` | **GAP — ported here as 0001** (original applies after LF normalisation, but 6.17 line numbers/context; regenerated against 7.0 and adds the missing `<linux/jiffies.h>` include) | `gsi_trans.c:622` is still the unbounded `wait_for_completion()`; `ipa_modem.c:435` `ipa_modem_notify()` -> `ipa_modem_crashed()` -> `ipa_table_hash_flush()`/`ipa_mem_zero_modem()` -> `gsi_trans_commit_wait()` inside the rproc recovery notifier |
| 0016 `ENDP_INIT_CTRL` for v4.1 | **already applied** — `Reversed ... detected`; upstream v4.1 reg file has `REG_STRIDE_FIELDS(ENDP_INIT_CTRL, endp_init_ctrl, 0x800, 0x70)` at line 242 and the `reg_array[]` entry | `drivers/net/ipa/reg/ipa_reg-v4.1.c:242,447` |

Note: the originals in the nura clone have CRLF endings (checked out on
Windows), so a raw `patch --dry-run` against the LF kernel tree reports
`Hunk #1 FAILED ... (different line endings)` before any content check. The
table above is the result after normalising the copies to LF
(`patches/kernel/modem/.work/` during verification, not shipped).

## 0002 — RFC candidate, needs hardware confirmation

`ipa_data-v4.1.c` (upstream) maps `IPA_ENDPOINT_AP_MODEM_TX`
(downstream `IPA_CLIENT_APPS_WAN_PROD`) to channel 2 / endpoint 3. Downstream
`ipa3_ep_mapping[IPA_4_1]` and every other mainline data file use channel 3 /
endpoint 2 for this client; endpoint 3 also collides with `MODEM_AP_TX`.
Nothing else in the v4.1 data was found to differ from downstream. Keep it in
the series for the first data-path test, and drop it if hardware shows the
upstream mapping moves traffic — see `docs/modem/recon.md` §4.3.

No other 7.0 driver changes are needed for MPSS, GLINK/QRTR, SMMU, rmnet or
the IPA firmware loader; the gaps are device tree + firmware + userspace.
