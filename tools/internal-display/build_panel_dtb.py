#!/usr/bin/env python3
"""Build the panel-enabled DTB for guacamoleb from the verified Stage A DTB.

Baseline-preserving libfdt edit: input is the installed Stage A DTB
(SHA-256 e23b31e0...), output only adds/enables the internal display nodes:

  * enable MDSS, DPU, DSI0 and DSI0 PHY;
  * bind DSI0 to PM8150L LDO3 (vreg_l3c_1p2) and PHY to PM8150 LDO5;
  * add fixed POC/AVDD regulator on TLMM GPIO130;
  * add the OnePlus 7 panel node (S6E3FC2X01, command mode, 4 lanes) with
    vddio + poc supplies and reset GPIO6, linked to DSI0 output;
  * leave DisplayPort and everything else untouched.

The panel driver (module) matches compatible "oneplus,guacamoleb-panel".
No phandle is renumbered; new phandles are allocated above max_phandle().

Usage: build_panel_dtb.py INPUT_STAGE_A_DTB OUTPUT_DTB LIBFDT_SO
"""
import ctypes
import hashlib
import struct
import sys
from pathlib import Path

INPUT_SHA256 = "e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479"

MDSS = "/soc@0/display-subsystem@ae00000"
DPU = MDSS + "/display-controller@ae01000"
DSI0 = MDSS + "/dsi@ae94000"
DSI0_OUT = DSI0 + "/ports/port@1/endpoint"
PHY0 = MDSS + "/phy@ae94400"
TLMM = "/soc@0/pinctrl@3100000"
LDO14 = "/soc@0/rsc@18200000/pm8150-rpmh-regulators/ldo14"
LDO5 = "/soc@0/rsc@18200000/pm8150-rpmh-regulators/ldo5"
LDO3C = "/soc@0/rsc@18200000/pm8150l-rpmh-regulators/ldo3"

POC_PATH = "/panel-poc-1p8"
TLMM_TE_PATH = TLMM + "/panel-te-default-state"
PANEL_PATH = DSI0 + "/panel@0"
PANEL_PORT = PANEL_PATH + "/port"
PANEL_EP = PANEL_PORT + "/endpoint"

GPIO_ACTIVE_HIGH = 0
GPIO_ACTIVE_LOW = 1


def sha(b):
    return hashlib.sha256(b).hexdigest()


class Fdt:
    def __init__(self, lib):
        L = ctypes.CDLL(str(Path(lib).resolve()))
        self.L = L
        L.fdt_open_into.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int)
        L.fdt_path_offset.argtypes = (ctypes.c_void_p, ctypes.c_char_p)
        L.fdt_add_subnode.argtypes = (
            ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p)
        L.fdt_setprop.argtypes = (
            ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p,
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

    def off(self, path):
        o = self.L.fdt_path_offset(self.buf, path.encode())
        if o < 0:
            raise RuntimeError(f"node missing: {path} ({o})")
        return o

    def add(self, parent_path, name):
        parent = self.off(parent_path)
        o = self.L.fdt_add_subnode(self.buf, parent, name.encode())
        if o < 0:
            raise RuntimeError(f"add_subnode {parent_path}/{name} failed ({o})")
        return o

    def set(self, path, name, raw):
        off = self.off(path)
        n = name.encode()
        value = ctypes.create_string_buffer(raw, max(len(raw), 1))
        if self.L.fdt_setprop(self.buf, off, n, value, len(raw)) != 0:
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

    tlmm_ph = f.phandle(TLMM)
    ldo5_ph = f.phandle(LDO5)
    ldo3c_ph = f.phandle(LDO3C)
    if not ldo5_ph or not ldo3c_ph:
        raise RuntimeError("DSI/PHY regulator phandles missing")

    ph = f.max_phandle()
    ldo14_ph = ph + 1
    poc_ph = ph + 2
    dsi0_out_ph = ph + 3
    panel_ep_ph = ph + 4
    te_ph = ph + 5

    # vddio for the panel: PM8150 LDO14 (1.8 V).
    if f.phandle(LDO14):
        raise RuntimeError("ldo14 unexpectedly already has a phandle")
    f.set_phandle(LDO14, ldo14_ph)

    # Fixed POC/AVDD enable on TLMM GPIO130 (active high, 1.8 V model).
    f.add("/", "panel-poc-1p8")
    f.set_str(POC_PATH, "compatible", "regulator-fixed")
    f.set_str(POC_PATH, "regulator-name", "panel_poc_1p8")
    f.set_u32(POC_PATH, "regulator-min-microvolt", 1800000)
    f.set_u32(POC_PATH, "regulator-max-microvolt", 1800000)
    f.set_u32(POC_PATH, "gpio", tlmm_ph, 130, GPIO_ACTIVE_HIGH)
    f.set_empty(POC_PATH, "enable-active-high")
    f.set_phandle(POC_PATH, poc_ph)

    # TE pin: GPIO8 muxed as mdp_vsync (same pattern as the working 7 Pro port).
    f.add(TLMM, "panel-te-default-state")
    f.set_str(TLMM_TE_PATH, "pins", "gpio8")
    f.set_str(TLMM_TE_PATH, "function", "mdp_vsync")
    f.set_u32(TLMM_TE_PATH, "drive-strength", 2)
    f.set_empty(TLMM_TE_PATH, "bias-pull-down")
    f.set_phandle(TLMM_TE_PATH, te_ph)

    # Enable the display pipeline.
    f.set_str(MDSS, "status", "okay")
    f.set_str(DPU, "status", "okay")
    f.set_str(DSI0, "status", "okay")
    f.set_str(PHY0, "status", "okay")
    f.set_u32(DSI0, "vdda-supply", ldo3c_ph)
    f.set_u32(PHY0, "vdds-supply", ldo5_ph)

    # DSI0 output -> panel.
    f.set_u32(DSI0_OUT, "data-lanes", 0, 1, 2, 3)
    f.set_phandle(DSI0_OUT, dsi0_out_ph)
    f.set_u32(DSI0_OUT, "remote-endpoint", panel_ep_ph)

    # Panel node.
    f.add(DSI0, "panel@0")
    f.set_str(PANEL_PATH, "compatible", "oneplus,guacamoleb-panel")
    f.set_u32(PANEL_PATH, "reg", 0)
    f.set_str(PANEL_PATH, "status", "okay")
    f.set_u32(PANEL_PATH, "vddio-supply", ldo14_ph)
    f.set_u32(PANEL_PATH, "poc-supply", poc_ph)
    f.set_u32(PANEL_PATH, "reset-gpios", tlmm_ph, 6, GPIO_ACTIVE_LOW)
    f.set_str(PANEL_PATH, "pinctrl-names", "default")
    f.set_u32(PANEL_PATH, "pinctrl-0", te_ph)

    f.add(PANEL_PATH, "port")
    f.add(PANEL_PORT, "endpoint")
    f.set_phandle(PANEL_EP, panel_ep_ph)
    f.set_u32(PANEL_EP, "remote-endpoint", dsi0_out_ph)

    out = f.packed()
    Path(dst).write_bytes(out)
    print(f"stage A DTB : {sha(blob)}")
    print(f"panel DTB   : {sha(out)}  ({len(out)} bytes)")
    print(f"new phandles: ldo14=0x{ldo14_ph:x} poc=0x{poc_ph:x} "
          f"dsi0_out=0x{dsi0_out_ph:x} panel_ep=0x{panel_ep_ph:x} te=0x{te_ph:x}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit("usage: build_panel_dtb.py INPUT_DTB OUTPUT_DTB LIBFDT_SO")
    build(sys.argv[1], sys.argv[2], sys.argv[3])


