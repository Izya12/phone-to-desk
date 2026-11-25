#!/usr/bin/env python3
"""Bluetooth device-tree for GM1901 — FIX v1 (wake IRQ removed).

Supersedes build_bt_dtb.py, which claimed the `serial0` alias. On SM8150 the
`serial` alias belongs to the console UART and `hsuart` is the high-speed UART
alias; both sm8150-google-flame and sm8150-xiaomi-vayu use
`hsuart0 = &uart13`. This version follows those boards exactly:

  aliases/hsuart0        -> /soc@0/geniqup@cc0000/serial@c8c000
  tlmm qup-uart13-default-state:
        pins gpio43..gpio46, function qup13, drive-strength 2, bias-disable
  serial@c8c000:
        status okay, interrupts -> interrupts-extended
        (GIC SPI 585 level-high, plus tlmm gpio46 edge-falling wake line)
        pinctrl-0 -> the default state
        bluetooth child: qcom,wcn3990-bt + four rails + max-speed + firmware

Usage: build_bt_dtb_fix.py INPUT_DTB OUTPUT_DTB LIBFDT_SO
"""

import ctypes
import struct
import sys
from pathlib import Path

QUPV3_ID_2 = "/soc@0/geniqup@cc0000"
UART = "/soc@0/geniqup@cc0000/serial@c8c000"
TLMM = "/soc@0/pinctrl@3100000"
STATE_NAME = "qup-uart13-default-state"
ALIAS_NAME = "hsuart0"

GIC_SPI_TYPE = 0
GIC_SPI_IRQ = 585
IRQ_TYPE_LEVEL_HIGH = 4
WAKE_GPIO = 46
IRQ_TYPE_EDGE_FALLING = 2

REG_BASE = "/soc@0/rsc@18200000"
RAILS = {
    "vddio": (f"{REG_BASE}/pm8150-rpmh-regulators/ldo1", (752000, 752000)),
    "vddxo": (f"{REG_BASE}/pm8150-rpmh-regulators/ldo7", (1800000, 1800000)),
    "vddrf": (f"{REG_BASE}/pm8150l-rpmh-regulators/ldo2", (1304000, 1304000)),
    "vddch0": (f"{REG_BASE}/pm8150l-rpmh-regulators/ldo11", (3000000, 3312000)),
}


class LibFdt:
    def __init__(self, path):
        self.lib = L = ctypes.CDLL(str(Path(path).resolve()))
        L.fdt_open_into.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int)
        L.fdt_path_offset.argtypes = (ctypes.c_void_p, ctypes.c_char_p)
        L.fdt_setprop_namelen.argtypes = (ctypes.c_void_p, ctypes.c_int,
                                          ctypes.c_char_p, ctypes.c_int,
                                          ctypes.c_void_p, ctypes.c_int)
        L.fdt_delprop.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p)
        L.fdt_add_subnode_namelen.argtypes = (ctypes.c_void_p, ctypes.c_int,
                                              ctypes.c_char_p, ctypes.c_int)
        L.fdt_get_phandle.argtypes = (ctypes.c_void_p, ctypes.c_int)
        L.fdt_first_subnode.argtypes = (ctypes.c_void_p, ctypes.c_int)
        L.fdt_next_subnode.argtypes = (ctypes.c_void_p, ctypes.c_int)
        L.fdt_get_name.argtypes = (ctypes.c_void_p, ctypes.c_int,
                                   ctypes.POINTER(ctypes.c_int))
        L.fdt_get_name.restype = ctypes.c_char_p
        L.fdt_getprop.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p,
                                  ctypes.POINTER(ctypes.c_int))
        L.fdt_getprop.restype = ctypes.POINTER(ctypes.c_ubyte)
        L.fdt_find_max_phandle.argtypes = (ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint))
        L.fdt_pack.argtypes = (ctypes.c_void_p,)

    def open(self, blob):
        self.buf = ctypes.create_string_buffer(blob, len(blob) + 16384)
        if self.lib.fdt_open_into(blob, self.buf, len(self.buf)) != 0:
            raise RuntimeError("fdt_open_into failed")
        return self

    def off(self, path):
        o = self.lib.fdt_path_offset(self.buf, path.encode())
        if o < 0:
            raise RuntimeError(f"node missing: {path} ({o})")
        return o

    def _set(self, off, name, raw):
        n = name.encode()
        buf = ctypes.create_string_buffer(raw, max(len(raw), 1))
        if self.lib.fdt_setprop_namelen(self.buf, off, n, len(n), buf, len(raw)) != 0:
            raise RuntimeError(f"setprop {name} failed")

    def set_string(self, off, name, value):
        self._set(off, name, value.encode() + b"\0")

    def set_cells(self, off, name, values):
        self._set(off, name, b"".join(struct.pack(">I", v) for v in values))

    def set_empty(self, off, name):
        self._set(off, name, b"")

    def set_strings(self, off, name, values):
        self._set(off, name, b"".join(v.encode() + b"\0" for v in values))

    def delprop(self, off, name):
        rc = self.lib.fdt_delprop(self.buf, off, name.encode())
        if rc != 0:
            raise RuntimeError(f"delprop {name} failed ({rc})")

    def add_node(self, parent, name):
        o = self.lib.fdt_add_subnode_namelen(self.buf, parent, name.encode(), len(name))
        if o < 0:
            raise RuntimeError(f"add_subnode {name} failed ({o})")
        return o

    def phandle(self, off):
        p = self.lib.fdt_get_phandle(self.buf, off)
        return p if p > 0 else None

    def getprop(self, off, name):
        ln = ctypes.c_int(0)
        ptr = self.lib.fdt_getprop(self.buf, off, name.encode(), ctypes.byref(ln))
        return None if not ptr else bytes(bytearray(ptr[i] for i in range(ln.value)))

    def children(self, off):
        out, child = [], self.lib.fdt_first_subnode(self.buf, off)
        while child >= 0:
            ln = ctypes.c_int(0)
            out.append((self.lib.fdt_get_name(self.buf, child, ctypes.byref(ln)).decode(),
                        child))
            child = self.lib.fdt_next_subnode(self.buf, child)
        return out

    def find_by_compatible(self, needle):
        hits = []

        def walk(off, path):
            raw = self.getprop(off, "compatible")
            if raw and needle.encode() in raw:
                hits.append((path, off))
            for name, child in self.children(off):
                walk(child, f"{path}/{name}")

        walk(0, "")
        return hits

    def setp(self, path, name, raw):
        """Set a property by path, re-resolving the offset first.

        libfdt grows/moves the structure block on structural edits, so any
        cached node offset goes stale. Resolving per call keeps every write
        pointed at the live node.
        """
        self._set(self.off(path), name, raw)

    def phandle_at(self, path):
        return self.phandle(self.off(path))

    def packed(self):
        if self.lib.fdt_pack(self.buf) != 0:
            raise RuntimeError("fdt_pack failed")
        return self.buf.raw[:struct.unpack_from(">I", self.buf.raw, 4)[0]]


def main():
    src, dst, lib = sys.argv[1], sys.argv[2], sys.argv[3]
    fdt = LibFdt(lib).open(Path(src).read_bytes())

    # 1. high-speed UART alias (never `serial0`: that one is the console)
    fdt.setp("/aliases", ALIAS_NAME, UART.encode() + b"\0")
    print(f"/aliases/{ALIAS_NAME} = {UART}")

    # 2. QUPv3 wrapper hosting the BT serial engine
    fdt.setp(QUPV3_ID_2, "status", b"okay\0")

    # 3. pin state, exactly as the reference boards define it
    state_path = f"{TLMM}/{STATE_NAME}"
    fdt.add_node(fdt.off(TLMM), STATE_NAME)
    fdt.setp(state_path, "pins", b"gpio43\0gpio44\0gpio45\0gpio46\0")
    fdt.setp(state_path, "function", b"qup13\0")
    fdt.setp(state_path, "drive-strength", struct.pack(">I", 2))
    fdt.setp(state_path, "bias-disable", b"")
    max_ph = ctypes.c_uint(0)
    fdt.lib.fdt_find_max_phandle(fdt.buf, ctypes.byref(max_ph))
    fdt.setp(state_path, "phandle", struct.pack(">I", max_ph.value + 1))
    state_ph = fdt.phandle_at(state_path)
    print(f"pinctrl {STATE_NAME}: phandle 0x{state_ph:x}")

    # 4. UART: enable with the plain GIC interrupt only (fix v1).
    #
    # ROOT CAUSE (BT-P2-1, 2026-11-21): the tlmm gpio46 "wake" interrupt from
    # build_bt_dtb2.py makes msm_gpio_irq_reqres() mux GPIO46 (the UART RX
    # pad) to the GPIO function at probe time. Because this node had only a
    # "default" pinctrl state, geni_se_resources_on()'s
    # pinctrl_pm_select_default_state() is a no-op (pinctrl core returns early
    # when p->state == state), so the RX pad was never muxed back to qup13.
    # Result: TX/RTS/CTS work, RX is electrically disconnected from the SE.
    # Register evidence: GPIO43/44/45 CFG = 0x4 (qup13), GPIO46 CFG = 0x0
    # (GPIO), GPIO46 INTR_CFG = 0xE2.
    #
    # Fix: keep only the GIC SPI 585 interrupt; no wake IRQ is requested, so
    # GPIO46 is never muxed away from qup13. This matches the working
    # OnePlus 7 Pro DT (no wake IRQ) and is one behavioural variable.
    fdt.setp(UART, "status", b"okay\0")
    fdt.setp(UART, "pinctrl-names", b"default\0")
    fdt.setp(UART, "pinctrl-0", struct.pack(">I", state_ph))
    # leave the inherited plain "interrupts" property untouched
    if fdt.getprop(fdt.off(UART), "interrupts") is None:
        raise RuntimeError("plain interrupts property missing")
    fdt.delprop(fdt.off(UART), "interrupts-extended") if fdt.getprop(fdt.off(UART), "interrupts-extended") is not None else None
    print("interrupts: plain GIC only (wake IRQ removed)")

    # 5. serdev Bluetooth child
    bt_path = f"{UART}/bluetooth"
    fdt.add_node(fdt.off(UART), "bluetooth")
    fdt.setp(bt_path, "compatible", b"qcom,wcn3990-bt\0")
    for prop, (path, (lo, hi)) in RAILS.items():
        off = fdt.off(path)            # fresh: struct block moved again
        got = (struct.unpack(">I", fdt.getprop(off, "regulator-min-microvolt"))[0],
               struct.unpack(">I", fdt.getprop(off, "regulator-max-microvolt"))[0])
        if got != (lo, hi):
            raise RuntimeError(f"{path}: {got} != {(lo, hi)}")
        ph = fdt.phandle(off)
        fdt.setp(bt_path, f"{prop}-supply", struct.pack(">I", ph))
        print(f"{prop}-supply = <0x{ph:x}> ({path}, {lo}..{hi} uV)")
    fdt.setp(bt_path, "max-speed", struct.pack(">I", 3200000))
    fdt.setp(bt_path, "firmware-name", b"crnv21.bin\0crbtfw21.tlv\0")

    out = fdt.packed()
    Path(dst).write_bytes(out)
    print(f"wrote {dst}: {len(out)} bytes")


if __name__ == "__main__":
    main()

