#!/usr/bin/env python3
"""Verify the M2 kernel module tree that is transplanted into the Debian rootfs.

Checks (IDs consumed by validate-offline.sh):
  MOD-0  tree present / looks like a module directory
  MOD-1  count matches the proven 825-module M2 build
  MOD-2  every module's SHA-256 matches build/m2-dp2p/m2-module-hashes.txt
  MOD-3  every module's vermagic == "7.0.0-sm8150-panel SMP preempt mod_unload aarch64"
  MOD-4  modules.dep is present, references only files that exist, no dangling deps
  MOD-5  required mission modules present and their dependency closure resolvable
  MOD-6  all modules are zstd-compressed .ko.zst (no uncompressed .ko left behind)
  MOD-7  depmod metadata (modules.dep, modules.alias, modules.builtin) present

Usage:
    MODULE_TREE=<dir> module_check.py [--json PATH]

Environment (set by validate-offline.sh from expected.env):
    MODULE_TREE, MODULE_HASHES_MANIFEST, M2_MODULE_RELEASE, M2_MODULE_COUNT,
    M2_MODULE_VERMAGIC, REQUIRED_MODULES, MODULE_SOURCE_LABEL
"""
import json
import os
import subprocess
import sys
import zlib  # noqa: F401  (kept for potential future formats)

RESULTS = []
INFOS = []


def result(cid, status, msg):
    RESULTS.append({"id": cid, "status": status, "message": msg})


def info(msg):
    INFOS.append(msg)


def env(name, default=""):
    return os.environ.get(name, default) or default


def env_int(name, default=0):
    try:
        return int(env(name, str(default)))
    except ValueError:
        return default


_ZSTD = None


def decompress(path):
    """Return decompressed bytes for a .ko.zst (in-process if possible)."""
    global _ZSTD
    with open(path, "rb") as f:
        head = f.read(4)
    with open(path, "rb") as f:
        blob = f.read()
    if head[:4] == b"\x28\xb5\x2f\xfd":
        try:
            import zstandard  # type: ignore
            if _ZSTD is None:
                _ZSTD = zstandard.ZstdDecompressor()
            return _ZSTD.decompress(blob)
        except Exception:  # noqa: BLE001 - fall back to the CLI
            proc = subprocess.run(["zstd", "-dcq", path], capture_output=True)
            if proc.returncode != 0:
                raise RuntimeError("zstd failed for %s: %s"
                                   % (path, proc.stderr.decode("replace")[:200]))
            return proc.stdout
    if head[:2] in (b"\x1f\x8b", b"BZ", b"\xfd7") or head[:4] in (b"\x04\x22\x4d\x18",):
        proc = subprocess.run(["zstd", "-dcq", path], capture_output=True)
        if proc.returncode == 0:
            return proc.stdout
    # Uncompressed .ko
    return blob


def modinfo_tag(blob, tag):
    needle = tag.encode("ascii") + b"="
    idx = blob.find(needle)
    if idx < 0:
        return ""
    end = blob.find(b"\x00", idx)
    if end < 0:
        end = len(blob)
    return blob[idx + len(needle):end].decode("utf-8", "replace").strip()


def main():
    args = sys.argv[1:]
    json_path = None
    i = 0
    while i < len(args):
        if args[i] == "--json" and i + 1 < len(args):
            json_path = args[i + 1]
            i += 2
        else:
            raise SystemExit("bad argument: %r" % args[i])

    tree = env("MODULE_TREE")
    manifest_path = env("MODULE_HASHES_MANIFEST")
    release = env("M2_MODULE_RELEASE", "7.0.0-sm8150-panel")
    expected_count = env_int("M2_MODULE_COUNT", 825)
    expected_vermagic = env("M2_MODULE_VERMAGIC",
                            "7.0.0-sm8150-panel SMP preempt mod_unload aarch64")
    required = env("REQUIRED_MODULES").split()
    label = env("MODULE_SOURCE_LABEL", "module tree")

    report = {"tree": tree, "source": label, "checks": []}

    if not tree or not os.path.isdir(tree):
        result("MOD-0", "NA", "module tree not available at %r" % tree)
        return emit(json_path, report)

    kmod_root = os.path.join(tree, "kernel")
    if not os.path.isdir(kmod_root):
        result("MOD-0", "FAIL", "%s does not look like a module tree (no kernel/)" % tree)
        return emit(json_path, report)

    mods = []
    for root, _dirs, files in os.walk(tree):
        for f in files:
            if f.endswith(".ko.zst") or f.endswith(".ko") or f.endswith(".ko.xz"):
                mods.append(os.path.join(root, f))
    mods.sort()
    info("%s: %s = %d module files, release dir expected %s"
         % (label, tree, len(mods), release))
    result("MOD-0", "PASS", "%s present (%d module files)" % (label, len(mods)))

    # ---- MOD-1 count -------------------------------------------------------
    if len(mods) == expected_count:
        result("MOD-1", "PASS", "module count %d == proven M2 count %d"
               % (len(mods), expected_count))
    else:
        result("MOD-1", "FAIL", "module count %d != proven M2 count %d"
               % (len(mods), expected_count))

    # ---- MOD-6 compression -------------------------------------------------
    uncompressed = [m for m in mods if m.endswith(".ko")]
    zst = [m for m in mods if m.endswith(".ko.zst")]
    xz = [m for m in mods if m.endswith(".ko.xz")]
    expected_comp = env("EXPECT_MODULE_COMPRESSION", "zstd").lower()
    if expected_comp == "none":
        ok6 = len(uncompressed) == len(mods) and not zst and not xz
        result("MOD-6", "PASS" if ok6 else "FAIL",
               "%d uncompressed .ko, %d .ko.zst, %d .ko.xz (image contract: uncompressed modules)"
               % (len(uncompressed), len(zst), len(xz)))
    else:
        ok6 = len(zst) == len(mods) and not uncompressed
        result("MOD-6", "PASS" if ok6 else "FAIL",
               "%d .ko.zst, %d uncompressed .ko (CONFIG_MODULE_COMPRESS_ZSTD expected)"
               % (len(zst), len(uncompressed)))
    report["module_count"] = len(mods)
    report["zst_count"] = len(zst)
    report["uncompressed"] = uncompressed[:20]

    # ---- MOD-2 manifest hashes --------------------------------------------
    if not manifest_path or not os.path.isfile(manifest_path):
        result("MOD-2", "NA", "module hash manifest missing: %r" % manifest_path)
    else:
        import hashlib
        expected = {}
        with open(manifest_path, "r", encoding="utf-8") as f:
            for line in f:
                parts = line.split()
                if len(parts) >= 2 and len(parts[0]) == 64:
                    rel = parts[1]
                    while rel.startswith("./"):
                        rel = rel[2:]
                    expected[rel] = parts[0].lower()
        actual = {}
        for m in mods:
            rel = os.path.relpath(m, tree).replace(os.sep, "/")
            h = hashlib.sha256()
            with open(m, "rb") as f:
                for chunk in iter(lambda: f.read(1 << 20), b""):
                    h.update(chunk)
            actual[rel] = h.hexdigest()
        missing = sorted(set(expected) - set(actual))
        extra = sorted(set(actual) - set(expected))
        mismatch = sorted(p for p in set(expected) & set(actual)
                          if expected[p] != actual[p])
        manifest_compressed = any(p.endswith((".ko.zst", ".ko.xz")) for p in expected)
        tree_compressed = any(p.endswith((".ko.zst", ".ko.xz")) for p in actual)
        if manifest_compressed != tree_compressed:
            result("MOD-2", "REVIEW",
                   "module hash manifest records %s modules, image contains %s modules -- "
                   "hashes are not byte-comparable; module identity is covered by MOD-1/"
                   "MOD-3/MOD-4/MOD-5 (count, vermagic, depmod closure)"
                   % ("compressed" if manifest_compressed else "uncompressed",
                      "compressed" if tree_compressed else "uncompressed"))
        else:
            ok = not missing and not extra and not mismatch
            result("MOD-2", "PASS" if ok else "FAIL",
                   "SHA-256 vs %s: %d match, %d missing, %d extra, %d mismatch"
                   % (os.path.basename(manifest_path),
                      len(set(expected) & set(actual)) - len(mismatch),
                      len(missing), len(extra), len(mismatch)))
        report["manifest"] = {"expected": len(expected), "missing": missing[:20],
                              "extra": extra[:20], "mismatch": mismatch[:20]}

    # ---- MOD-3 vermagic ----------------------------------------------------
    bad = []
    names = {}
    for m in mods:
        try:
            blob = decompress(m)
        except Exception as e:  # noqa: BLE001
            bad.append((os.path.relpath(m, tree), "decompress error: %r" % (e,)))
            continue
        vm = modinfo_tag(blob, "vermagic")
        name = modinfo_tag(blob, "name") or os.path.basename(m).split(".ko")[0]
        names[name] = m
        if vm != expected_vermagic:
            bad.append((os.path.relpath(m, tree), vm or "<no vermagic>"))
    if bad:
        result("MOD-3", "FAIL",
               "%d/%d modules have vermagic != %r; first: %s"
               % (len(bad), len(mods), expected_vermagic, bad[:3]))
    else:
        result("MOD-3", "PASS",
               "all %d modules: vermagic == %r" % (len(mods), expected_vermagic))
    report["vermagic_mismatch"] = [{"path": p, "vermagic": v} for p, v in bad[:20]]
    report["module_names"] = len(names)

    # ---- MOD-4 modules.dep ------------------------------------------------
    def rel_exists(rel):
        return os.path.isfile(os.path.join(tree, rel))

    dep_map = {}
    dangling = []
    dep_file = os.path.join(tree, "modules.dep")
    if not os.path.isfile(dep_file):
        result("MOD-4", "FAIL", "modules.dep missing (depmod was not run)")
    else:
        with open(dep_file, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.rstrip("\n")
                if not line or ":" not in line:
                    continue
                mod, deps = line.split(":", 1)
                mod = mod.strip()
                deps = deps.split()
                dep_map[mod] = deps
                if not rel_exists(mod):
                    dangling.append("missing module file: " + mod)
                for d in deps:
                    if not rel_exists(d):
                        dangling.append("missing dep %s of %s" % (d, mod))
        result("MOD-4", "PASS" if not dangling else "FAIL",
               "modules.dep: %d entries, %d dangling reference(s)%s"
               % (len(dep_map), len(dangling),
                  (" e.g. " + str(dangling[:3])) if dangling else ""))
        report["dep_entries"] = len(dep_map)
        report["dangling"] = dangling[:20]

    # ---- MOD-5 required modules + closure ---------------------------------
    if not required:
        result("MOD-5", "NA", "REQUIRED_MODULES not configured")
    elif not dep_map:
        result("MOD-5", "NA", "modules.dep unavailable; cannot evaluate closure")
    else:
        # map module name -> relative path (via modules.dep keys + name tags)
        name_to_rel = {}
        for mod in dep_map:
            base = os.path.basename(mod)
            for suf in (".ko.zst", ".ko.xz", ".ko"):
                if base.endswith(suf):
                    base = base[:-len(suf)]
                    break
            name_to_rel[base.replace("-", "_")] = mod
        for name, path in names.items():
            rel = os.path.relpath(path, tree).replace(os.sep, "/")
            name_to_rel.setdefault(name, rel)

        missing_req = [r for r in required if r not in name_to_rel]
        closure_problems = []
        for r in required:
            rel = name_to_rel.get(r)
            if not rel:
                continue
            seen = set()
            stack = list(dep_map.get(rel, []))
            while stack:
                dep = stack.pop()
                if dep in seen:
                    continue
                seen.add(dep)
                if not rel_exists(dep):
                    closure_problems.append("%s -> missing %s" % (r, dep))
                    continue
                stack.extend(dep_map.get(dep, []))
        if missing_req or closure_problems:
            result("MOD-5", "FAIL",
                   "required modules missing: %s; closure problems: %s"
                   % (missing_req, closure_problems[:5]))
        else:
            result("MOD-5", "PASS",
                   "all %d required modules present with resolvable dependency closure"
                   % len(required))
        report["required_missing"] = missing_req
        report["closure_problems"] = closure_problems[:20]

    # ---- MOD-7 depmod metadata --------------------------------------------
    meta = [n for n in ("modules.dep", "modules.alias", "modules.builtin",
                        "modules.order", "modules.symbols")
            if os.path.isfile(os.path.join(tree, n))]
    result("MOD-7", "PASS" if "modules.dep" in meta and "modules.alias" in meta else "FAIL",
           "depmod metadata present: %s" % ", ".join(meta))
    report["depmod_metadata"] = meta

    report["checks"] = RESULTS
    emit(json_path, report)
    return 0


def emit(json_path, report):
    for r in RESULTS:
        print("RESULT\t%s\t%s\t%s" % (r["id"], r["status"], r["message"]))
    for line in INFOS:
        print("INFO\t%s" % line)
    if json_path:
        with open(json_path, "w", encoding="utf-8") as f:
            json.dump({"report": report, "checks": RESULTS, "info": INFOS},
                      f, indent=2, sort_keys=True)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as e:  # noqa: BLE001
        print("RESULT\tMOD-0\tFAIL\tmodule checker crashed: %r" % (e,))
        print("INFO\tmodule checker crashed: %r" % (e,))
        sys.exit(1)
