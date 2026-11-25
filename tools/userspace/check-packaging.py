#!/usr/bin/env python3
"""Offline sanity checker for the guacamoleb userspace/firmware packaging.

Validates, without network, device or shell assumptions:
  1. every source file referenced by packaging/*/APKBUILD exists in its package
     directory (generated local tarballs are recognised and only require their
     documented generator/companion VERSIONS file);
  2. every file installed via `install ... "$srcdir"/NAME` also exists;
  3. no proprietary binary is tracked in the packaging trees (ELF, ZIP,
     Android boot images, firmware extensions, tarballs);
  4. manifests/firmware-subsystems.lock is valid JSON with unique destinations
     and well-formed sha256 values (UNKNOWN allowed);
  5. udev rules / OpenRC initd / shell scripts have the expected shape, and all
     text files use LF endings;
  6. Python scripts compile (`py_compile`) and shell scripts pass `sh -n` when
     a shell is available (skipped otherwise, reported).

Usage:
    python3 tools/userspace/check-packaging.py [--root DIR] [--verbose]

Exit code 0 = all checks passed, 1 = at least one failure.
"""

import argparse
import fnmatch
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

PACKAGE_DIRS = [
    "packaging/device-oneplus-guacamoleb",
    "packaging/firmware-oneplus-guacamoleb",
]
GENERATED_TARBALLS = {
    "guacamoleb-sensors-*.tar.gz": "tools/firmware/extract-subsystem-firmware.py",
    "firmware-oneplus-guacamoleb-*.tar.gz": "tools/firmware/extract-subsystem-firmware.py",
}
BINARY_EXTS = {
    ".img", ".bin", ".mbn", ".mdt", ".elf", ".so", ".apk", ".zip",
    ".tar", ".gz", ".xz", ".bz2", ".tlv", ".cnt", ".jsn", ".dtb", ".dtbo",
    ".elf.gz",
}
BINARY_EXT_RE = re.compile(r"\.b[0-9]{2}$")
BINARY_MAGIC = (b"\x7fELF", b"CrAU", b"ANDROID!", b"PK\x03\x04",
                b"\x1f\x8b", b"\xfd7zXZ")
TEXT_EXTS = {
    ".md", ".conf", ".rules", ".initd", ".sh", ".py", ".yaml", ".yml",
    ".example", ".post-install", ".json", ".lock", ".VERSIONS", ".txt",
}
SKIP_DIRS = {".git", "__pycache__", "node_modules"}
SHELL_FILES = (
    "*.sh", "*.initd", "*-openrc.post-install", "guacamoleb-*",
    "sxmo_hook_start.sh.example", "extract-subsystem-firmware.py",
)

failures = []
notes = []
verbose = False


def fail(msg):
    failures.append(msg)
    print("FAIL  " + msg)


def ok(msg):
    print("ok    " + msg)


def note(msg):
    notes.append(msg)
    print("note  " + msg)


def expand(token, pkgname, pkgver, variables=None):
    """Expand the few abuild variables used by these recipes."""
    variables = dict(variables or {})
    variables.update({"pkgname": pkgname, "pkgver": pkgver, "pkgrel": "0"})
    # longest names first so $pkgname-openrc is not clipped at $pkgname
    for name in sorted(variables, key=len, reverse=True):
        token = token.replace("${%s}" % name, variables[name])
        token = token.replace("$" + name, variables[name])
    return token


def parse_apkbuild(path):
    text = open(path, "r", encoding="utf-8").read()
    def var(name):
        m = re.search(r'^%s=(?:"([^"]*)"|(\S+))\s*$' % re.escape(name), text, re.M)
        if not m:
            return ""
        return m.group(1) if m.group(1) is not None else m.group(2)
    pkgname = var("pkgname")
    pkgver = var("pkgver")
    # local helper variables used inside source= (e.g. _sensors=...)
    variables = {}
    for m2 in re.finditer(r'^(_[A-Za-z0-9_]+)="?([^"\s]+)"?\s*$', text, re.M):
        variables[m2.group(1)] = m2.group(2)
    # source= block: from `source="` to the first closing quote at line end.
    m = re.search(r'^source="(.*?)"\s*\n', text, re.M | re.S)
    tokens = []
    if m:
        for line in m.group(1).splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            for tok in line.split():
                tok = expand(tok, pkgname, pkgver, variables)
                if "::" in tok:
                    tok = tok.split("::", 1)[0]
                tokens.append(tok)
    # install references: install -Dm<mode> "$srcdir"/NAME ... (first arg)
    installs = set()
    for m2 in re.finditer(r'install\s+-Dm[0-7]+\s+"?\$srcdir"?/?([A-Za-z0-9_.$@,+-]+)',
                          text):
        name = expand(m2.group(1), pkgname, pkgver, variables).strip("/")
        if name and not name.startswith("-"):
            installs.add(name)
    return {
        "path": path,
        "text": text,
        "pkgname": pkgname,
        "pkgver": pkgver,
        "source": tokens,
        "installs": installs,
    }


def is_generated(tok):
    base = os.path.basename(tok)
    for pat in GENERATED_TARBALLS:
        if fnmatch.fnmatch(base, pat):
            return True
    return False


def generated_documented(package_dir, tok):
    base = os.path.basename(tok)
    generator = None
    for pat, gen in GENERATED_TARBALLS.items():
        if fnmatch.fnmatch(base, pat):
            generator = gen
    if not generator:
        return False
    # The package README must name the generator, and a .VERSIONS companion
    # must exist for the expected filenames (untracked tarball).
    readme = os.path.join(package_dir, "README.md")
    named = False
    if os.path.isfile(readme):
        named = generator in open(readme, "r", encoding="utf-8").read()
    stem = base[:-len(".tar.gz")]
    versions = [f for f in os.listdir(package_dir)
                if f.startswith(stem.split("-20")[0]) or f == "VERSIONS"]
    return named, bool(versions)


def check_sources(root):
    print("\n== APKBUILD source references ==")
    for rel in PACKAGE_DIRS:
        pdir = os.path.join(root, rel)
        apk = os.path.join(pdir, "APKBUILD")
        if not os.path.isfile(apk):
            fail("missing APKBUILD: " + rel)
            continue
        info = parse_apkbuild(apk)
        if not info["pkgname"]:
            fail("%s: cannot parse pkgname" % rel)
            continue
        resolved = []
        for tok in info["source"]:
            if "://" in tok:
                fail("%s: remote source not allowed (offline build): %s"
                     % (rel, tok))
                continue
            p = os.path.join(pdir, tok)
            if os.path.isfile(p):
                resolved.append(tok)
                continue
            if is_generated(tok):
                named, has_versions = generated_documented(pdir, tok)
                if not named:
                    fail("%s: generated source %s but README does not name its "
                         "generator" % (rel, tok))
                elif not has_versions:
                    fail("%s: generated source %s has no VERSIONS companion"
                         % (rel, tok))
                else:
                    ok("%s: generated source %s (documented, no binary tracked)"
                       % (rel, tok))
                continue
            fail("%s: source %s missing from %s" % (rel, tok, rel))
        for name in sorted(info["installs"]):
            if is_generated(name) or name.startswith(("$", "${")):
                continue
            if not os.path.isfile(os.path.join(pdir, name)):
                fail("%s: install references missing file %s" % (rel, name))
        ok("%s: %d source files resolved (%s)" %
           (rel, len(resolved), info["pkgname"]))


def walk_files(root, top):
    base = os.path.join(root, top)
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            yield os.path.join(dirpath, name)


def check_binaries(root):
    print("\n== proprietary/binary files tracked in packaging ==")
    bad = 0
    for top in PACKAGE_DIRS + ["tools/firmware", "tools/userspace"]:
        if not os.path.isdir(os.path.join(root, top)):
            continue
        for path in walk_files(root, top):
            rel = os.path.relpath(path, root).replace("\\", "/")
            ext = os.path.splitext(path)[1].lower()
            if ext in BINARY_EXTS or BINARY_EXT_RE.search(path):
                fail("binary-looking file tracked: " + rel)
                bad += 1
                continue
            try:
                magic = open(path, "rb").read(8)
            except OSError:
                continue
            if any(magic.startswith(m) for m in BINARY_MAGIC):
                fail("binary magic in tracked file: " + rel)
                bad += 1
    if not bad:
        ok("no proprietary binaries tracked in packaging/tools")


def check_manifest(root):
    print("\n== firmware-subsystems.lock ==")
    path = os.path.join(root, "manifests", "firmware-subsystems.lock")
    if not os.path.isfile(path):
        fail("missing manifests/firmware-subsystems.lock")
        return
    try:
        doc = json.load(open(path, "r", encoding="utf-8"))
    except json.JSONDecodeError as exc:
        fail("manifest is not valid JSON: %s" % exc)
        return
    for key in ("schema", "device", "files", "subsystems"):
        if key not in doc:
            fail("manifest missing key: " + key)
    seen = {}
    bad_hash = 0
    for e in doc.get("files", []):
        dest = e.get("destination")
        if not dest:
            fail("manifest file entry without destination: %r" % (e,))
            continue
        if dest in seen:
            fail("manifest duplicate destination: " + dest)
        seen[dest] = e
        h = e.get("sha256")
        if h not in (None, "UNKNOWN") and not re.fullmatch(r"[0-9a-f]{64}", h):
            fail("manifest bad sha256 for %s: %r" % (dest, h))
            bad_hash += 1
    if not bad_hash and seen:
        known = sum(1 for e in seen.values() if e.get("sha256") != "UNKNOWN")
        ok("manifest: %d destinations, %d with known sha256, %d unknown"
           % (len(seen), known, len(seen) - known))


def check_text(root):
    print("\n== line endings / rule / initd shape ==")
    texts = []
    for top in PACKAGE_DIRS + ["tools/firmware", "tools/userspace",
                               "docs/userspace"]:
        if not os.path.isdir(os.path.join(root, top)):
            continue
        for path in walk_files(root, top):
            texts.append(path)
    # Only the manifest this work owns (do not reformat pre-existing files).
    lock = os.path.join(root, "manifests", "firmware-subsystems.lock")
    if os.path.isfile(lock):
        texts.append(lock)
    crlf = 0
    rules = 0
    initds = 0
    for path in texts:
        rel = os.path.relpath(path, root).replace("\\", "/")
        ext = os.path.splitext(path)[1].lower()
        name = os.path.basename(path)
        try:
            blob = open(path, "rb").read()
        except OSError:
            continue
        if b"\r\n" in blob:
            fail("CRLF line endings: " + rel)
            crlf += 1
        if path.endswith(".rules"):
            rules += 1
            for ln in blob.decode("utf-8", "replace").splitlines():
                s = ln.strip()
                if not s or s.startswith("#"):
                    continue
                if not re.match(r'^(SUBSYSTEM|ACTION|KERNEL|ENV|TAG|RUN|ATTRS|'
                                r'DRIVERS|MODALIAS|PROGRAM|IMPORT|GOTO|LABEL)', s):
                    fail("%s: unexpected udev rule line: %s" % (rel, s))
        if path.endswith(".initd"):
            initds += 1
            txt = blob.decode("utf-8", "replace")
            if not txt.startswith("#!/sbin/openrc-run"):
                fail("%s: missing #!/sbin/openrc-run" % rel)
            for fn in ("depend()", "start()"):
                if fn not in txt:
                    fail("%s: missing %s" % (rel, fn))
        if "." not in name and name in ("guacamoleb-sensors-registry",
                                        "guacamoleb-sensor-chain",
                                        "guacamoleb-modem-status",
                                        "guacamoleb-autorotate",
                                        "guacamoleb-autobrightness"):
            if not blob.startswith(b"#!/bin/sh"):
                fail("%s: missing #!/bin/sh" % rel)
    if not crlf:
        ok("%d text files use LF endings" % len(texts))
    ok("%d udev rule files checked, %d OpenRC initd files checked"
       % (rules, initds))


def check_python(root):
    print("\n== python compile ==")
    scripts = [
        "tools/firmware/extract-subsystem-firmware.py",
        "tools/userspace/check-packaging.py",
    ]
    for rel in scripts:
        path = os.path.join(root, rel)
        if not os.path.isfile(path):
            fail("missing script: " + rel)
            continue
        r = subprocess.run([sys.executable, "-m", "py_compile", path],
                           capture_output=True, text=True)
        if r.returncode != 0:
            fail("%s: py_compile failed: %s" % (rel, r.stderr.strip()))
        else:
            ok(rel + ": py_compile")
    # remove __pycache__ produced next to the scripts
    for rel in scripts:
        cache = os.path.join(os.path.dirname(os.path.join(root, rel)), "__pycache__")
        if os.path.isdir(cache):
            shutil.rmtree(cache, ignore_errors=True)


def find_shell():
    for cand in ("sh", "bash", "dash"):
        p = shutil.which(cand)
        if p:
            return p
    return None


def docker_available(image):
    """True when the docker CLI exists and the requested image is present
    locally (never pulls: an offline check must not need the network)."""
    if not shutil.which("docker"):
        return False
    try:
        r = subprocess.run(["docker", "image", "inspect", image],
                           capture_output=True, text=True, timeout=30)
    except Exception:  # noqa: BLE001 - docker daemon may be down
        return False
    return r.returncode == 0


def check_shell(root):
    print("\n== shell syntax ==")
    image = os.environ.get("CHECK_PACKAGING_IMAGE", "pmos-kbuild:7.0")
    if os.name == "nt" and not os.environ.get("CHECK_PACKAGING_WSL") \
            and not docker_available(image):
        note("Windows host: no POSIX shell and no local %r image; shell syntax "
             "check skipped (start Docker and pull/build the image, or run this "
             "script inside the build container)" % image)
        return
    shell = find_shell()
    if os.name == "nt" and not os.environ.get("CHECK_PACKAGING_WSL"):
        shell = None  # never use a Windows .exe shim; use docker instead
    files = []
    # APKBUILDs are bash scripts too: bash -n catches quoting/function errors.
    for top in PACKAGE_DIRS:
        apk = os.path.join(root, top, "APKBUILD")
        if os.path.isfile(apk):
            files.append(apk)
    for top in PACKAGE_DIRS:
        for path in walk_files(root, top):
            name = os.path.basename(path)
            if (name.endswith((".initd", ".sh", ".post-install"))
                    or name in ("guacamoleb-sensors-registry",
                                "guacamoleb-sensor-chain",
                                "guacamoleb-modem-status",
                                "guacamoleb-autorotate",
                                "guacamoleb-autobrightness")
                    or name.endswith(".example")):
                files.append(path)
    rels = [os.path.relpath(p, root).replace("\\", "/") for p in files]
    if shell:
        for rel in rels:
            r = subprocess.run([shell, "-n", os.path.join(root, rel)],
                               capture_output=True, text=True, timeout=60)
            if r.returncode != 0:
                fail("%s: sh -n failed: %s" % (rel, r.stderr.strip()))
            elif verbose:
                ok(rel + ": shell syntax")
    else:
        # One container start for all files; bash -n is CPU-free and does not
        # interfere with a parallel kernel build beyond a container start.
        script = ('fails=0; for f in "$@"; do bash -n "$f" || '
                  '{ echo "BASH_N_FAIL $f"; fails=1; }; done; exit $fails')
        cmd = ["docker", "run", "--rm", "-v", "%s:/w" % os.path.abspath(root),
               "-w", "/w", image, "bash", "-c", script, "bash"] + rels
        log_msg = "docker %s bash -n (%d files)" % (image, len(rels))
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
        except Exception as exc:  # noqa: BLE001 - report and continue
            fail("shell syntax check could not run in docker: %s" % exc)
            return
        if r.returncode != 0:
            bad = [ln for ln in (r.stdout + r.stderr).splitlines()
                   if ln.startswith("BASH_N_FAIL")]
            for line in bad:
                fail(line.replace("BASH_N_FAIL ", "") + ": bash -n failed")
            if not bad:
                fail("docker bash -n failed: %s" % (r.stderr.strip()[-400:]))
        else:
            ok(log_msg)
    ok("%d shell files checked" % len(files))


def check_names(root):
    print("\n== package naming sanity ==")
    dev = os.path.join(root, PACKAGE_DIRS[0])
    if not os.path.isdir(dev):
        return
    apk = parse_apkbuild(os.path.join(dev, "APKBUILD"))
    if apk["pkgname"] != "device-oneplus-guacamoleb":
        fail("device APKBUILD pkgname is %r" % apk["pkgname"])
    else:
        ok("device package name and dir agree")
    fw = parse_apkbuild(os.path.join(root, PACKAGE_DIRS[1], "APKBUILD"))
    if fw["pkgname"] != "firmware-oneplus-guacamoleb":
        fail("firmware APKBUILD pkgname is %r" % fw["pkgname"])
    else:
        ok("firmware package name and dir agree")
    # sensor tarball version must match what the extractor produces for the
    # OTA documented in the device README (guacamoleb-sensors-<ota date>).
    m = re.search(r'_sensors="([^"]+)"', apk["text"])
    readme = open(os.path.join(dev, "README.md"), encoding="utf-8").read()
    if m:
        if m.group(1) not in readme:
            note("sensor tarball name %s not mentioned in README (extractor "
                 "default is guacamoleb-sensors-<OTA date>)" % m.group(1))
        else:
            ok("sensor tarball name matches README")


def main():
    global verbose
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", default=None)
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()
    verbose = args.verbose
    root = args.root or os.path.abspath(os.path.join(os.path.dirname(__file__),
                                                     "..", ".."))
    print("check-packaging: root=%s" % root)
    check_sources(root)
    check_binaries(root)
    check_manifest(root)
    check_text(root)
    check_python(root)
    check_shell(root)
    check_names(root)
    print("\n== summary ==")
    if failures:
        print("FAILED: %d problem(s)" % len(failures))
        for f in failures:
            print("  - " + f)
        return 1
    if notes:
        print("PASS with %d note(s):" % len(notes))
        for n in notes:
            print("  - " + n)
    else:
        print("PASS: all checks green")
    return 0


if __name__ == "__main__":
    sys.exit(main())
