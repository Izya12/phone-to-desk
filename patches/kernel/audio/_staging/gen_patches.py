#!/usr/bin/env python3
"""Generate the GM1901 audio kernel patches from reference-project sources.

Inputs (read-only):
  - build/kernel-src                     : the project's Linux 7.0.0 tree
  - artifacts/ksrc/tmp/github/guacamole_nura/.../0007-*.patch
        (Robin Snyders' TFA9874 driver, kernel base v6.17.0-sm8150)
  - artifacts/ksrc/tmp/github/guacamole_nura/.../0008-*.patch
        (per-SLIMbus-link channel maps; the QUAT MI2S half is upstream here)

Output: two unified patches in patches/kernel/audio/, LF endings, with a
provenance header.  Every text replacement asserts it applied exactly once so a
silent mis-port is impossible.  Re-runnable; only a/ and b/ are rebuilt.
"""
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(r"C:\AI\phone-to-desk")
KSRC = ROOT / "build" / "kernel-src"
NURA = ROOT / "artifacts/ksrc/tmp/github/guacamole_nura/device/testing" \
              "/linux-postmarketos-qcom-sm8150"
OUT = ROOT / "patches" / "kernel" / "audio"
STG = OUT / "_staging"
A = STG / "a"
B = STG / "b"

FILES = [
    "sound/soc/codecs/Kconfig",
    "sound/soc/codecs/Makefile",
    "sound/soc/codecs/tfa9872.c",
    "sound/soc/qcom/sm8150.c",
]


def read(p):
    return p.read_text(encoding="utf-8")


def write_lf(p, text):
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text, encoding="utf-8", newline="\n")


def replace_once(text, old, new, what):
    n = text.count(old)
    if n != 1:
        sys.exit("FATAL: %s matched %d times (expected 1)" % (what, n))
    return text.replace(old, new)


def extract_new_file(patch_path, relpath):
    """Return the '+' payload of the new file `relpath` in a git patch."""
    lines = read(patch_path).splitlines()
    start = None
    for i, line in enumerate(lines):
        if line.startswith("diff --git ") and line.endswith(" b/" + relpath):
            start = i
            break
    if start is None:
        sys.exit("FATAL: %s not found in %s" % (relpath, patch_path))
    i = start
    while i < len(lines) and not lines[i].startswith("@@"):
        i += 1
    i += 1
    body = []
    while i < len(lines) and not lines[i].startswith("diff --git "):
        body.append(lines[i][1:])          # strip the leading '+'
        i += 1
    return "\n".join(body) + "\n"


def gen_patch(rel_patch, header, files):
    """git diff --no-index a b, rewrite the doubled prefixes, add header."""
    cmd = ["git", "-c", "core.autocrlf=false", "-c", "core.safecrlf=false",
           "diff", "--no-index", "--no-color", "a", "b"]
    r = subprocess.run(cmd, cwd=STG, capture_output=True, text=True)
    if r.returncode not in (0, 1):
        sys.exit("git diff failed: " + r.stderr)
    fixed = []
    for line in r.stdout.splitlines():
        if line.startswith("diff --git a/a/") and " b/b/" in line:
            line = line.replace("diff --git a/a/", "diff --git a/", 1)
            line = line.replace(" b/b/", " b/", 1)
        elif line.startswith("--- a/a/"):
            line = "--- a/" + line[len("--- a/a/"):]
        elif line.startswith("+++ b/b/"):
            line = "+++ b/" + line[len("+++ b/b/"):]
        fixed.append(line)
    patch = header + "\n".join(fixed) + "\n"
    write_lf(OUT / rel_patch, patch)
    print("wrote %s (%d lines, files: %s)" %
          (rel_patch, patch.count("\n"), ", ".join(files)))


def reset_b():
    if B.exists():
        shutil.rmtree(B)
    shutil.copytree(A, B)


def main():
    # ---- clean staging (keep this generator script) ----------------------
    for d in (A, B):
        if d.exists():
            shutil.rmtree(d)
    for rel in FILES:
        dst = A / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(KSRC / rel, dst)
    reset_b()

    # ---- patch 0001: TFA9874 driver --------------------------------------
    kconfig = read(A / "sound/soc/codecs/Kconfig")
    kconfig = replace_once(
        kconfig,
        "\nconfig SND_SOC_TFA9879\n",
        "\nconfig SND_SOC_TFA9874\n"
        "\ttristate \"NXP TFA9874 speaker amplifier\"\n"
        "\tdepends on I2C\n"
        "\tselect REGMAP_I2C\n"
        "\thelp\n"
        "\t  Enable support for the NXP TFA9874 speaker amplifiers used on\n"
        "\t  the OnePlus 7 / 7 Pro and 7T Pro. The driver applies the\n"
        "\t  OxygenOS 0x0c74 register profile and does not implement\n"
        "\t  external speaker protection.\n"
        "\nconfig SND_SOC_TFA9879\n",
        "Kconfig add SND_SOC_TFA9874")
    write_lf(B / "sound/soc/codecs/Kconfig", kconfig)

    makefile = read(A / "sound/soc/codecs/Makefile")
    makefile = replace_once(
        makefile,
        "snd-soc-tfa9872-y := tfa9872.o\n",
        "snd-soc-tfa9872-y := tfa9872.o\n"
        "snd-soc-tfa9874-y := tfa9874.o\n",
        "Makefile object alias")
    makefile = replace_once(
        makefile,
        "obj-$(CONFIG_SND_SOC_TFA9872)\t+= snd-soc-tfa9872.o\n",
        "obj-$(CONFIG_SND_SOC_TFA9872)\t+= snd-soc-tfa9872.o\n"
        "obj-$(CONFIG_SND_SOC_TFA9874)\t+= snd-soc-tfa9874.o\n",
        "Makefile obj rule")
    write_lf(B / "sound/soc/codecs/Makefile", makefile)

    tfa9872 = read(A / "sound/soc/codecs/tfa9872.c")
    tfa9872 = replace_once(
        tfa9872,
        "\t{ .compatible = \"nxp,tfa9872\" },\n"
        "\t{ .compatible = \"nxp,tfa9874\" },\n",
        "\t{ .compatible = \"nxp,tfa9872\" },\n",
        "tfa9872.c drop tfa9874 compatible")
    write_lf(B / "sound/soc/codecs/tfa9872.c", tfa9872)

    driver = extract_new_file(
        NURA / "0007-asoc-codecs-add-tfa9874-speaker-amplifier-driver.patch",
        "sound/soc/codecs/tfa9874.c")
    write_lf(B / "sound/soc/codecs/tfa9874.c", driver)

    gen_patch(
        "0001-asoc-codecs-add-tfa9874-speaker-amplifier-driver.patch",
        """From: Robin Snyders <robin@snyders.xyz>
Subject: [PATCH] ASoC: codecs: add NXP TFA9874 speaker amplifier driver

Ported from guacamole_nura / oneplus7pro-postmarketos patch 0007 (originally
hotdog-linux-bringup 0038/0039/0041).  The reference driver source is kept
byte-identical; only the Kconfig/Makefile context was re-based onto this tree
(linux-postmarketos-qcom-sm8150 v7.0.0-sm8150) and the Kconfig help text was
shortened.  The driver applies the OxygenOS 0x0c74 register profile, keeps the
amplifier muted until playback starts and assigns the stereo TDM slot from the
I2C address (0x34 -> slot 0, 0x35 -> slot 1).

The mainline tfa9872 driver also matches "nxp,tfa9874"; drop that compatible so
the dedicated driver binds deterministically.

GM1901 evidence: vendor sm8150-oem.dtsi (OnePlus project 18857) sets
oplus,speaker-codec-name = "tfa98xx.0-0035", "tfa98xx.0-0034" on
&qupv3_se4_i2c (= i2c@890000) and oplus,speaker-pa = "nxp".
---
""",
        ["Kconfig", "Makefile", "tfa9872.c", "tfa9874.c (new)"])

    # ---- patch 0002: map every SLIMbus link ------------------------------
    reset_b()
    sm8150 = read(A / "sound/soc/qcom/sm8150.c")
    sm8150 = replace_once(
        sm8150,
        "\tcase SLIMBUS_0_RX...SLIMBUS_6_TX:\n"
        "\t\t/* setting up wcd multiple times for slim port is redundant */\n"
        "\t\tif (pdata->slim_port_setup || !link->no_pcm)\n"
        "\t\t\treturn 0;\n",
        "\tcase SLIMBUS_0_RX...SLIMBUS_6_TX:\n"
        "\t\t/*\n"
        "\t\t * Map the SLIMbus channel list on every SLIMbus link, not only\n"
        "\t\t * on the first one: each link is a separate WCD934x logical\n"
        "\t\t * port and a link that skips the channel map captures\n"
        "\t\t * silence.  The headset jack belongs to the component, so\n"
        "\t\t * register it once.\n"
        "\t\t */\n"
        "\t\tif (!link->no_pcm)\n"
        "\t\t\treturn 0;\n",
        "sm8150.c dai_init channel-map guard")
    sm8150 = replace_once(
        sm8150,
        "\t\t\tsnd_soc_dai_set_sysclk(codec_dai, 0,\n"
        "\t\t\t\t\t       WCD934X_DEFAULT_MCLK_RATE,\n"
        "\t\t\t\t\t       SNDRV_PCM_STREAM_PLAYBACK);\n"
        "\n"
        "\t\t\trval = snd_soc_component_set_jack(codec_dai->component,\n",
        "\t\t\tsnd_soc_dai_set_sysclk(codec_dai, 0,\n"
        "\t\t\t\t\t       WCD934X_DEFAULT_MCLK_RATE,\n"
        "\t\t\t\t\t       SNDRV_PCM_STREAM_PLAYBACK);\n"
        "\n"
        "\t\t\tif (pdata->slim_port_setup)\n"
        "\t\t\t\tcontinue;\n"
        "\n"
        "\t\t\trval = snd_soc_component_set_jack(codec_dai->component,\n",
        "sm8150.c dai_init jack guard")
    write_lf(B / "sound/soc/qcom/sm8150.c", sm8150)

    gen_patch(
        "0002-asoc-sm8150-map-every-slimbus-link.patch",
        """Subject: [PATCH] ASoC: qcom: sm8150: map every SLIMbus link

Ported from guacamole_nura / oneplus7pro-postmarketos patch 0008 (originally
hotdog-linux-bringup 0045).  Only the sm8150_dai_init() hunk is kept: this
tree's sm8150.c already handles QUATERNARY_MI2S_RX in hw_params, startup
(3.072 MHz BCLK, BP_FP) and shutdown, so the quaternary-MI2S half of the
reference patch is upstream already.

sm8150_dai_init() used the per-card slim_port_setup flag to skip setup for all
SLIMbus links after the first, so a later link (e.g. "SLIM Capture 1") kept an
empty WCD934x channel list and captured silence.  Map the channels on every
SLIMbus link and only guard the per-component jack registration.
---
""",
        ["sm8150.c"])

    # ---- sanity: LF endings and untouched a/ copies ----------------------
    for p in OUT.glob("*.patch"):
        data = p.read_bytes()
        if b"\r\n" in data:
            sys.exit("FATAL: CRLF in " + str(p))
        if not data.endswith(b"\n"):
            sys.exit("FATAL: patch without final newline: " + str(p))
    for rel in FILES:
        if (A / rel).read_bytes() != (KSRC / rel).read_bytes():
            sys.exit("FATAL: staging a/ copy differs from kernel-src: " + rel)
    print("OK")


if __name__ == "__main__":
    main()
