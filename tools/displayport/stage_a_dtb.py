#!/usr/bin/env python3
"""Stage A Device Tree: USB-C port ownership + USB host role, GM1901.

Baseline-preserving by construction: this edits the *exact installed* DTB
(extracted from the running boot image) with libfdt.  No recompilation from
source, no phandle renumbering, no node order change.  Only the Stage A
properties/nodes listed below are added or changed; every other node and
property stays byte-identical.

Stage A deliberately does NOT enable MDSS, DisplayPort, the FSA4480 SBU mux or
a DP alt mode: those belong to Stage B and must not be part of the first
hardware experiment.

Usage: stage_a_dtb.py INPUT_DTB OUTPUT_DTB LIBFDT_SO
"""
import ctypes
import hashlib
import struct
import sys
from pathlib import Path

INPUT_SHA256 = "cca0e95e706f45939e3696840bdde0dbf7dd986f114911b9f2b32efab59fda40"

TYPC = "/soc@0/spmi@c440000/pmic@2/typec@1500"
VBUS = "/soc@0/spmi@c440000/pmic@2/usb-vbus-regulator@1100"
DWC3 = "/soc@0/usb@a6f8800/usb@a600000"
PHY = "/soc@0/phy@88e8000"
LDO2 = "/soc@0/rsc@18200000/pm8150-rpmh-regulators/ldo2"

PDO_SRC = 0x26019096          # PDO_FIXED(5000 mV, 1500 mA, DUAL_ROLE|USB_COMM|DATA_SWAP)
PDO_SNK = 0x2601912c          # PDO_FIXED(5000 mV, 3000 mA, DUAL_ROLE|USB_COMM|DATA_SWAP)
OP_SINK_UW = 15000000         # 15 W
VBUS_MIN_UA = 500000
VBUS_MAX_UA = 3000000


def sha(b):
    return hashlib.sha256(b).hexdigest()


class Fdt:
    def __init__(self, path):
        L = ctypes.CDLL(str(Path(path).resolve()))
        self.L = L
        L.fdt_open_into.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int)
        L.fdt_path_offset.argtypes = (ctypes.c_void_p, ctypes.c_char_p)
        L.fdt_add_subnode_namelen.argtypes = (
            ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_int)
        L.fdt_setprop_namelen.argtypes = (
            ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_int,
            ctypes.c_void_p, ctypes.c_int)
        L.fdt_get_phandle.argtypes = (ctypes.c_void_p, ctypes.c_int)
        L.fdt_get_phandle.restype = ctypes.c_uint32
        L.fdt_find_max_phandle.argtypes = (ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint32))
        L.fdt_getprop.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p,
                                  ctypes.POINTER(ctypes.c_int))
        L.fdt_getprop.restype = ctypes.POINTER(ctypes.c_ubyte)
        L.fdt_pack.argtypes = (ctypes.c_void_p,)

    def open(self, blob, slack=131072):
        self.buf = ctypes.create_string_buffer(blob, len(blob) + slack)
        if self.L.fdt_open_into(blob, self.buf, len(self.buf)) != 0:
            raise RuntimeError("fdt_open_into failed")
        self.blob = blob

    def off(self, path):
        o = self.L.fdt_path_offset(self.buf, path.encode())
        if o < 0:
            raise RuntimeError(f"node missing: {path} ({o})")
        return o

    def add(self, parent_path, name):
        parent = self.off(parent_path)
        o = self.L.fdt_add_subnode_namelen(self.buf, parent, name.encode(), len(name))
        if o < 0:
            raise RuntimeError(f"add_subnode {parent_path}/{name} failed ({o})")
        return o

    def set(self, path, name, raw):
        off = self.off(path)
        n = name.encode()
        value = ctypes.create_string_buffer(raw, max(len(raw), 1))
        if self.L.fdt_setprop_namelen(self.buf, off, n, len(n), value, len(raw)) != 0:
            raise RuntimeError(f"setprop {path}:{name} failed")

    def set_str(self, path, name, value):
        self.set(path, name, value.encode() + b"\0")

    def set_u32(self, path, name, *values):
        self.set(path, name, b"".join(struct.pack(">I", v) for v in values))

    def set_empty(self, path, name):
        self.set(path, name, b"")

    def set_phandle(self, path, ph):
        self.set_u32(path, "phandle", ph)

    def phandle(self, path):
        return self.L.fdt_get_phandle(self.buf, self.off(path))

    def max_phandle(self):
        m = ctypes.c_uint32(0)
        if self.L.fdt_find_max_phandle(self.buf, ctypes.byref(m)) != 0:
            raise RuntimeError("fdt_find_max_phandle failed")
        return m.value

    def get(self, path, name):
        ln = ctypes.c_int(0)
        p = self.L.fdt_getprop(self.buf, self.off(path), name.encode(), ctypes.byref(ln))
        if not p:
            return None
        return bytes(p[:ln.value])

    def packed(self):
        if self.L.fdt_pack(self.buf) != 0:
            raise RuntimeError("fdt_pack failed")
        return self.buf.raw[:struct.unpack_from(">I", self.buf.raw, 4)[0]]


def build(src, dst, lib):
    blob = Path(src).read_bytes()
    if sha(blob) != INPUT_SHA256:
        raise SystemExit(f"input DTB SHA-256 mismatch: {sha(blob)}")

    f = Fdt(lib)
    f.open(blob)

    ldo2 = f.phandle(LDO2)
    if not ldo2:
        raise RuntimeError("ldo2 has no phandle")

    # --- VBUS boost: enable, current window from the binding example -------
    f.set_str(VBUS, "status", "okay")
    f.set_u32(VBUS, "regulator-min-microamp", VBUS_MIN_UA)
    f.set_u32(VBUS, "regulator-max-microamp", VBUS_MAX_UA)

    # --- Type-C port: owned by TCPM, PD PHY rail ---------------------------
    f.set_str(TYPC, "status", "okay")
    f.set_u32(TYPC, "vdd-pdphy-supply", ldo2)

    # --- connector node (required by qcom-pmic-typec by name) --------------
    conn = TYPC + "/connector"
    f.add(TYPC, "connector")
    f.set_str(conn, "compatible", "usb-c-connector")
    f.set_str(conn, "power-role", "dual")
    f.set_str(conn, "data-role", "dual")
    f.set_empty(conn, "self-powered")
    f.set_u32(conn, "source-pdos", PDO_SRC)
    f.set_u32(conn, "sink-pdos", PDO_SNK)
    f.set_u32(conn, "op-sink-microwatt", OP_SINK_UW)

    f.add(conn, "ports")
    f.set_u32(conn + "/ports", "#address-cells", 1)
    f.set_u32(conn + "/ports", "#size-cells", 0)

    ep0 = conn + "/ports/port@0"
    f.add(conn + "/ports", "port@0")
    f.set_u32(ep0, "reg", 0)
    f.add(ep0, "endpoint")
    ep0e = ep0 + "/endpoint"

    ep1 = conn + "/ports/port@1"
    f.add(conn + "/ports", "port@1")
    f.set_u32(ep1, "reg", 1)
    f.add(ep1, "endpoint")
    ep1e = ep1 + "/endpoint"

    # --- graph termination: previously dangling endpoints ------------------
    # The DWC3 HS and QMP PHY port@0 endpoints were dangling (nothing referenced
    # them), so they have no phandle yet.  Allocate one for each, plus one for
    # each new connector endpoint, then wire both directions.
    def ensure_phandle(path):
        ph = f.phandle(path)
        if ph:
            return ph
        ph = f.max_phandle() + 1
        f.set_phandle(path, ph)
        return ph

    dwc_hs_ep = "/soc@0/usb@a6f8800/usb@a600000/ports/port@0/endpoint"
    phy_out_ep = PHY + "/ports/port@0/endpoint"
    ph_dwc = ensure_phandle(dwc_hs_ep)
    ph_phy = ensure_phandle(phy_out_ep)
    ph_ep0 = ensure_phandle(ep0e)
    ph_ep1 = ensure_phandle(ep1e)

    f.set_u32(ep0e, "remote-endpoint", ph_dwc)
    f.set_u32(ep1e, "remote-endpoint", ph_phy)
    f.set_u32(dwc_hs_ep, "remote-endpoint", ph_ep0)
    f.set_u32(phy_out_ep, "remote-endpoint", ph_ep1)

    # --- QMP combo PHY: let TCPM own orientation/mode ----------------------
    f.set_empty(PHY, "orientation-switch")

    # --- DWC3: dual role under the TCPM role switch ------------------------
    f.set_str(DWC3, "dr_mode", "otg")
    f.set_empty(DWC3, "usb-role-switch")

    out = f.packed()

    # --- self-check ---------------------------------------------------------
    g = Fdt(lib)
    g.open(out)
    assert g.get(conn, "compatible").rstrip(b"\0") == b"usb-c-connector"
    assert struct.unpack(">I", g.get(conn, "source-pdos"))[0] == PDO_SRC
    assert struct.unpack(">I", g.get(conn + "/ports/port@0/endpoint", "remote-endpoint"))[0] == ph_dwc
    assert struct.unpack(">I", g.get(conn + "/ports/port@1/endpoint", "remote-endpoint"))[0] == ph_phy
    assert struct.unpack(">I", g.get(dwc_hs_ep, "remote-endpoint"))[0] == ph_ep0
    assert struct.unpack(">I", g.get(phy_out_ep, "remote-endpoint"))[0] == ph_ep1
    assert g.phandle(ep0e) == ph_ep0 and g.phandle(ep1e) == ph_ep1
    assert g.phandle(dwc_hs_ep) == ph_dwc and g.phandle(phy_out_ep) == ph_phy
    assert g.get(DWC3, "dr_mode").rstrip(b"\0") == b"otg"
    assert g.get(VBUS, "status").rstrip(b"\0") == b"okay"
    assert g.get(TYPC, "status").rstrip(b"\0") == b"okay"
    assert g.get(PHY, "orientation-switch") == b""

    Path(dst).write_bytes(out)
    print(f"wrote {dst}: {len(out)} bytes sha256={sha(out)}")
    print(f"phandles: dwc3-hs-ep=0x{ph_dwc:x}, phy-out-ep=0x{ph_phy:x}, "
          f"connector-port0-ep=0x{ph_ep0:x}, connector-port1-ep=0x{ph_ep1:x}")
    print(f"ldo2 phandle=0x{ldo2:x}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit("usage: stage_a_dtb.py INPUT_DTB OUTPUT_DTB LIBFDT_SO")
    build(*sys.argv[1:4])
