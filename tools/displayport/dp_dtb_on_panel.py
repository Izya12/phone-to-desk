#!/usr/bin/env python3
"""DisplayPort Device Tree on top of the WORKING internal-panel DTB (GM1901).

Baseline-preserving by construction: edits the panel DTB (SHA-256 cddb43da…,
i.e. the DTB that currently boots the working internal AMOLED) with libfdt.
No recompilation from source, no phandle renumbering, no node reordering.

Two staged variants (same script as the historic Stage B builder, retargeted):
  * components=display  -> DP-1: enable mdss_dp + 2-lane DP only
    (no i2c4 / FSA4480 / alt-mode), used to prove the DP controller/DPU probes
    on the already-working display stack without touching I2C4;
  * components=typec,display -> DP-2: full set
      - FSA4480 SBU mux on i2c4 @0x42 with the stock GPIO100 enable pin state
      - connector port@2 -> FSA4480 SBU endpoint (graph link)
      - connector altmodes/displayport: svid 0xff01, vdo 0x00001c46
      - mdss_dp enabled, 2-lane DP (data-lanes = <0 1>)

Usage: dp_dtb_on_panel.py PANEL_DTB OUTPUT_DTB LIBFDT_SO [typec,display]
"""
import ctypes
import hashlib
import struct
import sys
from pathlib import Path

INPUT_SHA256 = "cddb43da69b446a4f7469efaca7674f8bcbbccb6f43ec16a26c765ad9e1aeba1"

TLMM = "/soc@0/pinctrl@3100000"
QUP0 = "/soc@0/geniqup@8c0000"
I2C4 = QUP0 + "/i2c@890000"
CONN = "/soc@0/spmi@c440000/pmic@2/typec@1500/connector"
PORTS = CONN + "/ports"
MDSS = "/soc@0/display-subsystem@ae00000"
DP = MDSS + "/displayport-controller@ae90000"
DP_OUT_EP = DP + "/ports/port@1/endpoint"

FSA_NAME = "typec-mux@42"
FSA = I2C4 + "/" + FSA_NAME
FSA_EP = FSA + "/port/endpoint"
SBU_PORT = PORTS + "/port@2"
SBU_EP = SBU_PORT + "/endpoint"
PIN_STATE = TLMM + "/fsa-usbc-ana-en"

SVID_FF01 = struct.pack(">H", 0xFF01)   # /bits/ 16 <0xff01>
VDO_DP = struct.pack(">I", 0x00001C46)  # DFP_D pin assignments C/D/E + receptacle + signalling
DATA_LANES = (0, 1)


def sha(b):
    return hashlib.sha256(b).hexdigest()


class Fdt:
    def __init__(self, lib):
        L = ctypes.CDLL(str(Path(lib).resolve()))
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
        L.fdt_delprop.argtypes = (ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p)
        L.fdt_pack.argtypes = (ctypes.c_void_p,)

    def open(self, blob, slack=196608):
        self.buf = ctypes.create_string_buffer(blob, len(blob) + slack)
        if self.L.fdt_open_into(blob, self.buf, len(self.buf)) != 0:
            raise RuntimeError("fdt_open_into failed")

    def off(self, path):
        o = self.L.fdt_path_offset(self.buf, path.encode())
        if o < 0:
            raise RuntimeError(f"node missing: {path} ({o})")
        return o

    def add(self, parent, name):
        o = self.L.fdt_add_subnode_namelen(self.buf, self.off(parent), name.encode(), len(name))
        if o < 0:
            raise RuntimeError(f"add_subnode {parent}/{name} failed ({o})")
        return o

    def set(self, path, name, raw):
        n = name.encode()
        value = ctypes.create_string_buffer(raw, max(len(raw), 1))
        if self.L.fdt_setprop_namelen(self.buf, self.off(path), n, len(n), value, len(raw)) != 0:
            raise RuntimeError(f"setprop {path}:{name} failed")

    def set_str(self, path, name, v):
        self.set(path, name, v.encode() + b"\0")

    def set_u32(self, path, name, *vals):
        self.set(path, name, b"".join(struct.pack(">I", v) for v in vals))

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

    def ensure_phandle(self, path):
        ph = self.phandle(path)
        if ph:
            return ph
        ph = self.max_phandle() + 1
        self.set_phandle(path, ph)
        return ph

    def packed(self):
        if self.L.fdt_pack(self.buf) != 0:
            raise RuntimeError("fdt_pack failed")
        return self.buf.raw[:struct.unpack_from(">I", self.buf.raw, 4)[0]]


def build(src, dst, lib, components=("typec", "display")):
    components = set(components)
    if not components or not components <= {"typec", "display", "ramoops"}:
        raise SystemExit(f"invalid components: {sorted(components)}")
    blob = Path(src).read_bytes()
    if sha(blob) != INPUT_SHA256:
        raise SystemExit(f"input DTB SHA-256 mismatch (expected panel DTB): {sha(blob)}")

    f = Fdt(lib)
    f.open(blob)

    if "typec" in components:
        add_typec(f, lib)
    if "display" in components:
        add_display(f)
    if "ramoops" in components:
        add_ramoops(f)

    out = f.packed()

    # --- self-check -------------------------------------------------------
    g = Fdt(lib)
    g.open(out)
    if "typec" in components:
        assert g.phandle(PIN_STATE) and g.phandle(FSA_EP) and g.phandle(SBU_EP)
    if "ramoops" in components:
        g.off(RAMOOPS)
    Path(dst).write_bytes(out)
    print(f"wrote {dst}: {len(out)} bytes sha256={sha(out)}")
    print(f"components: typec={'typec' in components} display={'display' in components} ramoops={'ramoops' in components}")


def add_typec(f, lib):
    # --- 1. GPIO100 pin state used by the stock FSA4480 enable pin ----------
    f.add(TLMM, "fsa-usbc-ana-en")
    f.set_str(PIN_STATE, "pins", "gpio100")
    f.set_str(PIN_STATE, "function", "gpio")
    f.set_u32(PIN_STATE, "drive-strength", 2)
    f.set_empty(PIN_STATE, "bias-disable")
    f.set_empty(PIN_STATE, "output-low")
    ph_pin = f.ensure_phandle(PIN_STATE)

    # --- 2. QUPv3 wrapper 0 + i2c4 ----------------------------------------
    f.set_str(QUP0, "status", "okay")
    f.set_str(I2C4, "status", "okay")
    f.set_u32(I2C4, "clock-frequency", 100000)

    # --- 3. FSA4480 -------------------------------------------------------
    f.add(I2C4, FSA_NAME)
    f.set_str(FSA, "compatible", "fcs,fsa4480")
    f.set_u32(FSA, "reg", 0x42)
    f.set_str(FSA, "pinctrl-names", "default")
    f.set_u32(FSA, "pinctrl-0", ph_pin)
    f.set_empty(FSA, "mode-switch")
    f.set_empty(FSA, "orientation-switch")
    f.add(FSA, "port")
    f.add(FSA + "/port", "endpoint")
    ph_fsa_ep = f.ensure_phandle(FSA_EP)

    # --- 4. DisplayPort alternate mode on the connector -------------------
    f.add(CONN, "altmodes")
    f.add(CONN + "/altmodes", "displayport")
    f.set(CONN + "/altmodes/displayport", "svid", SVID_FF01)
    f.set(CONN + "/altmodes/displayport", "vdo", VDO_DP)

    # --- 5. connector SBU port@2 <-> FSA4480 -------------------------------
    f.add(PORTS, "port@2")
    f.set_u32(SBU_PORT, "reg", 2)
    f.add(SBU_PORT, "endpoint")
    ph_sbu_ep = f.ensure_phandle(SBU_EP)
    f.set_u32(SBU_EP, "remote-endpoint", ph_fsa_ep)
    f.set_u32(FSA_EP, "remote-endpoint", ph_sbu_ep)

def add_display(f):
    # --- 6. MDSS / DPU / DP controller + 2-lane DP ------------------------
    f.set_str(MDSS, "status", "okay")
    f.set_str(DP, "status", "okay")
    f.set_u32(DP_OUT_EP, "data-lanes", *DATA_LANES)


# Vendor ramoops region (from the stock GM1901 DTBO: ramoops@0xA9800000,
# 4 MiB, record/console/ftrace 0x40000 each, pmsg 0x200000). Not reserved in
# the mainline DTB, so adding it here both reserves it and enables pstore.
RESERVED = "/reserved-memory"
RAMOOPS = RESERVED + "/ramoops@a9800000"
RAMOOPS_ADDR = (0x00, 0xA9800000, 0x00, 0x400000)


def add_ramoops(f):
    f.add(RESERVED, "ramoops@a9800000")
    f.set_str(RAMOOPS, "compatible", "ramoops")
    f.set(RAMOOPS, "reg", b"".join(struct.pack(">I", v) for v in RAMOOPS_ADDR))
    f.set_u32(RAMOOPS, "record-size", 0x40000)
    f.set_u32(RAMOOPS, "console-size", 0x40000)
    f.set_u32(RAMOOPS, "ftrace-size", 0x40000)
    f.set_u32(RAMOOPS, "pmsg-size", 0x200000)
    f.set_u32(RAMOOPS, "ecc-size", 0)


if __name__ == "__main__":
    if len(sys.argv) not in (4, 5):
        raise SystemExit("usage: stage_b_dtb.py INPUT_STAGE_A_DTB OUTPUT_DTB LIBFDT_SO [typec,display]")
    comps = sys.argv[4].split(",") if len(sys.argv) == 5 else ["typec", "display"]
    build(sys.argv[1], sys.argv[2], sys.argv[3], comps)
