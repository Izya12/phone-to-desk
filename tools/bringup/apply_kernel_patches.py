#!/usr/bin/env python3
"""Apply the guacamoleb subsystem kernel patch series to a kernel worktree.

Series format (patches/kernel/series):
    <area>/<NNNN-name.patch>       one patch per line, apply order
    # comment lines are ignored

Usage:
    apply_kernel_patches.py --target build/kernel-work2 [--out build/bringup]
                            [--series patches/kernel/series]

Every patch is applied with `patch -p1 --batch --forward`; a patch that
already applies cleanly is recorded, a failing patch is retried once with
--fuzz=3, and an unrecoverable failure aborts the run (the caller must fix the
port before building).  A machine-readable apply log is written to
<out>/patch-apply.json and a human log to <out>/patch-apply.log.
"""

import argparse
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--target", default="build/kernel-work2")
    ap.add_argument("--out", default="build/bringup")
    ap.add_argument("--series", default="patches/kernel/series")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--keep-going", action="store_true")
    args = ap.parse_args()

    target = (ROOT / args.target).resolve()
    series_path = ROOT / args.series
    out_dir = ROOT / args.out
    out_dir.mkdir(parents=True, exist_ok=True)

    if not target.is_dir():
        raise SystemExit("target tree missing: %s" % target)
    if not series_path.is_file():
        raise SystemExit("series file missing: %s" % series_path)

    entries = []
    for raw in series_path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        entries.append(line)

    results = []
    log = []
    failed = 0
    for entry in entries:
        patch = ROOT / "patches" / "kernel" / entry
        log.append("=== %s ===" % entry)
        if not patch.is_file():
            results.append({"patch": entry, "status": "MISSING"})
            log.append("MISSING %s" % patch)
            failed += 1
            if not args.keep_going:
                break
            continue
        cmd = ["patch", "-p1", "--batch", "--forward"]
        if args.dry_run:
            cmd.append("--dry-run")
        cmd += ["-d", str(target), "-i", str(patch)]
        res = subprocess.run(cmd, capture_output=True, text=True)
        status = "APPLIED" if res.returncode == 0 else "FAILED"
        if res.returncode != 0 and not args.dry_run:
            res2 = subprocess.run(cmd + ["--fuzz=3"], capture_output=True, text=True)
            if res2.returncode == 0:
                res, status = res2, "APPLIED_FUZZ3"
        log.append(res.stdout.strip())
        log.append(res.stderr.strip())
        results.append({
            "patch": entry,
            "sha256": __import__("hashlib").sha256(patch.read_bytes()).hexdigest(),
            "status": status,
        })
        print("%-12s %s" % (status, entry))
        if status in ("FAILED", "MISSING"):
            failed += 1
            if not args.keep_going:
                break

    (out_dir / "patch-apply.json").write_text(
        json.dumps({"target": str(target), "series": args.series,
                    "dry_run": args.dry_run, "results": results}, indent=2) + "\n",
        encoding="utf-8")
    (out_dir / "patch-apply.log").write_text("\n".join(log) + "\n", encoding="utf-8")

    print("%d/%d patches applied, %d failed" % (len(entries) - failed, len(entries), failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
