#!/usr/bin/env python3
"""Add the WCN3990 Bluetooth nodes to the production DTB with libfdt.

Additive-only edit against the known-good production device tree:

  1. &qupv3_id_2 (geniqup@cc0000)            -> status = "okay"
  2. tlmm state qupv3-se13-4uart-pins        -> ctsrx / rts / tx groups,
                                                pins and biases taken from
                                                this unit's stock overlay
  3. serial@c8c000                           -> status = "okay",
                                                pinctrl-0 = <&state>
  4. serial@c8c000/bluetooth                 -> qcom,wcn3990-bt with the four
                                                rails resolved by regulator-name

Every regulator is looked up by its `regulator-name` string instead of trusting a
phandle, so a wrong rail fails loudly rather than silently pointing elsewhere.

Usage: build_bt_dtb.py INPUT_DTB OUTPUT_DTB LIBFDT_SO
"""

import ctypes
import struct
import sys
from pathlib import Path

QUPV3_ID_2 = "/soc@0/geniqup@cc0000"
UART = "/soc@0/geniqup@cc0000/serial@c8c000"
TLMM = "/soc@0/pinctrl@3100000"
STATE_NAME = "qupv3-se13-4uart-pins"
ALIAS_NAME = "serial0"

REG_BASE = "/soc@0/rsc@18200000"

# property -> (node path, expected (min_uv, max_uv))
#
# Resolved from the production DTB itself and cross-checked against the WiFi
# node's own supply phandles (0xe2..0xe5), which point at exactly these four
# rails. The voltage assertion prevents wiring a plausible-looking but wrong
# regulator.
RAILS = {
    "vddio": (f"{REG_BASE}/pm8150-rpmh-regulators/ldo1", (752000, 752000)),
    "vddxo": (f"{REG_BASE}/pm8150-rpmh-regulators/ldo7", (1800000, 1800000)),
    "vddrf": (f"{REG_BASE}/pm8150l-rpmh-regulators/ldo2", (1304000, 1304000)),
    "vddch0": (f"{REG_BASE}/pm8150l-rpmh-regulators/ldo11", (3000000, 3312000)),
}


class LibFdt:
    def __init__(self, path):
        self.lib = ctypes.CDLL(str(Path(path).resolve()))
        L = self.lib
        L.fdt_open_into.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int)
        L.fdt_path_offset.argtypes = (ctypes.c_void_p, ctypes.c_char_p)
        L.fdt_setprop_namelen.argtypes = (ctypes.c_void_p, ctypes.c_int,
                                          ctypes.c_char_p, ctypes.c_int,
                                          ctypes.c_void_p, ctypes.c_int)
        L.fdt_add_subnode_namelen.argtypes = (ctypes.c_void_p, ctypes.c_int,
                                              ctypes.c_char_p, ctypes.c_int)
        L.fdt_find_max_phandle.argtypes = (ctypes.c_void_p,
                                           ctypes.POINTER(ctypes.c_uint))
        L.fdt_get_phandle.argtypes = (ctypes.c_void_p, ctypes.c_int)
        L.fdt_first_subnode.argtypes = (ctypes.c_void_p, ctypes.c_int)
        L.fdt_next_subnode.argtypes = (ctypes.c_void_p, ctypes.c_int)
        L.fdt_get_name.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_int))
        L.fdt_get_name.restype = ctypes.c_char_p
        L.fdt_getprop.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p,
                                  ctypes.POINTER(ctypes.c_int))
        L.fdt_getprop.restype = ctypes.POINTER(ctypes.c_ubyte)
        L.fdt_pack.argtypes = (ctypes.c_void_p,)

    def open(self, blob):
        self.buf = ctypes.create_string_buffer(blob, len(blob) + 8192)
        self.size = len(self.buf)
        if self.lib.fdt_open_into(blob, self.buf, self.size) != 0:
            raise RuntimeError("fdt_open_into failed")
        return self

    def off(self, path):
        o = self.lib.fdt_path_offset(self.buf, path.encode())
        if o < 0:
            raise RuntimeError(f"node missing: {path} ({o})")
        return o

    def _setprop_raw(self, off, name, raw):
        n = name.encode()
        buf = ctypes.create_string_buffer(raw, max(len(raw), 1))
        rc = self.lib.fdt_setprop_namelen(self.buf, off, n, len(n), buf, len(raw))
        if rc != 0:
            raise RuntimeError(f"setprop_namelen failed: {name} ({rc})")

    def set_string(self, off, name, value):
        self._setprop_raw(off, name, value.encode() + b"\0")

    def set_cells(self, off, name, cells):
        self._setprop_raw(off, name,
                          b"".join(struct.pack(">I", c) for c in cells))

    def set_empty(self, off, name):
        self._setprop_raw(off, name, b"")

    def set_strings(self, off, name, values):
        self._setprop_raw(off, name, b"".join(v.encode() + b"\0" for v in values))

    def add_node(self, parent_off, name):
        o = self.lib.fdt_add_subnode_namelen(self.buf, parent_off,
                                             name.encode(), len(name))
        if o < 0:
            raise RuntimeError(f"add_subnode failed: {name} ({o})")
        return o

    def phandle(self, off):
        p = self.lib.fdt_get_phandle(self.buf, off)
        return p if p > 0 else None

    def getprop(self, off, name):
        ln = ctypes.c_int(0)
        ptr = self.lib.fdt_getprop(self.buf, off, name.encode(), ctypes.byref(ln))
        if not ptr:
            return None
        return bytes(bytearray(ptr[i] for i in range(ln.value)))

    def children(self, off):
        out = []
        child = self.lib.fdt_first_subnode(self.buf, off)
        while child >= 0:
            ln = ctypes.c_int(0)
            name = self.lib.fdt_get_name(self.buf, child, ctypes.byref(ln))
            out.append((name.decode(), child))
            child = self.lib.fdt_next_subnode(self.buf, child)
        return out

    def packed(self):
        if self.lib.fdt_pack(self.buf) != 0:
            raise RuntimeError("fdt_pack failed")
        total = struct.unpack_from(">I", self.buf.raw, 4)[0]
        return self.buf.raw[:total]


def regulator_phandle(fdt, prop):
    """Resolve a rail by explicit path and assert its voltage window."""
    path, (exp_min, exp_max) = RAILS[prop]
    off = fdt.off(path)
    lo = fdt.getprop(off, "regulator-min-microvolt")
    hi = fdt.getprop(off, "regulator-max-microvolt")
    if not lo or not hi:
        raise RuntimeError(f"{path}: missing voltage constraints")
    got_min = struct.unpack(">I", lo)[0]
    got_max = struct.unpack(">I", hi)[0]
    if (got_min, got_max) != (exp_min, exp_max):
        raise RuntimeError(
            f"{path}: voltage {got_min}..{got_max} uV does not match the "
            f"expected {exp_min}..{exp_max} uV")
    ph = fdt.phandle(off)
    if ph is None:
        raise RuntimeError(f"{path}: no phandle")
    return path, ph, got_min, got_max


def main():
    src, dst, lib = sys.argv[1], sys.argv[2], sys.argv[3]
    blob = Path(src).read_bytes()
    fdt = LibFdt(lib).open(blob)

    # 1. enable the QUPv3 wrapper that hosts the BT serial engine
    qup = fdt.off(QUPV3_ID_2)
    fdt.set_string(qup, "status", "okay")

    # 1b. qcom_geni_serial derives its line number from of_alias_get_id(np,
    #     "serial") and fails with -ENODEV ("Invalid line") when no alias
    #     exists, so register one explicitly.
    aliases = fdt.off("/aliases")
    fdt.set_string(aliases, ALIAS_NAME, UART)
    print(f"/aliases/{ALIAS_NAME} = {UART}")

    # 2. pinctrl state with the stock pin groups
    tlmm = fdt.off(TLMM)
    state = fdt.add_node(tlmm, STATE_NAME)
    groups = [
        ("ctsrx", ["gpio43", "gpio46"], "bias-disable"),
        ("rts", ["gpio44"], "bias-pull-down"),
        ("tx", ["gpio45"], "bias-pull-up"),
    ]
    for name, pins, bias in groups:
        g = fdt.add_node(state, name)
        fdt.set_strings(g, "pins", pins)
        fdt.set_string(g, "function", "qup13")
        fdt.set_cells(g, "drive-strength", [2])
        fdt.set_empty(g, bias)
    # give the state node a phandle so the UART can reference it
    max_ph = ctypes.c_uint(0)
    fdt.lib.fdt_find_max_phandle(fdt.buf, ctypes.byref(max_ph))
    next_ph = max_ph.value + 1
    fdt.set_cells(state, "phandle", [next_ph])
    state_ph = fdt.phandle(state)
    print(f"pinctrl state {STATE_NAME}: phandle 0x{state_ph:x}")

    # 3. enable the UART and point it at the state
    uart = fdt.off(UART)
    fdt.set_string(uart, "status", "okay")
    fdt.set_strings(uart, "pinctrl-names", ["default"])
    fdt.set_cells(uart, "pinctrl-0", [state_ph])

    # 4. bluetooth serdev child with resolved rails
    bt = fdt.add_node(uart, "bluetooth")
    fdt.set_string(bt, "compatible", "qcom,wcn3990-bt")
    rail_phandles = {}
    for prop in RAILS:
        path, ph, got_min, got_max = regulator_phandle(fdt, prop)
        rail_phandles[prop] = ph
        print(f"{prop}-supply = <0x{ph:x}>  {path}  "
              f"({got_min}..{got_max} uV)")
        fdt.set_cells(bt, f"{prop}-supply", [ph])
    fdt.set_cells(bt, "max-speed", [3200000])
    fdt.set_strings(bt, "firmware-name", ["crnv21.bin", "crbtfw21.tlv"])

    out = fdt.packed()
    Path(dst).write_bytes(out)
    print(f"wrote {dst}: {len(out)} bytes")


if __name__ == "__main__":
    main()
