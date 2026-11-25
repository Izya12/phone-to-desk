#!/usr/bin/env python3
"""Phase 3 pre-installation verifier for the upstream (non-split) pmOS images.

Read-only, stdlib only. Checks, for one pair of artifacts:
  * the Android boot image header, cmdline and section layout;
  * that the kernel blob is exactly <vmlinuz> + <standalone DTB> (append_dtb layout);
  * the appended DTB identity and the ABL selection properties;
  * that patch 0006 markers are present in the built kernel and the pre-patch
    markers are absent (i.e. the SMB5 build was not silently reverted);
  * SHA-256 of every artifact.

Usage:
  python tools/phase3/verify_install_images.py \
      --dir artifacts/pmos/2026-11-20-upstream \
      --json artifacts/pmos/2026-11-20-upstream/reports/verify-install-images.json

Exit code 0 only when every check passes.
"""
import argparse
import gzip
import hashlib
import json
import struct
import sys
from pathlib import Path

FDT_MAGIC = b"\xd0\x0d\xfe\xed"

# Markers introduced by 0006-power-supply-qcom-smbx-smb5-limits-and-aicl.patch.
PATCH_0006_PRESENT = [
    b"charge limits: float=%u uV fast=%u uA input=%u uA",
    b"Can't set current limit higher than %uuA",
    b"float voltage %d uV outside supported range",
    b"fast charge current %d uA outside supported range",
    b"missing match data",
    b"Couldn't suspend USB input during setup",
    b"Couldn't disable charging during setup",
    b"Couldn't set float voltage",
    b"Couldn't set fast charge current",
    b"Generation %s",
]
# Markers of the unpatched driver; all must be gone.
PATCH_0006_ABSENT = [
    b"Can't set current limit higher than 4800000uA",
    b"Couldn't write fast charge current cfg",
]

EXPECTED_MSM_ID = [339, 0x20000]
EXPECTED_BOARD_ID = [0, 0]


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


def fdt_strings(blob):
    """Return (offset_struct, offset_strings) for an FDT blob."""
    return be32(blob, 8), be32(blob, 12)


def fdt_root_props(blob):
    """Minimal FDT root-node property extractor (no libfdt)."""
    if blob[:4] != FDT_MAGIC:
        raise ValueError("not an FDT blob")
    totalsize = be32(blob, 4)
    if totalsize != len(blob):
        raise ValueError(f"FDT totalsize {totalsize} != blob size {len(blob)}")
    off_struct, off_strings = be32(blob, 8), be32(blob, 12)
    size_struct, size_strings = be32(blob, 36), be32(blob, 32)

    def name_at(off):
        end = blob.find(b"\x00", off_strings + off)
        return blob[off_strings + off:end].decode(errors="replace")

    def align4(value):
        return (value + 3) & ~3

    root_props = {}
    pos = off_struct
    depth = 0
    # Walk the structure block; capture props of the first node (root).
    while pos < off_struct + size_struct:
        token = be32(blob, pos)
        pos += 4
        if token == 1:  # FDT_BEGIN_NODE
            depth += 1
            end = blob.find(b"\x00", pos)
            pos = align4(end + 1)
            if depth > 1:
                break  # root-only walk
        elif token == 3:  # FDT_PROP
            length = be32(blob, pos)
            nameoff = be32(blob, pos + 4)
            pos += 8
            value = blob[pos:pos + length]
            pos = align4(pos + length)
            if depth == 1:
                root_props[name_at(nameoff)] = value
        elif token == 2:  # FDT_END_NODE
            depth -= 1
            if depth == 0:
                break
        elif token == 4:  # FDT_NOP
            continue
        elif token == 9:  # FDT_END
            break
        else:
            raise ValueError(f"bad FDT token {token} at {pos}")
    return root_props


def decode_string_list(value):
    return [x.decode(errors="replace") for x in value.split(b"\x00") if x]


def decode_u32_list(value):
    return list(struct.unpack(f">{len(value)//4}I", value))


def parse_ext_superblock(image, part_offset, results, label, expected_uuid, expected_fs):
    """Read the ext* superblock directly at part_offset+1024 (no mount, no root)."""
    sb = image[part_offset + 1024: part_offset + 1024 + 1024]
    if len(sb) < 1024 or struct.unpack_from("<H", sb, 56)[0] != 0xEF53:
        check(False, f"{label} ext superblock magic", "not found", results)
        return None
    log_block = struct.unpack_from("<I", sb, 24)[0]
    block_size = 1024 << log_block
    uuid_raw = sb[104:120]
    uuid = "-".join([uuid_raw[0:4].hex(), uuid_raw[4:6].hex(), uuid_raw[6:8].hex(),
                     uuid_raw[8:10].hex(), uuid_raw[10:16].hex()])
    vol = sb[120:136].split(b"\x00")[0].decode(errors="replace")
    info = {"uuid": uuid, "label": vol, "block_size": block_size}
    check(uuid == expected_uuid, f"{label} UUID matches boot cmdline",
          f"{uuid} == {expected_uuid}", results)
    check(vol == expected_fs[0], f"{label} label is {expected_fs[0]}", vol, results)
    check(block_size == 4096, f"{label} filesystem block size 4096", block_size, results)
    return info


def check(ok, label, detail, results):
    results.append({"check": label, "pass": bool(ok), "detail": detail})
    print(f"[{'PASS' if ok else 'FAIL'}] {label}: {detail}")
    return ok


def find_node_props(blob, node_name):
    """Return the property dict of the first node whose name equals node_name."""
    off_struct, off_strings = be32(blob, 8), be32(blob, 12)
    size_struct = be32(blob, 36)

    def name_at(off):
        end = blob.find(b"\x00", off_strings + off)
        return blob[off_strings + off:end].decode(errors="replace")

    stack = []
    props_by_node = {}
    pos = off_struct
    while pos < off_struct + size_struct:
        token = be32(blob, pos)
        pos += 4
        if token == 1:
            end = blob.find(b"\x00", pos)
            node = blob[pos:end].decode(errors="replace")
            pos = (end + 1 + 3) & ~3
            stack.append(node)
            props_by_node.setdefault(" > ".join(stack), {})
        elif token == 3:
            length = be32(blob, pos)
            nameoff = be32(blob, pos + 4)
            pos += 8
            value = blob[pos:pos + length]
            pos = (pos + length + 3) & ~3
            if stack:
                props_by_node[" > ".join(stack)][name_at(nameoff)] = value
        elif token == 2:
            if stack:
                stack.pop()
        elif token == 9:
            break
    for path, props in props_by_node.items():
        if path.split(" > ")[-1] == node_name:
            return props
    return None


def check_battery_node(dtb, results, report):
    """Verify the simple-battery limits that patch 0006 programs on PM8150B."""
    props = find_node_props(dtb, "battery")
    if props is None:
        check(False, "DTB battery node present", "node not found", results)
        return
    compat = decode_string_list(props.get("compatible", b""))
    fv = decode_u32_list(props.get("constant-charge-voltage-max-microvolt", b""))
    fcc = decode_u32_list(props.get("constant-charge-current-max-microamp", b""))
    report["battery_node"] = {
        "compatible": compat,
        "constant-charge-voltage-max-microvolt": fv,
        "constant-charge-current-max-microamp": fcc,
    }
    check("simple-battery" in compat, "battery node is simple-battery", compat, results)
    check(fv == [4100000], "battery float voltage capped at 4.10 V",
          f"constant-charge-voltage-max-microvolt={fv}", results)
    check(fcc == [1000000], "battery charge current capped at 1.0 A",
          f"constant-charge-current-max-microamp={fcc}", results)


def parse_gpt(image, sector_size, results, report):
    """Parse the GPT of the combined image directly (independent of loop tools)."""
    header = image[sector_size:sector_size + 92]
    if header[:8] != b"EFI PART":
        check(False, "combined image GPT signature", header[:8].hex(), results)
        return None
    entries_lba = struct.unpack_from("<Q", header, 72)[0]
    num_entries = struct.unpack_from("<I", header, 80)[0]
    entry_size = struct.unpack_from("<I", header, 84)[0]
    off = entries_lba * sector_size
    entries = []
    for i in range(num_entries):
        e = image[off + i * entry_size: off + (i + 1) * entry_size]
        if len(e) < 128:
            break
        type_guid = e[0:16]
        if type_guid == b"\x00" * 16:
            continue
        first_lba, last_lba = struct.unpack_from("<QQ", e, 32)
        name = e[56:128].decode("utf-16-le").rstrip("\x00")
        entries.append({
            "index": i + 1,
            "first_lba": first_lba,
            "last_lba": last_lba,
            "start_bytes": first_lba * sector_size,
            "size_bytes": (last_lba - first_lba + 1) * sector_size,
            "name": name,
            "type_guid": type_guid.hex(),
        })
    report["gpt"] = {"sector_size": sector_size, "entries": entries}
    check(len(entries) == 2, "combined image has exactly 2 partitions (initramfs subpartition rule)",
          [(x["index"], x["start_bytes"], x["size_bytes"], x["name"]) for x in entries], results)
    check(entries and entries[0]["start_bytes"] == 2048 * sector_size,
          "boot partition starts at LBA 2048", hex(entries[0]["start_bytes"]) if entries else "", results)
    check(entries and entries[1]["start_bytes"] == 124928 * sector_size,
          "root partition starts at LBA 124928", hex(entries[1]["start_bytes"]) if entries else "", results)
    check(entries and entries[1]["size_bytes"] == 206336 * sector_size,
          "root partition is 206336 sectors", entries[1]["size_bytes"] if len(entries) > 1 else "", results)
    return entries


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default="artifacts/pmos/2026-11-20-upstream")
    ap.add_argument("--json", default=None)
    args = ap.parse_args()

    d = Path(args.dir)
    boot_path = d / "boot.img"
    vmlinuz_path = d / "vmlinuz"
    dtb_path = d / "sm8150-oneplus-guacamoleb.dtb"
    initramfs_path = d / "initramfs"
    image_path = d / "oneplus-guacamoleb.img"
    for p in (boot_path, vmlinuz_path, dtb_path, initramfs_path, image_path):
        if not p.exists():
            print(f"missing artifact: {p}", file=sys.stderr)
            return 2

    results = []
    report = {"artifacts": {}, "boot_image": {}, "appended_dtb": {}, "kernel": {}, "checks": results}

    for p in (boot_path, vmlinuz_path, dtb_path, initramfs_path, image_path):
        report["artifacts"][p.name] = {"size": p.stat().st_size, "sha256": sha256(p)}

    boot = boot_path.read_bytes()
    vmlinuz = vmlinuz_path.read_bytes()
    dtb = dtb_path.read_bytes()

    if boot[:8] != b"ANDROID!":
        print("boot.img magic is not ANDROID!", file=sys.stderr)
        return 2

    kernel_size = struct.unpack_from("<I", boot, 8)[0]
    ramdisk_size = struct.unpack_from("<I", boot, 16)[0]
    second_size = struct.unpack_from("<I", boot, 24)[0]
    tags_addr = struct.unpack_from("<I", boot, 32)[0]
    page_size = struct.unpack_from("<I", boot, 36)[0]
    header_version = struct.unpack_from("<I", boot, 40)[0]
    os_version = struct.unpack_from("<I", boot, 44)[0]
    cmdline = boot[64:64 + 512].split(b"\x00")[0].decode(errors="replace")

    report["boot_image"] = {
        "size": len(boot),
        "sha256": report["artifacts"]["boot.img"]["sha256"],
        "magic": boot[:8].decode(),
        "kernel_size": kernel_size,
        "ramdisk_size": ramdisk_size,
        "second_size": second_size,
        "tags_addr": hex(tags_addr),
        "page_size": page_size,
        "header_version": header_version,
        "os_version": hex(os_version),
        "cmdline": cmdline,
    }

    check(header_version == 0, "boot header version 0",
          f"header_version={header_version} page_size={page_size}", results)
    check(page_size == 4096, "boot page size 4096", f"page_size={page_size}", results)
    check(second_size == 0, "no second-stage blob", f"second_size={second_size}", results)
    check(tags_addr == 0x100, "tags addr 0x100", f"tags_addr={hex(tags_addr)}", results)
    kv = {k: v for k, v in (t.split("=", 1) for t in cmdline.split() if "=" in t)}
    check("pmos_root_uuid" in kv, "cmdline has pmos_root_uuid", kv.get("pmos_root_uuid", ""), results)
    check("pmos_boot_uuid" in kv, "cmdline has pmos_boot_uuid", kv.get("pmos_boot_uuid", ""), results)
    check(kv.get("pmos_rootfsopts") == "defaults", "pmos_rootfsopts=defaults",
          kv.get("pmos_rootfsopts", ""), results)
    check("pmos_root=" not in cmdline and "root=" not in cmdline,
          "no fixed root= device (UUID discovery only)", cmdline.split(" pmos_")[0][:60], results)

    kernel_field = boot[page_size:page_size + kernel_size]
    check(kernel_size == len(vmlinuz) + len(dtb),
          "kernel field = vmlinuz + standalone DTB (append_dtb)",
          f"{kernel_size} == {len(vmlinuz)} + {len(dtb)}", results)
    check(kernel_field[:len(vmlinuz)] == vmlinuz,
          "kernel field starts with the built vmlinuz",
          f"vmlinuz sha256 {report['artifacts']['vmlinuz']['sha256']}", results)
    appended = kernel_field[len(vmlinuz):]
    check(appended == dtb, "appended DTB equals the standalone guacamoleb DTB",
          f"appended sha256 {hashlib.sha256(appended).hexdigest()}", results)

    props = fdt_root_props(appended)
    model = "".join(decode_string_list(props.get("model", b"")))
    compatible = decode_string_list(props.get("compatible", b""))
    msm_id = decode_u32_list(props.get("qcom,msm-id", b""))
    board_id = decode_u32_list(props.get("qcom,board-id", b""))
    report["appended_dtb"] = {
        "sha256": hashlib.sha256(appended).hexdigest(),
        "size": len(appended),
        "model": model,
        "compatible": compatible,
        "qcom,msm-id": msm_id,
        "qcom,board-id": board_id,
    }
    check(msm_id == EXPECTED_MSM_ID, "DTB qcom,msm-id = <339 0x20000>",
          [hex(x) for x in msm_id], results)
    check(board_id == EXPECTED_BOARD_ID, "DTB qcom,board-id = <0 0>",
          [hex(x) for x in board_id], results)
    check(compatible and compatible[0] == "oneplus,guacamoleb",
          "DTB compatible starts with oneplus,guacamoleb", compatible, results)
    check(model == "OnePlus 7", "DTB model is OnePlus 7", model, results)

    check_battery_node(appended, results, report)

    image_bytes = image_path.read_bytes()
    report["combined_image"] = {"size": len(image_bytes), "sha256": sha256(image_path)}
    entries = parse_gpt(image_bytes, 4096, results, report)
    if entries and len(entries) >= 2:
        report["partitions"] = {
            "boot": parse_ext_superblock(image_bytes, entries[0]["start_bytes"], results,
                                         "boot partition", kv.get("pmos_boot_uuid"), ("pmOS_boot",)),
            "root": parse_ext_superblock(image_bytes, entries[1]["start_bytes"], results,
                                         "root partition", kv.get("pmos_root_uuid"), ("pmOS_root",)),
        }
    check(len(image_bytes) == 1357905920, "combined image size 1 357 905 920 B (1295 MiB)",
          len(image_bytes), results)

    try:
        image = gzip.decompress(appended[:0] or kernel_field[:len(vmlinuz)])
        report["kernel"] = {
            "image_size": len(image),
            "image_sha256": hashlib.sha256(image).hexdigest(),
            "vmlinuz_sha256": report["artifacts"]["vmlinuz"]["sha256"],
        }
    except OSError as exc:
        image = b""
        print(f"kernel decompression failed: {exc}", file=sys.stderr)

    present = [m.decode() for m in PATCH_0006_PRESENT if m in image]
    absent = [m.decode() for m in PATCH_0006_ABSENT if m not in image]
    report["kernel"]["patch_0006_markers_present"] = present
    report["kernel"]["patch_0006_markers_absent"] = absent
    check(len(present) == len(PATCH_0006_PRESENT),
          "patch 0006 SMB5 markers present in built kernel",
          f"{len(present)}/{len(PATCH_0006_PRESENT)}", results)
    check(len(absent) == len(PATCH_0006_ABSENT),
          "pre-patch SMB5 markers absent from built kernel",
          f"{len(absent)}/{len(PATCH_0006_ABSENT)}", results)

    ok = all(r["pass"] for r in results)
    report["all_pass"] = ok
    if args.json:
        Path(args.json).parent.mkdir(parents=True, exist_ok=True)
        Path(args.json).write_text(json.dumps(report, indent=2) + "\n")
        print(f"report: {args.json}")
    print(f"RESULT: {'PASS' if ok else 'FAIL'} ({sum(r['pass'] for r in results)}/{len(results)} checks)")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
