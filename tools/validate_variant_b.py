#!/usr/bin/env python3
"""Offline validation of the Variant B discriminator (no boot, no image variant).

Variant B is Control A with exactly one further change: a single same-length
label rename inside the `__symbols__` node of base FDT #4 (the FDT this unit
selects). The overlay's label fixup for that label then cannot resolve.

This script proves, offline and deterministically:
  1. the stock DTB container and FDT #4 are structurally valid;
  2. after the rename the container/FDT are still structurally valid and the
     only byte change is the 4-byte label;
  3. the renamed string is not referenced by any unrelated FDT property
     (property-name reference index over the struct block);
  4. the stock DTBO entry 1 applies successfully to the original FDT #4;
  5. the same overlay fails against the modified FDT #4 at the expected stage,
     with the expected error and the expected missing label;
  6. which DTBO entries reference the label (for the interpretation caveats).

Writes a JSON report and the modified DTB *container* used for the demonstration
(validation artifact only - not a boot image, never booted).

Usage:
  python tools/validate_variant_b.py --json <out.json> [--write-modified <path>]
"""
import argparse
import hashlib
import importlib.util
import json
import os
import struct
import sys

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
HERE = os.path.dirname(os.path.abspath(__file__))


def sha(b):
    return hashlib.sha256(b).hexdigest()


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


def load_sim():
    spec = importlib.util.spec_from_file_location("fdt_overlay_sim",
                                                  os.path.join(HERE, "fdt_overlay_sim.py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def fdt_offsets(container):
    """[(offset, totalsize)] for every concatenated FDT; asserts full coverage."""
    out, pos = [], 0
    while pos + 40 <= len(container) and container[pos:pos + 4] == FDT_MAGIC:
        t = be32(container, pos + 4)
        if t < 40 or pos + t > len(container):
            raise SystemExit("FDT at %d has invalid totalsize %d" % (pos, t))
        out.append((pos, t))
        pos += t
    return out, pos


def walk_struct(blob):
    """Return (props, node_names): every FDT_PROP with its nameoff, and all inline node names."""
    o_struct = be32(blob, 8)
    size_struct = be32(blob, 36)
    pos, end = o_struct, o_struct + size_struct
    stack, props, node_names = [], [], []
    while pos + 4 <= end:
        tok = be32(blob, pos)
        pos += 4
        if tok == 1:                                  # FDT_BEGIN_NODE
            e = blob.find(b"\x00", pos)
            name = blob[pos:e].decode("utf-8", "replace")
            pos = (e + 4) & ~3
            stack.append(name)
            node_names.append(name)
        elif tok == 2:                                # FDT_END_NODE
            stack.pop()
        elif tok == 3:                                # FDT_PROP
            ln, nameoff = be32(blob, pos), be32(blob, pos + 4)
            pos += 8
            path = "/" + "/".join(stack[1:]) if len(stack) > 1 else "/"
            props.append({"path": path, "nameoff": nameoff})
            pos = (pos + ln + 3) & ~3
        elif tok == 9:                                # FDT_END
            break
    return props, node_names


def prop_name_refs(blob, target_nameoff, strings):
    """Properties whose name reference equals target_nameoff (relative to strings block)."""
    props, _ = walk_struct(blob)
    out = []
    for p in props:
        if p["nameoff"] == target_nameoff:
            e = strings.find(b"\x00", p["nameoff"])
            nm = strings[p["nameoff"]:e].decode("utf-8", "replace") if e >= 0 else "?"
            out.append({"path": p["path"], "property": nm})
    return out


def node_name_hits(blob, needle):
    """Inline node names equal to `needle` (node names are not strings-block refs)."""
    _, node_names = walk_struct(blob)
    return [n for n in node_names if n == needle]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--boot-image", default="artifacts/device/2026-11-20-slot-b/boot_b.img")
    ap.add_argument("--dtbo", default="artifacts/device/2026-11-20-slot-b/dtbo_b.img")
    ap.add_argument("--dtb-offset", type=int, default=68755456)
    ap.add_argument("--dtb-size", type=int, default=10134168)
    ap.add_argument("--fdt-index", type=int, default=4)
    ap.add_argument("--label", default="CPU0")
    ap.add_argument("--new-label", default="CPUQ")
    ap.add_argument("--json")
    ap.add_argument("--write-modified")
    a = ap.parse_args()

    sim = load_sim()
    boot = open(a.boot_image, "rb").read()
    container = bytearray(boot[a.dtb_offset:a.dtb_offset + a.dtb_size])
    orig_container_sha = sha(bytes(container))

    # ---- 1. structural integrity of the original container -----------------
    offsets, covered = fdt_offsets(container)
    struct_orig = {
        "container_size": len(container), "fdt_count": len(offsets),
        "covered_bytes": covered, "full_coverage": covered == len(container),
        "fdts": [], "all_valid": True,
    }
    for i, (off, total) in enumerate(offsets):
        f = sim.Fdt(bytes(container[off:off + total]))
        struct_orig["fdts"].append({"index": i, "offset": off, "totalsize": total,
                                    "valid": f.valid, "nodes": sum(1 for _ in f.iter_nodes())})
        struct_orig["all_valid"] = struct_orig["all_valid"] and f.valid
    assert len(offsets) == 20 and struct_orig["full_coverage"] and struct_orig["all_valid"], \
        "original DTB container is not structurally sound"

    f4_off, f4_size = offsets[a.fdt_index]
    f4 = bytes(container[f4_off:f4_off + f4_size])
    f4_sha = sha(f4)

    # ---- 2. locate the label string and prove it is a single symbol name ----
    strings_off = be32(f4, 12)
    strings_len = be32(f4, 32)
    strings = f4[strings_off:strings_off + strings_len]
    needle = a.label.encode() + b"\x00"
    n_in_strings = strings.count(needle)
    assert n_in_strings == 1, "label string occurs %d times in strings block" % n_in_strings
    rel = strings.find(needle)
    abs_str_off = strings_off + rel
    assert a.new_label.encode() + b"\x00" not in strings, "new label already present"

    refs = prop_name_refs(f4, rel, strings)
    sim_f4 = sim.Fdt(f4)
    sym = sim_f4.find("/__symbols__")
    assert sym is not None, "no /__symbols__ in FDT #4"
    label_was_in_symbols = a.label in sym.props
    inline_hits = node_name_hits(f4, a.label)

    rename_safety = {
        "label": a.label, "new_label": a.new_label,
        "string_offset_in_fdt": abs_str_off,
        "string_offset_in_container": f4_off + abs_str_off,
        "occurrences_in_strings_block": n_in_strings,
        "properties_using_that_string": len(refs),
        "property_owner_paths": sorted({r["path"] for r in refs}),
        "property_names_using_that_string": sorted({r["property"] for r in refs}),
        "inline_node_names_equal_to_label": inline_hits,
        "label_present_in_base_symbols": label_was_in_symbols,
        "new_label_present_in_strings": False,
        "safe_single_reference": (n_in_strings == 1 and len(refs) == 1
                                  and not inline_hits and label_was_in_symbols),
    }

    # ---- 3. apply the rename and re-validate structure ---------------------
    mod = bytearray(container)
    mod[f4_off + abs_str_off:f4_off + abs_str_off + len(needle)] = a.new_label.encode() + b"\x00"
    mod_container = bytes(mod)
    mod_offsets, mod_covered = fdt_offsets(mod_container)
    struct_mod = {"container_size": len(mod_container), "fdt_count": len(mod_offsets),
                  "covered_bytes": mod_covered,
                  "full_coverage": mod_covered == len(mod_container),
                  "all_valid": True, "totalsizes_unchanged": None}
    for i, (off, total) in enumerate(mod_offsets):
        f = sim.Fdt(mod_container[off:off + total])
        struct_mod["all_valid"] = struct_mod["all_valid"] and f.valid
        if i == a.fdt_index:
            struct_mod["fdt4_valid"] = f.valid
            struct_mod["fdt4_symbols_count"] = len(f.find("/__symbols__").props)
            struct_mod["fdt4_has_old_label"] = a.label in f.find("/__symbols__").props
            struct_mod["fdt4_has_new_label"] = a.new_label in f.find("/__symbols__").props
    struct_mod["totalsizes_unchanged"] = [t for _, t in mod_offsets] == [t for _, t in offsets]

    # exact byte diff of the container
    diffs = []
    i = 0
    while i < len(container):
        if container[i] != mod_container[i]:
            j = i
            while j < len(container) and container[j] != mod_container[j]:
                j += 1
            diffs.append({"offset": i, "length": j - i,
                          "original_hex": bytes(container[i:j]).hex(),
                          "modified_hex": mod_container[i:j].hex()})
            i = j
        else:
            i += 1

    f4_mod = bytes(mod_container[f4_off:f4_off + f4_size])

    # ---- 4. overlay application: original --------------------------------
    entry = sim.dtbo_entry_blob(a.dtbo, 1)
    orig_apply = sim.apply_overlay(f4, entry["blob"])

    # ---- 5. overlay application: modified --------------------------------
    # pre-analysis: which labels would fail to resolve
    base_mod = sim.Fdt(f4_mod)
    sym_mod = base_mod.find("/__symbols__")
    ov = sim.Fdt(entry["blob"])
    fx = ov.find("/__fixups__")
    missing = sorted(l for l in fx.props if base_mod.getprop(sym_mod, l) is None)
    resolvable = len(fx.props) - len(missing)
    mod_apply = sim.apply_overlay(f4_mod, entry["blob"])

    # ---- 6. which DTBO entries use this label ---------------------------
    entry_usage = []
    for idx in range(10):
        try:
            e = sim.dtbo_entry_blob(a.dtbo, idx)
            o = sim.Fdt(e["blob"])
            f = o.find("/__fixups__")
            used = f is not None and a.label in f.props
            entry_usage.append({"index": idx, "uses_label": bool(used),
                                "size": e["size"]})
        except Exception as exc:                     # pragma: no cover
            entry_usage.append({"index": idx, "error": str(exc)})

    report = {
        "purpose": "offline validation of Variant B symbol-rename discriminator",
        "artifacts": {"boot_image": a.boot_image, "boot_image_sha256": sha(boot),
                      "dtbo": a.dtbo, "dtb_offset": a.dtb_offset,
                      "dtb_size": a.dtb_size,
                      "original_container_sha256": orig_container_sha,
                      "modified_container_sha256": sha(mod_container),
                      "original_fdt4_sha256": f4_sha,
                      "modified_fdt4_sha256": sha(f4_mod),
                      "selected_fdt_index": a.fdt_index,
                      "selected_fdt_offset_in_container": f4_off},
        "structure_original": struct_orig,
        "structure_modified": struct_mod,
        "rename_safety": rename_safety,
        "container_byte_diffs": diffs,
        "overlay_original": orig_apply,
        "overlay_modified": {
            "labels_total": len(fx.props),
            "labels_resolvable_before_apply": resolvable,
            "missing_labels": missing,
            "strict_apply": mod_apply,
        },
        "dtbo_entries_referencing_label": entry_usage,
        "conclusions": {
            "stock_overlay_applies_to_original": bool(orig_apply.get("success")),
            "modified_dtb_is_structurally_valid": bool(struct_mod.get("all_valid")
                                                       and struct_mod.get("totalsizes_unchanged")),
            "rename_is_single_reference": bool(rename_safety["safe_single_reference"]),
            "modified_overlay_fails_at_expected_stage":
                (not mod_apply.get("success")) and mod_apply.get("error_code") == 1,
            "failure_is_caused_by_missing_label": (a.label in missing),
        },
    }
    report["conclusions"]["all_conclusions_met"] = all(report["conclusions"].values())

    print("=" * 78)
    print("Variant B offline validation")
    print("=" * 78)
    print("original container sha256 %s" % orig_container_sha)
    print("modified container sha256 %s" % sha(mod_container))
    print("  byte diffs vs original:  %d run(s) %s" % (len(diffs), diffs))
    print("rename safety:            %s" % json.dumps(rename_safety))
    print("structure modified:       fdt_count=%s totalsizes_unchanged=%s all_valid=%s "
          "fdt4_symbols=%s new_label_present=%s" %
          (struct_mod["fdt_count"], struct_mod["totalsizes_unchanged"],
           struct_mod["all_valid"], struct_mod.get("fdt4_symbols_count"),
           struct_mod.get("fdt4_has_new_label")))
    print("-" * 78)
    print("overlay on ORIGINAL:      success=%s labels=%s/%s entries=%s/%s fragments=%s/%s "
          "nodes %s->%s" %
          (orig_apply.get("success"), orig_apply.get("fixups", {}).get("labels_resolved"),
           orig_apply.get("fixups", {}).get("labels_total"),
           orig_apply.get("fixups", {}).get("entries_patched"),
           orig_apply.get("fixups", {}).get("entries_total"),
           orig_apply.get("merge", {}).get("fragments_applied"),
           orig_apply.get("merge", {}).get("fragments"),
           orig_apply.get("merge", {}).get("nodes_before"),
           orig_apply.get("merge", {}).get("nodes_after")))
    print("overlay on MODIFIED:      success=%s stage=%s code=%s" %
          (mod_apply.get("success"), mod_apply.get("stage"), mod_apply.get("error_code")))
    print("  error:                  %s" % mod_apply.get("error"))
    print("  labels missing:         %s (resolvable %d/%d)" %
          (missing, resolvable, len(fx.props)))
    print("  entries referencing %s: %s" %
          (a.label, [e["index"] for e in entry_usage if e.get("uses_label")]))
    print("-" * 78)
    print("RESULT: %s" % ("PASS" if report["conclusions"]["all_conclusions_met"] else "FAIL"))
    print("  %s" % json.dumps(report["conclusions"]))

    if a.write_modified:
        os.makedirs(os.path.dirname(os.path.abspath(a.write_modified)), exist_ok=True)
        with open(a.write_modified, "wb") as w:
            w.write(mod_container)
        print("modified DTB container (validation artifact, NOT a boot image) -> %s"
              % a.write_modified)
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(report, w, indent=2)
        print("json -> %s" % a.json)
    sys.exit(0 if report["conclusions"]["all_conclusions_met"] else 1)


if __name__ == "__main__":
    main()
