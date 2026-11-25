#!/usr/bin/env python3
"""Complete semantic FDT comparison for the GM1901 DisplayPort work.

Produces a deterministic Markdown report of every node and property difference
between the preserved production DTB, the installed Stage A DTB and each offline
candidate, with phandles resolved to node paths. Also proves that the UFS
`limit-hs-gear` and Bluetooth fixes are preserved byte-for-byte.

Usage: fdt_semantic_compare.py OUT_MD
"""
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
from fdt_overlay_sim import Fdt  # noqa: E402

EV = ROOT / "artifacts" / "displayport" / "20261121-1640"
DTBS = {
    "production": EV / "installed" / "bt-fix1.dtb",
    "stageA_installed": EV / "candidate-stage-a" / "stageA.dtb",
    "candidate_B1_typec": EV / "candidate-stage-b" / "stageB1-typec-only.dtb",
    "candidate_B2_display": EV / "candidate-stage-b" / "stageB2-display-only.dtb",
    "candidate_Bfull": EV / "candidate-stage-b" / "stageB.dtb",
}
# phandle-bearing properties: compare resolved targets, not raw numbers
REF_PROPS = {
    "clocks", "assigned-clocks", "assigned-clock-parents", "resets", "phys",
    "power-domains", "iommus", "dmas", "io-channels", "operating-points-v2",
    "required-opps", "remote-endpoint", "interrupt-parent", "pinctrl-0",
    "pinctrl-1", "interconnects", "msi-parent", "pwms", "mboxes",
    "qcom,smem", "memory-region", "nvmem",
}
IGNORE_RAW = {"phandle", "linux,phandle"}
UFS = "/soc@0/ufshc@1d84000"
BT_UART = "/soc@0/geniqup@cc0000/serial@c8c000"


def sha(path):
    import hashlib
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def load(path):
    blob = Path(path).read_bytes()
    f = Fdt(blob)
    nodes = {}
    for n in f.iter_nodes():
        nodes[n.path()] = {k: f.getprop(n, k) for k in n.props}
    ph = {}
    for p, props in nodes.items():
        v = props.get("phandle")
        if v and len(v) == 4:
            ph[struct.unpack(">I", v)[0]] = p
    return {"nodes": nodes, "ph": ph, "bytes": len(blob), "sha256": sha(path)}


def is_ref(name):
    return name in REF_PROPS or name.endswith("-supply") or name.endswith("-supplies")


def fmt(pr, name, ph):
    v = pr.get(name)
    if v is None:
        return None
    if is_ref(name):
        if v and len(v) % 4 == 0:
            return tuple("phandle:0x%x->%s" % (c, ph.get(c, "<unresolved>"))
                         for c in struct.unpack(">%dI" % (len(v) // 4), v))
        return v.hex()
    s = v.rstrip(b"\x00")
    try:
        text = s.decode("utf-8")
        if text and all(32 <= ord(c) < 127 for c in text):
            return repr(text)
    except UnicodeDecodeError:
        pass
    if v and len(v) % 4 == 0:
        return repr(struct.unpack(">%dI" % (len(v) // 4), v))
    return "hex:" + v.hex()


def diff(a, b):
    na, nb = a["nodes"], b["nodes"]
    added = sorted(set(nb) - set(na))
    removed = sorted(set(na) - set(nb))
    changed = []
    for path in sorted(set(na) & set(nb)):
        for k in sorted(set(na[path]) | set(nb[path])):
            if k in IGNORE_RAW:
                continue
            av = fmt(na[path], k, a["ph"])
            bv = fmt(nb[path], k, b["ph"])
            if av != bv:
                changed.append((path, k, av, bv))
    return added, removed, changed


def section(title, a, b, notes=()):
    if isinstance(notes, str):
        notes = (notes,)
    out = [f"## {title}", ""]
    out.append(f"* left: `{a['sha256']}` ({a['bytes']} B)")
    out.append(f"* right: `{b['sha256']}` ({b['bytes']} B)")
    out.append("")
    for n in notes:
        out.append(n)
        out.append("")
    added, removed, changed = diff(a, b)
    out.append(f"### Added nodes ({len(added)})")
    out.append("")
    for p in added:
        out.append(f"* `{p}`")
        for k, v in sorted(b["nodes"][p].items()):
            out.append(f"  * `{k}` = {fmt(b['nodes'][p], k, b['ph'])}")
    out.append("")
    out.append(f"### Removed nodes ({len(removed)})")
    out.append("")
    out.extend([f"* `{p}`" for p in removed] or ["* none"])
    out.append("")
    out.append(f"### Changed properties ({len(changed)})")
    out.append("")
    if not changed:
        out.append("* none")
    for path, k, av, bv in changed:
        out.append(f"* `{path}`")
        out.append(f"  * `{k}`: {av} -> {bv}")
    out.append("")
    return out


def preservation(loaded):
    out = ["## Preservation checks (production fixes)", ""]
    prod = loaded["production"]["nodes"]
    ufs = prod[UFS]
    for name, d in loaded.items():
        same = d["nodes"].get(UFS) == ufs
        bt_same = (d["nodes"].get(BT_UART) == prod[BT_UART]
                   and d["nodes"].get(BT_UART + "/bluetooth") == prod[BT_UART + "/bluetooth"])
        gear = d["nodes"][UFS].get("limit-hs-gear")
        gear_v = struct.unpack(">I", gear)[0] if gear else None
        out.append(f"* **{name}**: UFS node identical to production = {same}; "
                   f"UFS `limit-hs-gear` = {gear_v}; Bluetooth nodes identical = {bt_same}")
    out.append("")
    return out


def main(out_md):
    loaded = {k: load(p) for k, p in DTBS.items()}
    md = ["# GM1901 DisplayPort — complete semantic FDT comparison", ""]
    md.append("Generated offline from the exact DTB files in "
              "`artifacts/displayport/20261121-1640/`. Every node and property "
              "difference is listed; phandle-bearing properties are compared by "
              "resolved target, not raw number.")
    md.append("")
    md.append("| DTB | file | size | SHA-256 |")
    md.append("|---|---|---|---|")
    for name, path in DTBS.items():
        d = loaded[name]
        md.append(f"| {name} | `{path.name}` | {d['bytes']} B | `{d['sha256']}` |")
    md.append("")
    md.extend(preservation(loaded))
    md.extend(section(
        "Production DTB -> installed Stage A DTB",
        loaded["production"], loaded["stageA_installed"],
        notes=("The installed running DTB is Stage A. It is derived from the "
               "production DTB by libfdt editing, so no phandle is renumbered.")))
    md.extend(section(
        "Installed Stage A -> candidate B1 (Type-C isolation, offline only)",
        loaded["stageA_installed"], loaded["candidate_B1_typec"],
        notes=("Adds only the Type-C side: i2c4/QUP0, FSA4480, connector port@2 "
               "SBU link and the connector-side DP alt-mode node. MDSS/DP are "
               "not touched (still disabled).")))
    md.extend(section(
        "Installed Stage A -> candidate B2 (display isolation, offline only)",
        loaded["stageA_installed"], loaded["candidate_B2_display"],
        notes=("Adds only MDSS/DP enablement and 2-lane DP; no Type-C change.")))
    md.extend(section(
        "Installed Stage A -> candidate B-full (offline only, FAILED on hardware)",
        loaded["stageA_installed"], loaded["candidate_Bfull"],
        notes=("The all-in-one candidate that hung the device on 2026-11-21 "
               "20:02-20:20 local. Not for reuse without new evidence.")))
    Path(out_md).write_text("\n".join(md) + "\n", encoding="utf-8")
    print(f"wrote {out_md} ({len(md)} lines)")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: fdt_semantic_compare.py OUT_MD")
    main(sys.argv[1])
