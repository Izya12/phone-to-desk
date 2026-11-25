#!/usr/bin/env python3
"""Build separate GM1901 volume, touch and GPU candidates from the M2 DTB."""

import argparse
import struct
import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(TOOLS), str(TOOLS / "internal-display")]
from build_boot_kernel_panel import main as build_boot, sha
from fdt_overlay_sim import Fdt

ROOT = TOOLS.parent
M2 = ROOT / "build/m2-dp2p"
BASE = ROOT / "artifacts/displayport/20261122-dp/dp2p-panel.dtb"
BASE_SHA = "8d1944903f290fed347a5703a021d10db463b0916dc0f51ec1b872001e3f7749"
STAGE_A = ROOT / "artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img"
SOC = "/soc@0"
TLMM = SOC + "/pinctrl@3100000"
PMIC_GPIO = SOC + "/spmi@c440000/pmic@0/gpio@c000"
L17 = SOC + "/rsc@18200000/pm8150-rpmh-regulators/ldo17"
I2C17 = SOC + "/geniqup@cc0000/i2c@c80000"
GPU = SOC + "/gpu@2c00000"
GMU = SOC + "/gmu@2c6a000"


def cells(*values):
    return struct.pack(f">{len(values)}I", *values)


def strings(*values):
    return b"".join(value.encode("ascii") + b"\0" for value in values)


def properties(blob):
    tree = Fdt(blob)
    if not tree.valid:
        raise ValueError(tree.notes)
    return {node.path(): {name: tree.getprop(node, name) for name in node.props}
            for node in tree.iter_nodes()}


def add(nodes, path, props):
    if path in nodes or (path.rpartition("/")[0] or "/") not in nodes:
        raise ValueError(f"cannot add {path}")
    nodes[path] = props


def phandle(nodes, path):
    props = nodes[path]
    if "phandle" not in props:
        highest = max(int.from_bytes(node.get("phandle", b""), "big")
                      for node in nodes.values())
        props["phandle"] = cells(highest + 1)
    return int.from_bytes(props["phandle"], "big")


def enable(nodes, path):
    if nodes[path]["status"] != strings("disabled"):
        raise ValueError(f"unexpected baseline status for {path}")
    nodes[path]["status"] = strings("okay")


def volume(nodes):
    pins = PMIC_GPIO + "/volume-keys-state"
    add(nodes, pins, {
        "pins": strings("gpio6", "gpio7"), "function": strings("normal"),
        "bias-pull-up": b"", "input-enable": b"", "power-source": cells(1),
    })
    keys = "/gpio-keys"
    add(nodes, keys, {
        "compatible": strings("gpio-keys"), "pinctrl-names": strings("default"),
        "pinctrl-0": cells(phandle(nodes, pins)),
    })
    for name, gpio, keycode in (("volume-up", 6, 115), ("volume-down", 7, 114)):
        add(nodes, f"{keys}/{name}", {
            "label": strings(name), "linux,code": cells(keycode),
            "gpios": cells(phandle(nodes, PMIC_GPIO), gpio, 1),
            "debounce-interval": cells(15),
        })


def touch(nodes):
    # geni_i2c requests a TX DMA channel unconditionally (dev_err_probe on
    # failure), so the GPI DMA controller must be enabled or the bus stays in a
    # permanent deferred probe and the touchscreen child is never created.
    enable(nodes, SOC + "/dma-controller@c00000")
    irq = TLMM + "/touch-irq-state"
    reset = TLMM + "/touch-reset-state"
    add(nodes, irq, {
        "pins": strings("gpio122"), "function": strings("gpio"),
        "input-enable": b"", "bias-disable": b"", "drive-strength": cells(8),
    })
    add(nodes, reset, {
        "pins": strings("gpio54"), "function": strings("gpio"),
        "bias-pull-up": b"", "drive-strength": cells(8),
    })
    vio = "/regulator-touch-vio"
    add(nodes, vio, {
        "compatible": strings("regulator-fixed"),
        "regulator-name": strings("touch-vio"),
        "regulator-min-microvolt": cells(1800000),
        "regulator-max-microvolt": cells(1800000),
        "gpio": cells(phandle(nodes, TLMM), 119, 0), "enable-active-high": b"",
    })
    nodes[L17]["regulator-min-microvolt"] = cells(3008000)
    enable(nodes, I2C17)
    target = I2C17 + "/touchscreen@20"
    add(nodes, target, {
        "compatible": strings("syna,rmi4-i2c"), "reg": cells(0x20),
        "interrupt-parent": cells(phandle(nodes, TLMM)),
        "interrupts": cells(122, 8),  # IRQ_TYPE_LEVEL_LOW
        "pinctrl-names": strings("default"),
        "pinctrl-0": cells(phandle(nodes, irq), phandle(nodes, reset)),
        "vdd-supply": cells(phandle(nodes, L17)),
        "vio-supply": cells(phandle(nodes, vio)),
        "reset-gpios": cells(phandle(nodes, TLMM), 54, 1),
        "syna,startup-delay-ms": cells(100),
        "#address-cells": cells(1), "#size-cells": cells(0),
    })
    for function in (0x11, 0x12):
        add(nodes, f"{target}/rmi4-f{function:x}@{function:x}", {
            "reg": cells(function), "syna,sensor-type": cells(1),
        })


def gpu(nodes):
    enable(nodes, GPU)
    enable(nodes, GMU)
    nodes[GPU + "/zap-shader"]["firmware-name"] = strings(
        "qcom/sm8150/oneplus7/a640_zap.mdt"
    )


def combo(nodes):
    """GPU enablement, the touchscreen wiring and the volume keys.

    The volume keys were originally left out of the combined trial; Sxmo uses
    them as its primary navigation buttons, so the combined variant now carries
    them too (validated separately in the `volume` variant).
    """
    gpu(nodes)
    touch(nodes)
    volume(nodes)


def pack(base, nodes):
    """Serialize the tree with original node order, phandles and reserve map."""
    children = {path: [] for path in nodes}
    for path in nodes:
        if path != "/":
            children[path.rpartition("/")[0] or "/"].append(path)
    names = {}
    string_table = bytearray()
    body = bytearray()

    def padded(data):
        return data + bytes(-len(data) % 4)

    def emit(path):
        body.extend(cells(1) + padded(strings(path.rpartition("/")[2])))
        for name, value in nodes[path].items():
            if name not in names:
                names[name] = len(string_table)
                string_table.extend(strings(name))
            body.extend(cells(3, len(value), names[name]) + padded(value))
        for child in children[path]:
            emit(child)
        body.extend(cells(2))

    emit("/")
    body.extend(cells(9))
    magic, _, old_struct, _, reserve, version, compat, boot_cpu, _, _ = struct.unpack_from(">10I", base)
    reserve_map = base[reserve:old_struct]
    struct_offset = 40 + len(reserve_map)
    strings_offset = struct_offset + len(body)
    header = cells(magic, strings_offset + len(string_table), struct_offset,
                   strings_offset, 40, version, compat, boot_cpu, len(string_table), len(body))
    return header + reserve_map + body + string_table


def main():
    variants = {"volume": volume, "touch": touch, "gpu": gpu, "combo": combo}
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("feature", choices=variants)
    parser.add_argument("output", type=Path)
    parser.add_argument("--kernel", "--touch-kernel", dest="kernel", type=Path,
                        help="Image.gz to wrap instead of the pinned M2 kernel")
    parser.add_argument("--dtb-only", action="store_true",
                        help="write only the DTB, never a boot image")
    args = parser.parse_args()

    base = BASE.read_bytes()
    if sha(base) != BASE_SHA:
        raise SystemExit("M2 baseline DTB digest mismatch")
    nodes = properties(base)
    variants[args.feature](nodes)
    result = pack(base, nodes)
    if properties(result) != nodes:
        raise SystemExit("DTB semantic round-trip failed")
    args.output.mkdir(parents=True, exist_ok=True)
    dtb = args.output / f"m2-{args.feature}.dtb"
    dtb.write_bytes(result)
    print(f"{sha(result)}  {dtb}")
    if args.dtb_only:
        return
    kernel = args.kernel
    if kernel is None:
        if args.feature == "touch":
            return
        kernel = M2 / "Image-m2-dp2p.gz"
        if sha(kernel.read_bytes()) != "1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb":
            raise SystemExit("M2 kernel digest mismatch")
    build_boot(STAGE_A, kernel, dtb, args.output / f"boot-m2-{args.feature}.img")


if __name__ == "__main__":
    main()
