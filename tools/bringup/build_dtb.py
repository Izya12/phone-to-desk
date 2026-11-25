#!/usr/bin/env python3
"""Build the guacamoleb subsystem DTB and prove it against the baseline.

Pipeline:
  1. dtc-compile dts/guacamoleb/sm8150-oneplus-guacamoleb.dts
     (bare dtc inside the dtc:local container - the base tree is fully expanded)
  2. semantic-compare against the verified installed DTB using
     tools/bringup/fdt_compare.py and dts/guacamoleb/allowlist.json
  3. check that every expected subsystem node/property is present
  4. write a JSON evidence record with hashes

Usage:
    python tools/bringup/build_dtb.py [--no-docker] [--out build/bringup]
"""

import argparse
import hashlib
import json
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
DTS = ROOT / "dts" / "guacamoleb" / "sm8150-oneplus-guacamoleb.dts"
BASE_DTB = ROOT / "build" / "panel-dtb" / "sm8150-oneplus-guacamoleb-panel.dtb"
ALLOW = ROOT / "dts" / "guacamoleb" / "allowlist.json"

# (path, required properties) that must exist in the produced DTB.
EXPECTED = [
    ("/soc@0/remoteproc@17300000", ["firmware-name"]),
    ("/soc@0/remoteproc@2400000", ["firmware-name"]),
    ("/soc@0/remoteproc@2400000/glink-edge/fastrpc", ["memory-region", "qcom,vmids"]),
    ("/reserved-memory/fastrpc-shared-pool", []),
    ("/soc@0/ipa@1e00000", ["firmware-name", "memory-region", "qcom,gsi-loader"]),
    ("/soc@0/slim-ngd@171c0000", ["status"]),
    ("/sound", ["compatible"]),
    ("/soc@0/camss@acb3000", ["compatible"]),
    ("/soc@0/cci@ac4a000", ["compatible"]),
]


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def dtc_compile(dts: pathlib.Path, out: pathlib.Path, no_docker: bool):
    if no_docker:
        cmd = ["dtc", "-q", "-I", "dts", "-O", "dtb", "-o", str(out), str(dts)]
    else:
        cmd = [
            "docker", "run", "--rm",
            "-v", "%s:/w" % ROOT,
            "-w", "/w",
            "dtc:local", "dtc", "-q", "-I", "dts", "-O", "dtb",
            "-o", str(out.relative_to(ROOT)).replace("\\", "/"),
            str(dts.relative_to(ROOT)).replace("\\", "/"),
        ]
    result = subprocess.run(cmd, capture_output=True, text=True)
    return result


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-docker", action="store_true",
                    help="use a host dtc instead of the dtc:local container")
    ap.add_argument("--out", default="build/bringup")
    args = ap.parse_args()

    out_dir = ROOT / args.out
    out_dir.mkdir(parents=True, exist_ok=True)
    candidate = out_dir / "sm8150-oneplus-guacamoleb-subsystems.dtb"
    report_path = out_dir / "dtb-compare.json"

    evidence = {"dts": str(DTS.relative_to(ROOT)), "steps": []}

    print("[1/4] dtc compile")
    res = dtc_compile(DTS, candidate, args.no_docker)
    (out_dir / "dtc.log").write_text(res.stdout + res.stderr, encoding="utf-8")
    if res.returncode != 0:
        print(res.stderr[-4000:])
        print("RESULT: FAIL (dtc)")
        return 1
    evidence["candidate_dtb"] = str(candidate.relative_to(ROOT))
    evidence["candidate_sha256"] = sha256(candidate)
    evidence["base_dtb"] = str(BASE_DTB.relative_to(ROOT))
    evidence["base_sha256"] = sha256(BASE_DTB)
    print("      %s (%d bytes)" % (evidence["candidate_sha256"][:16], candidate.stat().st_size))

    print("[2/4] semantic compare against installed DTB")
    cmd = [sys.executable, str(ROOT / "tools" / "bringup" / "fdt_compare.py"),
           str(BASE_DTB), str(candidate), str(ALLOW), "--json", str(report_path)]
    res = subprocess.run(cmd, capture_output=True, text=True)
    print("      " + "\n      ".join(res.stdout.strip().splitlines()[:12]))
    if res.returncode != 0:
        evidence["compare_result"] = "FAIL"
        evidence["compare_detail"] = res.stdout
        (out_dir / "evidence.json").write_text(json.dumps(evidence, indent=2), encoding="utf-8")
        print("RESULT: FAIL (semantic compare; see %s)" % report_path.relative_to(ROOT))
        return 1
    evidence["compare_result"] = "PASS"
    evidence["compare_report"] = str(report_path.relative_to(ROOT))

    print("[3/4] expected subsystem nodes")
    missing = []
    for path, props in EXPECTED:
        cmd = [sys.executable, str(ROOT / "tools" / "bringup" / "dt_dump.py"),
               str(candidate), "=" + path]
        res = subprocess.run(cmd, capture_output=True, text=True)
        text = res.stdout
        if "### " + path not in text:
            missing.append((path, "missing node"))
            continue
        for prop in props:
            if ("  %s = " % prop) not in text:
                missing.append((path, prop))
    evidence["missing_expected"] = missing
    if missing:
        for path, what in missing:
            print("      MISSING %s %s" % (path, what))
        (out_dir / "evidence.json").write_text(json.dumps(evidence, indent=2), encoding="utf-8")
        print("RESULT: FAIL (missing expected nodes)")
        return 1
    print("      all %d expected nodes present" % len(EXPECTED))
    evidence["expected_nodes"] = "PASS"

    print("[4/4] evidence")
    evidence["result"] = "PASS"
    (out_dir / "evidence.json").write_text(json.dumps(evidence, indent=2), encoding="utf-8")
    print("RESULT: PASS (%s)" % (out_dir / "evidence.json").relative_to(ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())
