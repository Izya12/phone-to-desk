#!/usr/bin/env python3
"""Recover the board's real WCN3990 Bluetooth wiring from the stock artifacts.

The vendor kernel describes Bluetooth in the stock DTBO overlay as
`bt_wcn3990` with phandle placeholders that only resolve when the overlay is
merged onto the base DTB. This tool reproduces that merge offline and prints the
resulting node together with the parent bus node, the resolved regulator
supplies (with their voltage constraints) and the parent's clocks and pinctrl.

Usage:
  stock_bt_wiring.py BOOT_IMG DTBO_IMG [--dtb-dtsi 18857] [--overlay-index 1]
"""

import argparse
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fdt_overlay_sim import (Fdt, adjust_local_phandles, update_local_references,
                             fixup_phandles, overlay_merge, dtbo_entry_blob)

FDT_MAGIC = b"\xd0\x0d\xfe\xed"


def valid_fdt_header(blob, idx):
    if idx + 40 > len(blob):
        return None
    total, off_struct, off_strings = struct.unpack_from(">3I", blob, idx + 4)
    version = struct.unpack_from(">I", blob, idx + 20)[0]
    size_strings, size_struct = struct.unpack_from(">2I", blob, idx + 32)
    if version not in (16, 17) or not (0x100 <= total <= 0x800000):
        return None
    if idx + total > len(blob):
        return None
    if off_struct + size_struct > total or off_strings + size_strings > total:
        return None
    return total


def walk(dtb):
    off_struct, off_strings = struct.unpack_from(">2I", dtb, 8)
    size_strings, size_struct = struct.unpack_from(">2I", dtb, 32)
    struct_blk = dtb[off_struct:off_struct + size_struct]
    strings = dtb[off_strings:off_strings + size_strings]

    def name_at(off):
        return strings[off:strings.find(b"\x00", off)]

    tree, stack, pos = {}, [], 0
    while pos + 4 <= len(struct_blk):
        (tok,) = struct.unpack_from(">I", struct_blk, pos)
        pos += 4
        if tok == 0x1:
            end = struct_blk.find(b"\x00", pos)
            stack.append(struct_blk[pos:end])
            tree[b"/" + b"/".join([p for p in stack if p])] = {}
            pos = (end + 4) & ~3
        elif tok == 0x2:
            if stack:
                stack.pop()
        elif tok == 0x3:
            length, nameoff = struct.unpack_from(">II", struct_blk, pos)
            pos += 8
            value = struct_blk[pos:pos + length]
            pos = (pos + length + 3) & ~3
            tree.setdefault(b"/" + b"/".join([p for p in stack if p]), {})[
                name_at(nameoff)] = value
        elif tok == 0x4:
            continue
        elif tok == 0x9:
            break
    return tree


def text(raw):
    if not raw:
        return ""
    if all(32 <= b < 127 or b == 0 for b in raw):
        return raw.rstrip(b"\x00").decode("ascii", "replace")
    if len(raw) % 4 == 0:
        return " ".join(f"0x{w:08x}" for w in struct.unpack(f">{len(raw)//4}I", raw))
    return raw.hex()


def cells(raw):
    if len(raw) % 4:
        return []
    return list(struct.unpack(f">{len(raw)//4}I", raw))


def split_base_dtbs(blob):
    out, pos = [], 0
    while True:
        idx = blob.find(FDT_MAGIC, pos)
        if idx < 0:
            return out
        pos = idx + 4
        total = valid_fdt_header(blob, idx)
        if not total:
            continue
        out.append(blob[idx:idx + total])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("boot_img")
    ap.add_argument("dtbo_img")
    ap.add_argument("--dtb-dtsi", type=int, default=18857)
    ap.add_argument("--msm-id", type=lambda s: int(s, 0), default=339)
    ap.add_argument("--overlay-index", type=int, default=None)
    ap.add_argument("--merged-out", default=None)
    args = ap.parse_args()

    boot = Path(args.boot_img).read_bytes()
    dtbs = split_base_dtbs(boot)
    print(f"base DTBs found in {args.boot_img}: {len(dtbs)}")

    chosen, chosen_i, chosen_msm = None, None, 0
    for i, blob in enumerate(dtbs):
        tree = walk(blob)
        root = tree.get(b"/", {})
        dtsi = cells(root.get(b"oplus,dtsi_no", b""))
        msm = cells(root.get(b"qcom,msm-id", b""))
        pcb = cells(root.get(b"oplus,pcb_range", b""))
        model = text(root.get(b"model", b""))
        mark = ""
        if dtsi and dtsi[0] == args.dtb_dtsi and msm and msm[0] == args.msm_id:
            mark = "   <== candidate"
            is_v2 = len(msm) > 1 and msm[1] == 0x20000
            if chosen is None or (is_v2 and chosen_msm != 0x20000):
                chosen, chosen_i = blob, i
                chosen_msm = msm[1] if len(msm) > 1 else 0
        print(f"  [{i:2}] dtsi={dtsi} msm-id={[hex(v) for v in msm]} pcb={pcb} "
              f"model={model!r}{mark}")
    if chosen is None:
        raise SystemExit("no base DTB matched the requested dtsi/msm-id")

    data = Path(args.dtbo_img).read_bytes()
    entry_size = struct.unpack_from(">I", data, 12)[0]
    count = struct.unpack_from(">I", data, 16)[0]
    entries_off = struct.unpack_from(">I", data, 20)[0]
    print(f"\noverlay entries in {args.dtbo_img}: {count}")
    overlay_index = args.overlay_index
    for i in range(count):
        off = entries_off + i * entry_size
        size, dt_off = struct.unpack_from(">II", data, off)
        blob = data[dt_off:dt_off + size]
        try:
            tree = walk(blob)
            root = tree.get(b"/", {})
            dtsi = cells(root.get(b"oplus,dtsi_no", b""))
            pcb = cells(root.get(b"oplus,pcb_range", b""))
            model = text(root.get(b"model", b""))
            print(f"  [{i:2}] size={size} dtsi={dtsi} pcb={pcb} model={model!r}")
            if overlay_index is None and dtsi and dtsi[0] == args.dtb_dtsi:
                overlay_index = i
        except Exception as exc:                      # noqa: BLE001
            print(f"  [{i:2}] size={size} parse error: {exc}")
    if overlay_index is None:
        overlay_index = 1
    print(f"\nmerging base DTB #{chosen_i} with overlay entry #{overlay_index}")

    entry = dtbo_entry_blob(args.dtbo_img, overlay_index)
    base = Fdt(chosen)
    ov = Fdt(entry["blob"])
    delta = base.max_phandle()
    adjust_local_phandles(ov, delta)
    update_local_references(ov, delta)
    fixups = fixup_phandles(base, ov)
    stats, targets, root_dict = overlay_merge(base, ov)
    print(f"merge: {stats}  fixups={fixups}")
    ser = [t for t in targets if b"serial" in t["target"].encode()
           or b"uart" in t["target"].encode() or b"geniqup" in t["target"].encode()]
    print(f"fragments targeting UART-like nodes: {len(ser)}")
    for t in ser[:8]:
        print(f"   {t['fragment']} -> {t['target']}")

    tree = {}

    def collect(node, prefix=b""):
        path = prefix + b"/" + node["name"].encode() if prefix else b"/" + node["name"].encode()
        if not prefix and not node["name"]:
            path = b"/"
        tree[path] = {k.encode() if isinstance(k, str) else k:
                      v if isinstance(v, (bytes, bytearray)) else bytes(v)
                      for k, v in node.get("props", {}).items()}
        for child in node.get("children", []):
            collect(child, b"" if path == b"/" else path)

    collect(root_dict)
    by_phandle = {}
    for path, props in tree.items():
        ph = props.get(b"phandle") or props.get(b"linux,phandle")
        if ph:
            by_phandle[cells(ph)[0]] = path

    # locate bluetooth nodes
    hits = [p for p, props in tree.items()
            if b"wcn3990" in props.get(b"compatible", b"") or b"bluetooth" in p]
    for path in sorted(hits):
        props = tree[path]
        parent_path = path.rsplit(b"/", 1)[0] or b"/"
        print(f"\n=== BT node: {path.decode('utf-8', 'replace')}")
        for prop, value in props.items():
            name = prop.decode("utf-8", "replace")
            print(f"    {name} = {text(value)}")
            if name.endswith("-supply"):
                ids = cells(value)
                if ids and ids[0] in by_phandle:
                    reg = by_phandle[ids[0]]
                    rprops = tree.get(reg, {})
                    nname = text(rprops.get(b"regulator-name", b""))
                    print(f"        -> {reg.decode('utf-8', 'replace')} "
                          f"name={nname!r} "
                          f"min={cells(rprops.get(b'regulator-min-microvolt', b''))} "
                          f"max={cells(rprops.get(b'regulator-max-microvolt', b''))}")
        parent = tree.get(parent_path, {})
        print(f"    parent {parent_path.decode('utf-8', 'replace')}:")
        for key in (b"compatible", b"status", b"reg", b"clock-names", b"clocks",
                    b"pinctrl-names", b"pinctrl-0", b"qcom,bt-reset-gpio",
                    b"interrupts", b"qcom,qup-id"):
            if key in parent:
                print(f"      {key.decode()} = {text(parent[key])}")

    # UART candidates that the overlay actually touches
    for uart in (b"/soc/qcom,qup_uart@0xa90000", b"/soc/qcom,qup_uart@0xc8c000",
                 b"/soc/qcom,qup_uart@0xa84000"):
        node = tree.get(uart)
        print(f"\n=== UART probe: {uart.decode('utf-8', 'replace')}"
              f" {'(present)' if node else '(absent)'}")
        if not node:
            continue
        for key in (b"compatible", b"status", b"reg", b"interrupts",
                    b"pinctrl-names", b"pinctrl-0", b"pinctrl-1",
                    b"clock-names", b"clocks", b"power-domains", b"iommus"):
            if key in node:
                value = node[key]
                extra = ""
                if key in (b"pinctrl-0", b"pinctrl-1"):
                    ids = cells(value)
                    names = []
                    for pid in ids:
                        target = by_phandle.get(pid)
                        names.append(target.decode("utf-8", "replace")
                                     if target else f"<{pid:#x}>")
                    extra = "  -> " + ", ".join(names)
                print(f"    {key.decode()} = {text(value)}{extra}")
        children = [p for p in tree if p.startswith(uart + b"/")]
        print(f"    children: {[c.decode('utf-8', 'replace') for c in children]}")

    # pinctrl groups for the BT serial engine, straight from the stock tree
    print("\n=== pinctrl groups mentioning se13 / se12 ===")
    for path, props in sorted(tree.items()):
        if b"pinctrl@" in path and (b"se13" in path or b"se12" in path):
            print(f"  {path.decode('utf-8', 'replace')}")
            for key, value in props.items():
                print(f"    {key.decode()} = {text(value)}")


if __name__ == "__main__":
    main()
