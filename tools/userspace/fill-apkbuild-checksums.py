#!/usr/bin/env python3
"""Fill (or refresh) the sha512sums variable of a local APKBUILD.

pmbootstrap normally does this with `pmbootstrap checksum`, which needs network
and a working pmaports checkout. For the locally generated firmware/sensor
tarballs in this repository the inputs are all beside the APKBUILD, so the sums
can be produced offline and reproducibly.

Usage:
    fill-apkbuild-checksums.py PACKAGE_DIR [PACKAGE_DIR ...]

The script parses pkgname/pkgver and simple `_var="..."` helpers, expands
$pkgname/$pkgver/$_var (including the `$pkgname-openrc` form used by pmOS
device packages), hashes every file listed in `source="..."` and rewrites the
`sha512sums="..."` block. Missing sources are reported and make the run fail.
"""

import hashlib
import os
import re
import sys

VAR_RE = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*)=(?:"([^"]*)"|([^\s#]+))', re.M)
SOURCE_RE = re.compile(r'^source="(.*?)"', re.M | re.S)
SUMS_RE = re.compile(r'^sha512sums="(.*?)"', re.M | re.S)


def sha512(path):
    h = hashlib.sha512()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def expand(token, variables):
    def repl(match):
        name = match.group(1)
        if name in variables:
            return variables[name]
        return ""
    token = re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}", repl, token)
    token = re.sub(r"\$([A-Za-z_][A-Za-z0-9_]*)", repl, token)
    return token


def process(pkgdir):
    apkbuild = os.path.join(pkgdir, "APKBUILD")
    if not os.path.isfile(apkbuild):
        raise SystemExit("no APKBUILD in %s" % pkgdir)
    text = open(apkbuild, "r", encoding="utf-8").read()
    variables = {"startdir": pkgdir}
    for mo in VAR_RE.finditer(text):
        name = mo.group(1)
        value = mo.group(2) if mo.group(2) is not None else mo.group(3)
        variables.setdefault(name, expand(value, variables))
    if "pkgname" not in variables or "pkgver" not in variables:
        raise SystemExit("%s: pkgname/pkgver not found" % apkbuild)

    match = SOURCE_RE.search(text)
    if not match:
        raise SystemExit("%s: no source= block" % apkbuild)
    tokens = [t for t in match.group(1).split() if t]
    files = [expand(t, variables) for t in tokens]
    files = [f for f in files if not f.startswith("http://") and not f.startswith("https://")]

    missing, lines = [], []
    for name in files:
        path = os.path.join(pkgdir, name)
        if not os.path.isfile(path):
            missing.append(name)
            continue
        lines.append("%s  %s" % (sha512(path), name))
    if missing:
        for name in missing:
            print("MISSING %s" % name)
        raise SystemExit("%s: %d source file(s) missing" % (pkgdir, len(missing)))

    block = 'sha512sums="\n' + "\n".join(lines) + '\n"'
    if SUMS_RE.search(text):
        text = SUMS_RE.sub(lambda _m: block, text)
    else:
        text = text.rstrip("\n") + "\n\n" + block + "\n"
    tmp = apkbuild + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(text if text.endswith("\n") else text + "\n")
    os.replace(tmp, apkbuild)
    print("%s: %d source hashes written" % (pkgsdir_name(pkgdir), len(lines)))


def pkgsdir_name(pkgdir):
    return os.path.basename(os.path.normpath(pkgdir))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    for d in sys.argv[1:]:
        process(d)
