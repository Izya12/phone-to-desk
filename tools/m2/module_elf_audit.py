#!/usr/bin/env python3
"""Offline ELF audit of the decompressed M2 kernel modules.

For every *.ko under the given directory:
  * read the .modinfo section (vermagic, name, depends, ...)
  * read the .BTF section header (magic, version, header length, size)
and report a summary + every anomaly.

Intended to run inside the pmos-build container (has python3) after
`zstd -d` / `tar --zstd -x` decompression; it has no third-party imports.
"""
import hashlib
import os
import struct
import sys
from collections import Counter
from pathlib import Path


def elf_sections(data: bytes):
    if data[:4] != b"\x7fELF" or data[4] != 2:
        raise ValueError("not ELF64")
    e_shoff = struct.unpack_from("<Q", data, 0x28)[0]
    e_shentsize = struct.unpack_from("<H", data, 0x3A)[0]
    e_shnum = struct.unpack_from("<H", data, 0x3C)[0]
    e_shstrndx = struct.unpack_from("<H", data, 0x3E)[0]
    shstr = None
    secs = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        name, typ, flags, addr, offset, size, link, info, align, entsize = struct.unpack_from("<IIQQQQIIQQ", data, off)
        secs.append({"name_off": name, "type": typ, "offset": offset, "size": size, "flags": flags})
        if i == e_shstrndx:
            shstr = data[offset:offset + size]
    out = {}
    for s in secs:
        end = shstr.index(b"\0", s["name_off"])
        nm = shstr[s["name_off"]:end].decode("latin-1")
        out[nm] = s
    return out


def main():
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    files = sorted(root.rglob("*.ko"))
    print(f"# M2 module ELF audit")
    print(f"# directory: {root}")
    print(f"# modules found: {len(files)}")
    if not files:
        raise SystemExit("no .ko files found")
    vermagic_hist = Counter()
    btf_missing = []
    btf_versions = Counter()
    bad_elf = []
    name_mismatch = []
    depends = {}
    total = 0
    for f in files:
        data = f.read_bytes()
        total += len(data)
        try:
            secs = elf_sections(data)
        except Exception as e:
            bad_elf.append((str(f), str(e)))
            continue
        mi = secs.get(".modinfo")
        info = {}
        if mi:
            blob = data[mi["offset"]:mi["offset"] + mi["size"]]
            for item in blob.split(b"\0"):
                if b"=" in item:
                    k, v = item.split(b"=", 1)
                    info[k.decode("latin-1")] = v.decode("latin-1")
        vm = info.get("vermagic", "<absent>")
        vermagic_hist[vm] += 1
        depends[f.name] = info.get("depends", "")
        declared = info.get("name")
        if declared and declared not in f.name:
            name_mismatch.append((f.name, declared))
        bt = secs.get(".BTF")
        if not bt or bt["size"] < 8:
            btf_missing.append(f.name)
        else:
            magic, ver = struct.unpack_from("<HB", data, bt["offset"])
            btf_versions[f"magic=0x{magic:04x} ver={ver}"] += 1
    print(f"# total decompressed bytes: {total}")
    print("\n## vermagic histogram")
    for vm, n in vermagic_hist.most_common():
        print(f"  {n:4d}  {vm}")
    print("\n## .BTF section")
    print(f"  modules without a usable .BTF: {len(btf_missing)}")
    for n in btf_missing[:20]:
        print(f"    MISSING {n}")
    for v, n in btf_versions.most_common():
        print(f"  {n:4d}  {v}")
    print("\n## ELF parse failures")
    if bad_elf:
        for n, e in bad_elf:
            print(f"  {n}: {e}")
    else:
        print("  none")
    print("\n## modinfo name vs filename mismatches")
    if name_mismatch:
        for n, d in name_mismatch[:20]:
            print(f"  {n}: name={d}")
    else:
        print("  none")
    print("\n## key module dependencies")
    for key in ("ath10k_snoc.ko", "ath10k_core.ko", "btqca.ko", "hci_uart.ko",
                "hid-generic.ko", "usbhid.ko", "evdev.ko", "uinput.ko",
                "typec_displayport.ko", "qcom-wdt.ko", "cdc-acm.ko"):
        if key in depends:
            print(f"  {key}: depends='{depends[key]}'")
        else:
            print(f"  {key}: <not in module set>")
    ok = (not btf_missing) and (not bad_elf) and len(vermagic_hist) == 1 and \
         all(v.startswith("7.0.0-sm8150-panel") for v in vermagic_hist)
    print("\n# RESULT:", "PASS" if ok else "FAIL")
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
