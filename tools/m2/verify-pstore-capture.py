#!/usr/bin/env python3
"""Verify a pstore-export-ro capture, recomputing every record's size and SHA-256.

The helper writes a line-oriented archive:

    PSTORE-EXPORT-RO v1
    EXPORT_UTC ...
    SOURCE /sys/fs/pstore
    --- FILE name=X size=N mode=M mtime=T sha256=H ---
    <base64, any wrapping>
    --- END FILE name=X ---
    ...
    TOTAL_FILES n
    TOTAL_BYTES n
    END PSTORE-EXPORT-RO v1

This verifier decodes each record, checks the decoded length and SHA-256 against
the manifest, checks the totals, and can optionally extract the decoded binary
records byte-exactly.  Exit code 0 only if everything matches.

Usage:
    verify-pstore-capture.py CAPTURE.txt [--extract DIR] [--json]
"""
import argparse
import base64
import hashlib
import json
import re
import sys
from pathlib import Path

MAGIC = "PSTORE-EXPORT-RO v1"
HEADER = re.compile(r"^--- FILE name=(?P<name>\S+) size=(?P<size>\d+) mode=(?P<mode>\S+) "
                    r"mtime=(?P<mtime>\S+) sha256=(?P<sha>[0-9a-f]{64}|UNAVAILABLE) ---$")
END = re.compile(r"^--- END FILE name=(?P<name>\S+) ---$")


def parse(path: Path):
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    errors = []
    records = []
    totals = {}
    if not lines or lines[0] != MAGIC:
        errors.append(f"missing/incorrect magic line: {lines[0] if lines else '<empty>'!r}")
        return {"errors": errors, "records": [], "totals": totals}
    if lines[-1] != f"END {MAGIC}":
        errors.append(f"missing/incorrect end line: {lines[-1]!r}")

    i = 1
    n = len(lines)
    while i < n:
        line = lines[i]
        if line.startswith("--- FILE "):
            m = HEADER.match(line)
            if not m:
                errors.append(f"line {i+1}: malformed FILE header: {line!r}")
                i += 1
                continue
            name = m.group("name")
            payload = []
            i += 1
            closed = False
            while i < n:
                if lines[i].startswith("--- END FILE "):
                    e = END.match(lines[i])
                    if not e or e.group("name") != name:
                        errors.append(f"line {i+1}: END FILE mismatch for {name}: {lines[i]!r}")
                    closed = True
                    i += 1
                    break
                if lines[i].startswith("BASE64_READ_ERROR"):
                    errors.append(f"{name}: helper reported {lines[i]!r}")
                payload.append(lines[i])
                i += 1
            if not closed:
                errors.append(f"{name}: missing END FILE marker")
            raw = b""
            if payload:
                b64 = "".join(payload)
                try:
                    raw = base64.b64decode(b64 + "=" * (-len(b64) % 4), validate=False)
                except Exception as exc:  # noqa: BLE001
                    errors.append(f"{name}: base64 decode failed: {exc}")
                    raw = b""
            size = int(m.group("size"))
            sha = m.group("sha")
            digest = hashlib.sha256(raw).hexdigest()
            ok_size = len(raw) == size
            ok_sha = digest == sha
            if not ok_size:
                errors.append(f"{name}: size mismatch manifest={size} decoded={len(raw)}")
            if not ok_sha:
                errors.append(f"{name}: sha256 mismatch manifest={sha} decoded={digest}")
            records.append({"name": name, "size": size, "decoded_size": len(raw),
                            "sha256": sha, "decoded_sha256": digest,
                            "ok": ok_size and ok_sha, "data": raw})
        elif line.startswith("TOTAL_FILES "):
            totals["files"] = int(line.split()[1])
            i += 1
        elif line.startswith("TOTAL_BYTES "):
            totals["bytes"] = int(line.split()[1])
            i += 1
        elif line.startswith("EXPORT_UTC ") or line.startswith("SOURCE ") or line.startswith("SKIP "):
            i += 1
        elif line.startswith("END "):
            i += 1
        else:
            i += 1
    if "files" in totals and totals["files"] != len(records):
        errors.append(f"TOTAL_FILES={totals['files']} but {len(records)} records parsed")
    if "bytes" in totals and totals["bytes"] != sum(r["size"] for r in records):
        errors.append(f"TOTAL_BYTES={totals['bytes']} but records sum to {sum(r['size'] for r in records)}")
    return {"errors": errors, "records": records, "totals": totals}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("capture")
    ap.add_argument("--extract", help="extract decoded records into this directory")
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()

    path = Path(args.capture)
    if not path.exists():
        raise SystemExit(f"no such capture: {path}")
    res = parse(path)
    records = res["records"]
    ok = not res["errors"] and all(r["ok"] for r in records)

    if args.extract:
        outdir = Path(args.extract)
        outdir.mkdir(parents=True, exist_ok=True)
        for r in records:
            (outdir / r["name"]).write_bytes(r["data"])

    if args.json:
        print(json.dumps({"capture": str(path), "ok": ok, "totals": res["totals"],
                          "records": [{k: v for k, v in r.items() if k != "data"} for r in records],
                          "errors": res["errors"]}, indent=2))
    else:
        print(f"capture : {path}")
        print(f"records : {len(records)}  bytes: {sum(r['size'] for r in records)}")
        for r in records:
            print(f"  [{'OK ' if r['ok'] else 'FAIL'}] {r['name']:24s} size={r['size']:8d} "
                  f"sha256={r['decoded_sha256']}")
        if res["errors"]:
            print("errors:")
            for e in res["errors"]:
                print(f"  - {e}")
        print("RESULT:", "PASS - every record byte-identical and hash-verified" if ok else "FAIL")
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
