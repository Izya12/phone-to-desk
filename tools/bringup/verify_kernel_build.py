#!/usr/bin/env python3
"""Verify an offline kernel build and write machine-readable evidence.

Checks, in order:
  1. required config symbols are built in (=y) or as modules (=m)
  2. required module objects exist in the installed module tree
  3. Image.gz / System.map / .config exist and are hashed
  4. subsystem driver objects are present in the build log or module tree

Usage:
    verify_kernel_build.py --out build/bringup-kernel [--localversion -sm8150-subsys]
"""

import argparse
import hashlib
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]

REQUIRED_CONFIG = {
    "CONFIG_REMOTEPROC": ("y", "m"),
    "CONFIG_QCOM_Q6V5_PAS": ("y", "m"),
    "CONFIG_QCOM_Q6V5_ADSP": ("y", "m"),
    "CONFIG_QCOM_FASTRPC": ("y", "m"),
    "CONFIG_QCOM_IPA": ("y", "m"),
    "CONFIG_QCOM_APR": ("y", "m"),
    "CONFIG_QRTR": ("y", "m"),
    "CONFIG_RPMSG_QCOM_GLINK": ("y", "m"),
    "CONFIG_QCOM_SMEM": ("y", "m"),
    "CONFIG_QCOM_SYSMON": ("y", "m"),
    "CONFIG_QCOM_PIL_INFO": ("y", "m"),
    "CONFIG_QCOM_RMTFS_MEM": ("y", "m"),
    "CONFIG_SLIMBUS": ("y", "m"),
    "CONFIG_SLIM_QCOM_NGD_CTRL": ("y", "m"),
    "CONFIG_SND_SOC_SM8150": ("y", "m"),
    "CONFIG_SND_SOC_WCD934X": ("y", "m"),
    "CONFIG_SND_SOC_TFA9874": ("y", "m"),
    "CONFIG_SND_SOC_TFA9872": ("y", "m"),
    "CONFIG_MEDIA_SUPPORT": ("y", "m"),
    "CONFIG_MEDIA_CONTROLLER": ("y", "m"),
    "CONFIG_VIDEO_QCOM_CAMSS": ("y", "m"),
    "CONFIG_I2C_QCOM_CCI": ("y", "m"),
    "CONFIG_SM_CAMCC_8150": ("y", "m"),
    "CONFIG_LEDS_QCOM_FLASH": ("y", "m"),
    "CONFIG_V4L2_FLASH_LED_CLASS": ("y", "m"),
    "CONFIG_VIDEO_IMX586": ("y", "m"),
    "CONFIG_VIDEO_IMX471": ("y", "m"),
    "CONFIG_VIDEO_LC898217XC": ("y", "m"),
}

# module object basenames that must exist in the installed module tree
EXPECTED_MODULES = {
    "qcom-camss": "camera backend",
    "i2c-qcom-cci": "camera control interface",
    "ipa": "modem IPA data path",
    "qcom_q6v5_pas": "ADSP/SLPI/MPSS loader",
    "fastrpc": "sensor DSP FastRPC transport",
    "snd-soc-sm8150": "SM8150 ASoC machine driver",
    "snd-soc-wcd934x": "WCD934x codec",
    "snd-soc-tfa9874": "TFA9874 speaker amplifier (guacamoleb)",
    "snd-soc-tfa9872": "TFA987x family support (upstream)",
    "slim-qcom-ngd-ctrl": "SLIMbus controller",
    "camcc-sm8150": "SM8150 camera clock controller",
    "leds-qcom-flash": "PM8150L camera flash/torch",
    "imx586": "main camera sensor",
    "imx471": "front camera sensor",
    "lc898217xc": "lens actuator",
}


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_config(path):
    values = {}
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = line.strip()
        if line.startswith("CONFIG_") and "=" in line:
            key, _, value = line.partition("=")
            values[key] = value
        elif line.startswith("# CONFIG_") and line.endswith(" is not set"):
            values[line[2:-len(" is not set")]] = "n"
    return values


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="build/bringup-kernel")
    ap.add_argument("--localversion", default="-sm8150-subsys")
    args = ap.parse_args()

    out = ROOT / args.out
    evidence = {"out": args.out, "localversion": args.localversion,
                "result": "FAIL", "failures": []}

    image = out / "Image.gz"
    config = out / "config-final.aarch64"
    sysmap = out / "System.map"
    for name, path in (("Image.gz", image), ("config", config), ("System.map", sysmap)):
        if not path.is_file():
            evidence["failures"].append("missing artifact: %s" % name)
    if evidence["failures"]:
        print("\n".join(evidence["failures"]))
        (out / "verify.json").write_text(json.dumps(evidence, indent=2) + "\n", encoding="utf-8")
        return 1

    evidence["image_gz_sha256"] = sha256(image)
    evidence["image_gz_bytes"] = image.stat().st_size
    evidence["system_map_sha256"] = sha256(sysmap)
    evidence["config_sha256"] = sha256(config)
    print("Image.gz %s (%d bytes)" % (evidence["image_gz_sha256"][:16], evidence["image_gz_bytes"]))

    values = read_config(config)
    config_ok = True
    for symbol, allowed in REQUIRED_CONFIG.items():
        value = values.get(symbol, "n")
        if value not in allowed:
            evidence["failures"].append("config %s=%s (need %s)" % (symbol, value, "/".join(allowed)))
            config_ok = False
    evidence["config_ok"] = config_ok
    print("config: %d symbols checked, %d failures"
          % (len(REQUIRED_CONFIG),
             sum(1 for f in evidence["failures"] if f.startswith("config "))))

    modules_root = out / "modules" / "lib" / "modules" / ("7.0.0" + args.localversion)
    evidence["modules_dir"] = str(modules_root.relative_to(ROOT)).replace("\\", "/")
    present = []
    if modules_root.is_dir():
        all_ko = sorted(p.name for p in modules_root.rglob("*.ko*"))
        evidence["module_count"] = len(all_ko)
        for mod, desc in EXPECTED_MODULES.items():
            hit = [name for name in all_ko if name.split(".ko")[0] == mod]
            present.append({"module": mod, "description": desc,
                            "found": bool(hit), "file": hit[0] if hit else None})
            if not hit:
                evidence["failures"].append("module missing: %s (%s)" % (mod, desc))
        print("modules: %d objects, %d/%d expected present"
              % (len(all_ko), sum(1 for p in present if p["found"]), len(EXPECTED_MODULES)))
    else:
        evidence["failures"].append("module tree missing: %s" % modules_root)
        print("module tree missing")

    evidence["modules"] = present
    evidence["result"] = "PASS" if not evidence["failures"] else "FAIL"
    (out / "verify.json").write_text(json.dumps(evidence, indent=2, sort_keys=True) + "\n",
                                     encoding="utf-8")
    if evidence["failures"]:
        print("FAILURES:")
        for failure in evidence["failures"]:
            print("  - %s" % failure)
        print("RESULT: FAIL")
        return 1
    print("RESULT: PASS (%s)" % (out / "verify.json").relative_to(ROOT))
    return 0


if __name__ == "__main__":
    sys.exit(main())

