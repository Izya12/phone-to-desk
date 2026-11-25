# GM1901 volume keys — hardware validation, 2026-11-25

Verdict: **PASS** for `KEY_VOLUMEUP` and `KEY_VOLUMEDOWN` on the GM1901
(`guacamoleb`), serial `37d5a1f7`, slot A. Both keys produce matched
press/release events through the `gpio-keys` input device, and no events
appear while the phone is idle.

Every observation below is OBSERVED on this unit unless a line says otherwise.

## Vehicle

| Item | Value |
| --- | --- |
| Image | `build/hardware-gm1901/boot-m2-volume.img`, 27 590 656 B |
| Image SHA-256 | `0c4e4f2f5908afd2344438811a35154c75d818d96a85b61162dcb3dc51d65edf` |
| Kind | temporary boot (`fastboot boot`), RAM only, no partition write |
| Kernel | `7.0.0-sm8150-panel #5 SMP PREEMPT Sun Nov 22 06:56:08 UTC 2026` |
| Ramdisk | Stage A, `6559c500…d7efe`, byte-identical to the M2 boot image |
| Boot transcript | `Sending 'boot.img' (26944 KB) OKAY [0.678s]`, `Booting OKAY [0.079s]`, exit 0, anchor `2026-11-25T10:55:14.591Z` |
| Access | USB NCM `172.16.42.1`, SSH available 24 s after the command |

The kernel release equals the release installed on the rootfs
(`/lib/modules/7.0.0-sm8150-panel`), so the unchanged rootfs modules load
normally during a temporary boot.

## Device-tree change

Relative to the M2 DP-2p DTB the volume candidate adds only:

* `/gpio-keys` — `compatible = "gpio-keys"`, `pinctrl-0` → the PM8150 PMIC GPIO
  pin state below.
* `/soc@0/spmi@c440000/pmic@0/gpio@c000/volume-keys-state` — `pins = "gpio6",
  "gpio7"`, `function = "normal"`, `bias-pull-up`, `input-enable`,
  `power-source = 1`.
* `/gpio-keys/volume-up` — `linux,code = 115`, `gpios = <&pmic_gpio 6
  GPIO_ACTIVE_LOW>`, `debounce-interval = 15`.
* `/gpio-keys/volume-down` — `linux,code = 114`, `gpios = <&pmic_gpio 7
  GPIO_ACTIVE_LOW>`, `debounce-interval = 15`.

The offline check compared the generated DTB against the baseline: only these
nodes and properties differ, and every phandle reference resolves.

## Kernel binding

`dmesg` at boot:

```
[    0.572374] input: gpio-keys as /devices/platform/gpio-keys/input/input1
```

`/proc/bus/input/devices`:

```
I: Bus=0019 Vendor=0001 Product=0001 Version=0100
N: Name="gpio-keys"
P: Phys=gpio-keys/input0
S: Sysfs=/devices/platform/gpio-keys/input/input1
H: Handlers=kbd event1
B: PROP=0
B: EV=3
B: KEY=c000000000000 0
```

`cat /sys/class/input/event1/device/capabilities/key` returns
`c000000000000 0`. In the printed big-endian bitmap those two words are
`word1 = 0xc000000000000`, `word0 = 0`, i.e. bits 114 and 115 only —
`KEY_VOLUMEDOWN` and `KEY_VOLUMEUP`, with no other keycodes.

## Event capture

The node is `root:input 0660` with no ACL and `pmos` is not in the `input`
group, so one interactive `sudo` was used to run a bounded capture script
(`capture_keys.sh`, written to `/tmp`, reads `/dev/input/event1` for 60 s into
`/tmp` only). The raw stream was fetched over SSH and decoded on the host by
`tools/hardware/decode_evdev.py`.

| Metric | Value |
| --- | --- |
| Raw bytes | 2304 |
| Records | 96 × 24-byte aarch64 `input_event` |
| EV_KEY records | 48 (24 press + 24 release) |
| EV_SYN records | 48 |
| `KEY_VOLUMEDOWN` | 15 press / 15 release |
| `KEY_VOLUMEUP` | 9 press / 9 release |
| Unbalanced pairs | 0 |
| Autorepeat records | 0 |
| Active span | 16.842 s |
| Idle tail inside the 60 s window | **43.158 s with zero events** |

Result: both volume keys work, each press is followed by exactly one release,
and there are no stuck, repeated or spurious events at idle.

## Host USB transport finding (resolved during this test)

Two `fastboot boot` attempts of the same verified image failed during download:

* `Write to device failed in SendBuffer() (no link)` — `2026-11-25T10:50:06Z`
* `Write to device failed (no link)` — `2026-11-25T10:53:09Z`, after USB
  selective suspend had already been disabled on the host

In both cases the device stayed in fastboot, no partition was written and no
kernel ran. A trivial `getvar serialno` also failed once with
`Too many links`, which is a host USB stack error, not an ABL reply.

The port path was the factor. The failing port sat on an **ASMedia USB 3.20**
controller behind the **USB4 host router**:

```
old: PCIROOT(0)#PCI(0202)#PCI(0000)#PCI(0200)#PCI(0000)#USBROOT(0)#USB(4)
     ACPI: UXHC → UHUB → UHS2 (USB4 tunnel)
```

After the owner moved the cable to an **AMD USB 3.20** controller port
(`VEN_1022:DEV_43FC`, through a Genesys Logic `VID_05E3:PID_0610` hub):

```
new: PCIROOT(0)#PCI(0201)#PCI(0000)#PCI(0C00)#PCI(0000)#USBROOT(0)#USB(7)#USB(2)
```

the same command transferred 26 944 KB in **0.678 s**, matching the previously
successful 26 920 KB transfer in 0.668 s (journal, 2026-11-21). All ten
`getvar` reads then succeeded (0 failures) and the battery read stayed at
4208 mV across four samples.

Operational consequence: **for fastboot transfers on this host use the AMD USB
controller port, not the ASMedia/USB4 path.** The image, the ABL and the
payload size are ruled out as causes because the identical payload class had
already transferred successfully and succeeded immediately after the port
change.

## Residual unknowns

* Root is required to read the evdev node; each key or touch capture needs one
  interactive `sudo` until `pmos` is added to the `input` group by an explicit
  decision.
* Desktop mixer/volume integration was not tested; this result covers the
  kernel input path only.

## Artifacts

| File | Bytes | SHA-256 |
| --- | --- | --- |
| `evdev-event1.raw` | 2304 | `fcd3289da96788a029197aa12d5445f202165ac8e2ff283e8650014588f54725` |
| `evdev-decoded.json` | 7033 | `c4e634892fa5894374ae32fdc04c91a6448308ed5218dbde21bb602dd1590c3d` |
| `evdev-decoded.txt` | 2775 | `bfb2e18e68fd30ee35afb91047473bdfc202e29cc6c64f8f73a29d9e43a3e0af` |
| `evdev-event1.err` | 11 | `b4a6c06672677cf0e25ec72bec83beae33305cee4b8087f168962014373b02bb` |

Paths:

* capture: `artifacts/hardware-gm1901/volume/keys-20261125T110007Z/`
* boot transcript: `artifacts/hardware-gm1901/volume/fastboot-boot-portchange-20261125T105513Z.log`
* failed attempts: `fastboot-boot-20261125T105001Z.log`, `fastboot-boot-retry1-20261125T105244Z.log`
* port-change preflight: `artifacts/hardware-gm1901/volume/port-change-preflight-20261125T105452Z.log`
* collected boot state: `artifacts/hardware-gm1901/volume-20261125T105513Z/`
