#!/usr/bin/env python3
"""Print compact facts from inspect_android_images.py JSON output (boot/dtbo)."""
import json
import sys


def cells_str(v):
    if not v:
        return None
    return v.get("cells") if isinstance(v, dict) else v


def root_interesting(rp):
    keys = ["model", "compatible", "qcom,msm-id", "qcom,board-id", "qcom,pmic-id",
            "qcom,msm-name", "oplus,dtsi_no", "oplus,pcb_range", "target", "target-path"]
    out = {}
    for k in keys:
        if k in rp:
            v = rp[k]
            if "cells" in v:
                out[k] = v["cells"]
            else:
                try:
                    out[k] = bytes.fromhex(v.get("hex", "").replace("...", "")).split(b"\x00")[0].decode("utf-8", "replace")
                except Exception:
                    out[k] = v.get("hex")
    return out


def show_boot(path):
    d = json.load(open(path, encoding="utf-8"))
    keep = ["file", "size", "format", "header_version", "kernel_size", "ramdisk_size", "page_size",
            "cmdline", "ramdisk_compression", "ramdisk_entry_count", "ramdisk_extracted_files",
            "kernel_magic", "recovery_dtbo_size", "dtb_size"]
    print("== BOOT ==")
    for k in keep:
        if k in d and d[k] not in (None, "", 0):
            print(f"{k}: {d[k]}")
    for sec in ("v1_plus", "v3"):
        if d.get(sec):
            print(f"{sec}: {json.dumps({k: v for k, v in d[sec].items() if v not in (None, '', 0)})}")
    if d.get("kernel_magic"):
        print("kernel_magic_hex:", d["kernel_magic"])
    rd = d.get("ramdisk_entries_head")
    if rd:
        print("ramdisk_head:", ", ".join(rd[:12]))
    ri = d.get("ramdisk_interesting")
    if ri:
        print("ramdisk_interesting:", ", ".join(ri[:25]))
    dtb = d.get("dtb_fdt")
    if dtb and "root_props" in dtb:
        print("boot appended dtb: totalsize=%s node_root_children=%s" % (dtb.get("totalsize"), dtb.get("node_count")))
        print("boot dtb ids:", json.dumps(root_interesting(dtb["root_props"])))
        print("boot dtb top nodes:", ", ".join(dtb.get("node_names_head", [])[:20]))
    rdt = d.get("recovery_dtbo_parsed")
    if rdt:
        print("recovery_dtbo entries:", json.dumps(rdt.get("entries", [])[:12]))


def show_dtbo(path):
    d = json.load(open(path, encoding="utf-8"))
    print("== DTBO ==")
    for k in ("file", "size", "total_size", "dt_entry_size", "dt_entry_count", "page_size", "version"):
        if k in d:
            print(f"{k}: {d[k]}")
    for e in d.get("entries", []):
        fdt = e.get("fdt", {})
        rp = fdt.get("root_props", {})
        print("entry %d: dt_size=%d id=%d rev=%d" % (e["index"], e["dt_size"], e["id"], e["rev"]))
        print("   ids:", json.dumps(root_interesting(rp)))
        print("   model:", e.get("model"))
        print("   root_children:", fdt.get("node_count"), "top:", ", ".join(fdt.get("node_names_head", [])[:12]))


if __name__ == "__main__":
    if sys.argv[1] == "boot":
        show_boot(sys.argv[2])
    else:
        show_dtbo(sys.argv[2])
