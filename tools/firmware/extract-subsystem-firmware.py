#!/usr/bin/env python3
"""Extract OnePlus 7 (GM1901/guacamoleb) subsystem firmware and sensor data
from a LineageOS (or OxygenOS) full-OTA payload, for the userspace packages
`packaging/firmware-oneplus-guacamoleb` and
`packaging/device-oneplus-guacamoleb`.

WHAT IT PRODUCES
  --firmware-only : firmware-oneplus-guacamoleb-<build>.tar.gz containing
      qcom/sm8150/oneplus7/{adsp,slpi,cdsp}.mdt + .bNN + squashed .mbn,
      qcom/sm8150/oneplus7/ipa_fws.mbn (from vendor /firmware/ipa_fws.elf),
      qcom/sm8150/oneplus7/*.jsn (PD maps for the in-kernel qcom_pd_mapper)
  --sensors-only  : guacamoleb-sensors-<build>.tar.gz containing
      sensors/config/*.json + sensors/sns_reg.conf (vendor partition)
      sdsp/* (dsp partition; FastRPC/CHRE libraries loaded into the SLPI)
      registry-default/registry/* only with --persist-dump (see below)
  default         : both tarballs, plus a JSON manifest of every file and hash.

WHY NOT REIMPLEMENT THE PAYLOAD READER
  The project already carries a stdlib-only A/B payload extractor in the
  reference port checkout:
      artifacts/ksrc/tmp/github/oneplus7-postmarketos/tools/payload_extract.py
  (referenced as /root/port/tools/payload_extract.py in tools/firmware/README.md
  and in docs/phase2-wifi-firmware.md). This script invokes that file instead of
  duplicating it. Locate it with --payload-extract or $PORT_PAYLOAD_EXTRACT; the
  known repository paths are tried automatically.

READ-ONLY AND OFFLINE BY CONSTRUCTION
  * The OTA zip is opened read-only and never modified.
  * The FAT partition images are read with `mcopy` (mtools) and the ext4 vendor
    image with `debugfs` (e2fsprogs). Neither tool mounts anything, so no kernel
    filesystem driver can write to the image; nothing is ever mounted rw.
  * Every partition image is hashed (sha256) and only regular files are copied.
  * All intermediate files live in a temporary directory that is removed at
    exit; only --out receives outputs.
  * No network access is performed.

REQUIREMENTS (Linux container, e.g. the pmos-build image)
  python3 >= 3.8, mcopy (mtools), debugfs (e2fsprogs), and the reference
  payload_extract.py. Nothing is installed by this script.

USAGE
  extract-subsystem-firmware.py <ota.zip> [<ota2.zip> ...] --out DIR
      [--firmware-only | --sensors-only] [--include-modem] [--include-wlan]
      [--persist-dump DIR] [--payload-extract PATH] [--build-label LABEL]
      [--manifest FILE] [--lock manifests/firmware-subsystems.lock] [--keep]

  # verified Wi-Fi/modem firmware is NOT taken from the LineageOS OTA by
  # default: the OOS 11 modem (artifacts/firmware/guacamoleb-bundle) is the
  # booting set, while the OOS12/LineageOS modem spans 160 MiB and does not fit
  # the 150 MiB mpss_mem. Use --include-modem only for inspection.
"""

import argparse
import datetime
import gzip
import hashlib
import io
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tarfile
import tempfile
import zipfile

FW_SUBDIR = "qcom/sm8150/oneplus7"
SENSOR_DEST = "/usr/share/qcom/sm8150/oneplus/guacamoleb/"

# Partition names used by the full-OTA payload (payload.bin manifest).
PART_MODEM = "modem"
PART_DSP = "dsp"
PART_VENDOR = "vendor"
PART_BLUETOOTH = "bluetooth"

# Files taken from the modem partition (PIL/DSP images + PD maps).
DSP_IMAGES = ("adsp", "slpi", "cdsp")
# PD maps that belong to the DSP images installed above. modemr/modemuw are
# excluded by default because the modem firmware is not taken from the OTA (the
# verified OOS 11 modem has its own maps in artifacts/firmware/guacamoleb-bundle);
# they are added with --include-modem so generation never mixes.
DSP_JSONS = ("adspr.jsn", "adspua.jsn", "cdspr.jsn", "slpir.jsn", "slpius.jsn")
MODEM_JSONS = ("modemr.jsn", "modemuw.jsn")
MODEM_FILES_RE = re.compile(r"^modem\.(mdt|b[0-9]{2})$")
PD_JSON_RE = re.compile(r"^[a-z]+[ru][a-z]?\.jsn$")

KNOWN_PAYLOAD_PATHS = (
    "artifacts/ksrc/tmp/github/oneplus7-postmarketos/tools/payload_extract.py",
    "artifacts/ksrc/tmp/github/guacamole_nura/tools/payload_extract.py",
    "/root/port/tools/payload_extract.py",
    "tools/payload_extract.py",
)

VERSION_RE = re.compile(rb"QC_IMAGE_VERSION_STRING=([\x21-\x7e]+)")


def log(msg):
    print("[extract-subsystem-firmware] %s" % msg, flush=True)


def die(msg):
    print("[extract-subsystem-firmware] ERROR: %s" % msg, file=sys.stderr)
    raise SystemExit(1)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def find_payload_extract(explicit, repo_root):
    if explicit:
        if not os.path.isfile(explicit):
            die("--payload-extract does not exist: %s" % explicit)
        return os.path.abspath(explicit)
    env = os.environ.get("PORT_PAYLOAD_EXTRACT")
    if env and os.path.isfile(env):
        return os.path.abspath(env)
    for rel in KNOWN_PAYLOAD_PATHS:
        cand = os.path.join(repo_root, rel) if not os.path.isabs(rel) else rel
        if os.path.isfile(cand):
            return os.path.abspath(cand)
    die("payload_extract.py not found. Pass --payload-extract PATH (the\n"
        "reference port's stdlib-only extractor, normally\n"
        "artifacts/ksrc/tmp/github/oneplus7-postmarketos/tools/payload_extract.py\n"
        "or /root/port/tools/payload_extract.py in the build container).")


def which_required(tools):
    """Return the set of tools that are missing (some have pure-Python
    fallbacks; the caller decides what is actually required)."""
    return {t for t in tools if shutil.which(t) is None}


# ---------------------------------------------------------------------------
# Read-only FAT12/16/32 reader.
#
# Used when mtools (`mcopy`) is not installed, so the extractor also runs on a
# plain Python host. It only reads the image; it never writes or mounts it.
# ---------------------------------------------------------------------------

FAT_ATTR_DIR = 0x10
FAT_ATTR_VOLUME = 0x08
FAT_ATTR_LFN = 0x0F


def _u16(b, off):
    return struct.unpack_from("<H", b, off)[0]


def _u32(b, off):
    return struct.unpack_from("<I", b, off)[0]


class FatImage:
    def __init__(self, path):
        self.f = open(path, "rb")
        self.f.seek(0)
        bs = self.f.read(512)
        if bs[510:512] != b"\x55\xaa":
            die("%s is not a FAT image (no 0x55aa signature)" % path)
        self.bps = _u16(bs, 11)
        self.spc = bs[13]
        self.reserved = _u16(bs, 14)
        self.nfats = bs[16]
        self.root_entries = _u16(bs, 17)
        self.total_sectors16 = _u16(bs, 19)
        self.total_sectors32 = _u32(bs, 32)
        self.fat_size16 = _u16(bs, 22)
        self.fat_size32 = _u32(bs, 36)
        self.root_cluster = _u32(bs, 44)
        if self.bps not in (512, 1024, 2048, 4096):
            die("%s: unsupported FAT sector size %d" % (path, self.bps))
        if not self.spc:
            die("%s: invalid sectors-per-cluster 0" % path)
        self.cluster_size = self.bps * self.spc
        total = self.total_sectors16 or self.total_sectors32
        self.fat_size = self.fat_size16 or self.fat_size32
        if not self.fat_size:
            die("%s: invalid FAT size 0" % path)
        self.fat_offset = self.reserved * self.bps
        self.root_dir_sectors = ((self.root_entries * 32) + self.bps - 1) // self.bps
        self.root_offset = self.fat_offset + self.nfats * self.fat_size * self.bps
        self.root_dir_bytes = self.root_dir_sectors * self.bps
        self.data_offset = self.root_offset + self.root_dir_bytes
        data_sectors = total - (self.reserved + self.nfats * self.fat_size +
                                self.root_dir_sectors)
        clusters = data_sectors // self.spc
        # FAT type is defined by the cluster count, not by the FAT32 fields.
        if clusters >= 65525:
            self.fat_type = 32
        elif clusters >= 4085:
            self.fat_type = 16
        else:
            die("%s: FAT12 images are not supported" % path)
        self.f.seek(self.fat_offset)
        self.fat_bytes = self.f.read(self.fat_size * self.bps)

    def _next_cluster(self, cluster):
        if self.fat_type == 32:
            off = cluster * 4
            val = _u32(self.fat_bytes, off) & 0x0FFFFFFF
            return None if val >= 0x0FFFFFF8 else val
        off = cluster * 2
        val = _u16(self.fat_bytes, off)
        return None if val >= 0xFFF8 else val

    def _cluster_data(self, cluster):
        off = self.data_offset + (cluster - 2) * self.cluster_size
        self.f.seek(off)
        return self.f.read(self.cluster_size)

    def _chain(self, cluster):
        seen = set()
        while cluster is not None and cluster not in seen:
            seen.add(cluster)
            yield self._cluster_data(cluster)
            cluster = self._next_cluster(cluster)

    def _read_dir(self, cluster=None):
        if cluster is None:
            self.f.seek(self.root_offset)
            data = self.f.read(self.root_dir_bytes)
        else:
            data = b"".join(self._chain(cluster))
        entries = []
        lfn = ""
        for i in range(0, len(data) - 31, 32):
            raw = data[i:i + 32]
            if raw[0] == 0x00:
                break
            if raw[0] == 0xE5:
                lfn = ""
                continue
            attr = raw[11]
            if attr == FAT_ATTR_LFN:
                # long file name fragment: 5 chars at 1, 6 at 14, 2 at 28
                chars = raw[1:11] + raw[14:26] + raw[28:32]
                part = ""
                for j in range(0, len(chars), 2):
                    ch = struct.unpack_from("<H", chars, j)[0]
                    if ch in (0x0000, 0xFFFF):
                        continue
                    part += chr(ch)
                lfn = part + lfn
                continue
            if attr & FAT_ATTR_VOLUME:
                lfn = ""
                continue
            start = _u16(raw, 26)
            size = _u32(raw, 28)
            if self.fat_type == 32:
                start = (start << 16) | _u16(raw, 20)
            short = raw[0:8].decode("latin-1").rstrip()
            ext = raw[8:11].decode("latin-1").rstrip()
            name = lfn if lfn else (short + ("." + ext if ext else ""))
            lfn = ""
            if name in (".", ".."):
                continue
            entries.append({
                "name": name,
                "attr": attr,
                "cluster": start,
                "size": size,
            })
        return entries

    def _path_entries(self, path):
        parts = [p for p in path.replace("\\", "/").split("/") if p]
        cluster = None if self.fat_type != 32 else self.root_cluster
        entries = self._read_dir(cluster)
        for idx, want in enumerate(parts):
            match = None
            for e in entries:
                if e["name"].lower() == want.lower():
                    match = e
                    break
            if not match:
                return None, None
            if idx == len(parts) - 1:
                return match, entries
            if not (match["attr"] & FAT_ATTR_DIR):
                return None, entries
            entries = self._read_dir(match["cluster"])
        return None, entries

    def copy_tree(self, remote_dir, dest):
        """Copy remote_dir recursively into dest/<basename(remote_dir)>."""
        os.makedirs(dest, exist_ok=True)
        base = os.path.basename(remote_dir.rstrip("/"))
        target = os.path.join(dest, base)
        os.makedirs(target, exist_ok=True)
        self._copy_entries(remote_dir, target)
        return target

    def _copy_entries(self, remote_dir, target):
        match, _ = self._path_entries(remote_dir)
        if match is None and remote_dir.strip("/") == "":
            entries = self._read_dir(None)
        elif match is None:
            die("FAT path not found: %s" % remote_dir)
        else:
            entries = self._read_dir(match["cluster"])
        for e in entries:
            out = os.path.join(target, e["name"])
            if e["attr"] & FAT_ATTR_DIR:
                os.makedirs(out, exist_ok=True)
                self._copy_cluster(e["cluster"], out)
            else:
                data = b"".join(self._chain(e["cluster"]))[:e["size"]]
                with open(out, "wb") as f:
                    f.write(data)

    def _copy_cluster(self, cluster, target):
        for e in self._read_dir(cluster):
            out = os.path.join(target, e["name"])
            if e["attr"] & FAT_ATTR_DIR:
                os.makedirs(out, exist_ok=True)
                self._copy_cluster(e["cluster"], out)
            else:
                data = b"".join(self._chain(e["cluster"]))[:e["size"]]
                with open(out, "wb") as f:
                    f.write(data)

    def close(self):
        self.f.close()


def fat_tree(image, remote, dest, have_mcopy):
    """Read a directory from a FAT image, with mtools or the Python fallback."""
    if have_mcopy:
        return mcopy_tree(image, remote, dest)
    log("mcopy not found; using the built-in read-only FAT parser for %s"
        % os.path.basename(image))
    img = FatImage(image)
    try:
        return img.copy_tree(remote, dest)
    finally:
        img.close()


def is_ext4(path):
    """True when the image carries an ext2/3/4 superblock magic (0xEF53)."""
    try:
        with open(path, "rb") as f:
            f.seek(0x438)
            return f.read(2) == b"\x53\xef"
    except OSError:
        return False


def image_tree(image, remote, dest, have_mcopy, have_debugfs):
    """Read one directory from a partition image whether it is FAT or ext4.

    LineageOS 12-era dsp.img is ext4 while the modem.img is FAT; older
    OxygenOS dsp images were FAT. Detect instead of assuming.
    """
    if is_ext4(image):
        if not have_debugfs:
            log("WARN: %s is ext4 and debugfs is missing; skipping %s"
                % (os.path.basename(image), remote))
            return dest
        debugfs_rdump(image, "/" + remote.lstrip("/"), dest)
        return dest
    return fat_tree(image, remote, dest, have_mcopy)


def run(cmd, **kw):
    log("+ " + " ".join(cmd))
    return subprocess.run(cmd, check=True, **kw)


def extract_partitions(payload_extract, ota, tmpdir, parts):
    """Run the reference payload extractor for the requested partitions."""
    out = os.path.join(tmpdir, "partitions")
    os.makedirs(out, exist_ok=True)
    cmd = [sys.executable, payload_extract, ota, out] + list(parts)
    log("extracting partitions from %s: %s" % (os.path.basename(ota), " ".join(parts)))
    run(cmd)
    images = {}
    for p in parts:
        img = os.path.join(out, p + ".img")
        if not os.path.isfile(img):
            die("partition %r was not produced by payload_extract (incremental "
                "OTA?)" % p)
        images[p] = img
    return images


def mcopy_tree(image, remote, dest):
    """Read one directory from a FAT image with mtools (read-only).

    Returns the directory mcopy created inside dest (mcopy preserves the
    basename of the remote directory). mtools requires the image path to be
    prefixed with ``::`` (e.g. ``::/image``); without it mcopy treats the
    argument as a host file and fails with "No such file or directory".
    """
    os.makedirs(dest, exist_ok=True)
    remote = remote if remote.startswith("::") else "::" + remote.lstrip("/")
    run(["mcopy", "-s", "-n", "-i", image, remote, dest])
    base = os.path.basename(remote[2:].rstrip("/"))
    copied = os.path.join(dest, base)
    return copied if os.path.isdir(copied) else dest


def debugfs_dump(image, remote_file, dest_file):
    """Read one file from an ext4 image with debugfs (read-only)."""
    os.makedirs(os.path.dirname(dest_file), exist_ok=True)
    run(["debugfs", "-R", "dump %s %s" % (remote_file, dest_file), image],
        capture_output=True)
    if not os.path.isfile(dest_file):
        return False
    return True


def debugfs_rdump(image, remote_dir, dest_dir):
    """Recursively read a directory from an ext4 image with debugfs (read-only)."""
    os.makedirs(dest_dir, exist_ok=True)
    run(["debugfs", "-R", "rdump %s %s" % (remote_dir, dest_dir), image],
        capture_output=True)


def find_files(root, patterns):
    out = []
    for dirpath, _dirnames, filenames in os.walk(root):
        for name in filenames:
            if any(re.match(p, name) for p in patterns):
                out.append(os.path.join(dirpath, name))
    return sorted(out)


def squash_pil(mdt_path):
    """Merge a split-PIL .mdt ELF image into a single signed .mbn buffer.

    Same transformation as pil-squasher: the .mdt is an ELF32 whose program
    headers describe where each .bNN segment is loaded/placed; writing every
    segment at its file offset reproduces the single-file image the PAS loader
    expects for a `firmware-name` ending in .mbn.
    """
    data = open(mdt_path, "rb").read()
    if data[:4] != b"\x7fELF":
        die("%s is not an ELF file" % mdt_path)
    if data[4] != 1:
        die("%s is not ELF32 (class %d); split-PIL on this SoC is ELF32"
            % (mdt_path, data[4]))
    endian = "<" if data[5] == 1 else ">"
    # ELF32: e_phoff u32 @0x1C, e_phentsize u16 @0x2A, e_phnum u16 @0x2C.
    e_phoff = struct.unpack_from(endian + "I", data, 0x1C)[0]
    e_phentsize = struct.unpack_from(endian + "H", data, 0x2A)[0]
    e_phnum = struct.unpack_from(endian + "H", data, 0x2C)[0]
    if not e_phnum or not e_phoff or e_phentsize < 32:
        die("%s has no usable program headers (phoff=%d phentsize=%d phnum=%d)"
            % (mdt_path, e_phoff, e_phentsize, e_phnum))
    segments = []
    size = 0
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        (p_type, p_offset, _vaddr, _paddr, p_filesz, _memsz) = \
            struct.unpack_from(endian + "6I", data, off)
        if p_type == 0 or p_filesz == 0:
            continue
        seg = data[p_offset:p_offset + p_filesz]
        segments.append((p_offset, seg))
        size = max(size, p_offset + p_filesz)
    out = bytearray(size)
    for p_offset, seg in segments:
        out[p_offset:p_offset + len(seg)] = seg
    return bytes(out)


# Split-PIL images do not reliably put QC_IMAGE_VERSION_STRING= in the .mdt;
# the version often appears in one of the segments as a bare image string, e.g.
# ADSP.HT.5.0.1-00196-SM8150-1 / SLPI.HY.2.2-00121-SM8150AZL-1.
VERSION_BARE_RE = re.compile(
    rb"\b(?:ADSP|SLPI|CDSP|MPSS|WLAN|BTFM|VENUS|IPA|NPU)\.[A-Z0-9._-]{4,80}")


def version_string(path):
    try:
        blob = open(path, "rb").read()
    except OSError:
        return None
    m = VERSION_RE.search(blob)
    if m:
        return m.group(1).decode("ascii", "replace")
    m = VERSION_BARE_RE.search(blob)
    return m.group(0).decode("ascii", "replace") if m else None


def version_of_group(paths):
    """Scan every file of one split image for the QC version string."""
    for p in paths:
        v = version_string(p)
        if v:
            return v
    return None


def deterministic_tar(top_name, files, out_path, modes=None):
    """Write a deterministic (sorted, mtime 0, uid/gid 0) .tar.gz."""
    modes = modes or {}
    with open(out_path, "wb") as raw:
        with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.PAX_FORMAT) as tar:
                for rel in sorted(files):
                    data = files[rel]
                    ti = tarfile.TarInfo("%s/%s" % (top_name, rel))
                    ti.size = len(data)
                    ti.mtime = 0
                    ti.mode = modes.get(rel, 0o644)
                    ti.uid = ti.gid = 0
                    ti.uname = ti.gname = "root"
                    tar.addfile(ti, io.BytesIO(data))


def read_file(path):
    with open(path, "rb") as f:
        return f.read()


def load_lock(path):
    if not path:
        return {}
    if not os.path.isfile(path):
        die("lock file not found: %s" % path)
    with open(path, "r", encoding="utf-8") as f:
        doc = json.load(f)
    out = {}
    for e in doc.get("files", []):
        if e.get("sha256") and e["sha256"] != "UNKNOWN":
            out[e["destination"]] = e
    return out


def collect_firmware(tmpdir, images, args, manifest, tools):
    """Collect firmware files and return {relpath: bytes} for the tarball."""
    have_mcopy = "mcopy" not in tools
    have_debugfs = "debugfs" not in tools
    files = {}
    modes = {}
    fwdir = os.path.join(tmpdir, "firmware-tree")
    os.makedirs(fwdir, exist_ok=True)
    qdir = os.path.join(fwdir, FW_SUBDIR)
    os.makedirs(qdir, exist_ok=True)

    # ---- modem partition: DSP images + PD maps -------------------------
    if PART_MODEM in images:
        src = fat_tree(images[PART_MODEM], "image", os.path.join(tmpdir, "modem"),
                       have_mcopy)
        # FAT 8.3 names on this partition are UPPERCASE (no LFN). Match
        # everything case-insensitively and install the Linux lowercase name
        # the kernel and pd-mapper expect.
        low = {n.lower(): n for n in os.listdir(src)}
        names = sorted(low)
        found = sorted(n for n in names if MODEM_FILES_RE.match(n))
        if "modem.mbn" in names:
            found.append("modem.mbn")
        if args.include_modem:
            for n in found:
                dest = os.path.join(qdir, n)
                shutil.copyfile(os.path.join(src, low[n]), dest)
                files["%s/%s" % (FW_SUBDIR, n)] = read_file(dest)
                manifest.append(entry_for(dest, "%s/%s" % (FW_SUBDIR, n), args,
                                          "lineage:%s" % PART_MODEM, "modem",
                                          prefix="/lib/firmware/"))
        else:
            log("modem.* found in the %s partition but not installed "
                "(the verified OOS 11 modem is used; pass --include-modem to "
                "include it for inspection)" % PART_MODEM)

        if args.include_wlan and "wlanmdsp.mbn" in names:
            dest = os.path.join(qdir, "wlanmdsp.mbn")
            shutil.copyfile(os.path.join(src, low["wlanmdsp.mbn"]), dest)
            files["%s/wlanmdsp.mbn" % FW_SUBDIR] = read_file(dest)
            manifest.append(entry_for(dest, "%s/wlanmdsp.mbn" % FW_SUBDIR, args,
                                      "lineage:%s" % PART_MODEM, "wlan",
                                      prefix="/lib/firmware/"))

        jsn_wanted = list(DSP_JSONS)
        if args.include_modem:
            jsn_wanted += list(MODEM_JSONS)
        for n in names:
            if n in jsn_wanted:
                dest = os.path.join(qdir, n)
                shutil.copyfile(os.path.join(src, low[n]), dest)
                files["%s/%s" % (FW_SUBDIR, n)] = read_file(dest)
                manifest.append(entry_for(dest, "%s/%s" % (FW_SUBDIR, n), args,
                                          "lineage:%s" % PART_MODEM, "pd-maps",
                                          prefix="/lib/firmware/"))

        for base in DSP_IMAGES:
            mdt_name = low.get(base + ".mdt")
            mbn_name = low.get(base + ".mbn")
            mdt = os.path.join(src, mdt_name) if mdt_name else ""
            mbn = os.path.join(src, mbn_name) if mbn_name else ""
            if not mdt_name:
                # Newer OTA generations ship a single signed .mbn instead of
                # the split-PIL .mdt + .bNN form; install it as-is and let the
                # DT choose the matching firmware-name.
                if mbn_name:
                    dest = os.path.join(qdir, base + ".mbn")
                    shutil.copyfile(mbn, dest)
                    files["%s/%s.mbn" % (FW_SUBDIR, base)] = read_file(dest)
                    manifest.append(entry_for(
                        dest, "%s/%s.mbn" % (FW_SUBDIR, base), args,
                        "lineage:%s" % PART_MODEM, base,
                        prefix="/lib/firmware/"))
                    log("%s: single-file %s.mbn = %d bytes (%s)"
                        % (base, base, os.path.getsize(dest),
                           version_string(mdt) or version_string(mbn)
                           or "version unknown"))
                    continue
                continue
            group_paths = []
            for n in sorted(names):
                if n == base + ".mdt" or re.match(r"^%s\.b[0-9]{2}$" % base, n):
                    dest = os.path.join(qdir, n)
                    shutil.copyfile(os.path.join(src, low[n]), dest)
                    group_paths.append(dest)
                    files["%s/%s" % (FW_SUBDIR, n)] = read_file(dest)
                    manifest.append(entry_for(dest, "%s/%s" % (FW_SUBDIR, n),
                                              args, "lineage:%s" % PART_MODEM,
                                              base, prefix="/lib/firmware/"))
            # single-file form the kernel can load when the DT wants .mbn
            squashed = squash_pil(mdt)
            version = version_of_group(group_paths)
            rel = "%s/%s.mbn" % (FW_SUBDIR, base)
            files[rel] = squashed
            manifest.append({
                "destination": "/lib/firmware/" + rel,
                "sha256": sha256_bytes(squashed),
                "size": len(squashed),
                "source": "lineage:%s:%s.mdt segments" % (PART_MODEM, base),
                "subsystem": base,
                "method": "squash_pil (ELF p_offset walk, pil-squasher layout)",
                "version": version or "UNKNOWN",
                "status": "UNTESTED",
            })
            log("%s: %d split files, squashed %s.mbn = %d bytes (%s)"
                % (base, len([n for n in names if re.match(r'^%s\.' % base, n)]),
                   base, len(squashed), version or "version unknown"))

    # ---- vendor partition: IPA firmware + sensor config -----------------
    if PART_VENDOR in images and have_debugfs:
        vendor = images[PART_VENDOR]
        ipa = os.path.join(tmpdir, "ipa_fws.elf")
        if debugfs_dump(vendor, "/firmware/ipa_fws.elf", ipa):
            data = read_file(ipa)
            if data[:4] != b"\x7fELF":
                die("/firmware/ipa_fws.elf in the vendor partition is not ELF")
            rel = "%s/ipa_fws.mbn" % FW_SUBDIR
            files[rel] = data
            manifest.append({
                "destination": "/lib/firmware/" + rel,
                "sha256": sha256_bytes(data),
                "size": len(data),
                "source": "lineage:vendor:/firmware/ipa_fws.elf",
                "subsystem": "ipa",
                "method": "debugfs dump (renamed to .mbn)",
                "status": "UNTESTED",
            })
            log("ipa_fws.mbn: %d bytes from vendor /firmware/ipa_fws.elf" % len(data))
        else:
            log("WARN: /firmware/ipa_fws.elf not found in the vendor partition")
    elif PART_VENDOR in images:
        log("WARN: debugfs not installed; skipping the vendor partition "
            "(ipa_fws.mbn and sensor config are not extracted). Install "
            "e2fsprogs to get them.")

    return files, modes


def collect_sensors(tmpdir, images, args, manifest, tools):
    """Collect the SSC served-tree data and return {relpath: bytes}."""
    files = {}
    modes = {}
    have_mcopy = "mcopy" not in tools
    have_debugfs = "debugfs" not in tools

    vendor_cfg_dir = os.path.join(tmpdir, "vendor-sensors")
    if PART_VENDOR in images and have_debugfs:
        vendor = images[PART_VENDOR]
        debugfs_rdump(vendor, "/etc/sensors/config", vendor_cfg_dir)
        candidates = find_files(vendor_cfg_dir, (r".*\.json$",))
        if not candidates:
            # rdump may nest the source basename differently across e2fsprogs
            debugfs_rdump(vendor, "/etc/sensors", vendor_cfg_dir + "-all")
            candidates = find_files(vendor_cfg_dir + "-all", (r".*\.json$",))
        if not candidates:
            die("no sensor config JSONs found in the vendor partition "
                "(/etc/sensors/config); wrong OTA or partition?")
        for src in candidates:
            rel = "sensors/config/" + os.path.basename(src)
            files[rel] = read_file(src)
            manifest.append(entry_for(src, rel, args, "lineage:vendor",
                                      "sensors", prefix=SENSOR_DEST))
        log("sensor config: %d JSON files" % len(candidates))

        sns = os.path.join(tmpdir, "sns_reg_config")
        if debugfs_dump(vendor, "/etc/sensors/sns_reg_config", sns):
            files["sensors/sns_reg.conf"] = read_file(sns)
            manifest.append(entry_for(sns, "sensors/sns_reg.conf", args,
                                      "lineage:vendor", "sensors",
                                      prefix=SENSOR_DEST))
            log("sensor registry config: sensors/sns_reg.conf")

    if PART_DSP in images:
        dsp_src = image_tree(images[PART_DSP], "sdsp", os.path.join(tmpdir, "dsp"),
                             have_mcopy, have_debugfs)
        found = sorted(find_files(dsp_src, (r".*",)))
        if not found:
            log("WARN: dsp partition has no /sdsp directory")
        for src in found:
            rel = "sdsp/" + os.path.basename(src)
            files[rel] = read_file(src)
            manifest.append(entry_for(src, rel, args, "lineage:dsp", "sdsp",
                                      prefix=SENSOR_DEST))
        log("sdsp: %d files" % len(found))

    # Optional per-unit factory registry, from an owner-authorized read-only
    # dump (e.g. `debugfs -R "rdump /sensors/registry DIR" persist`). This is
    # NEVER read from the device by this script and never mounted.
    if args.persist_dump:
        root = args.persist_dump
        reg = None
        for cand in (os.path.join(root, "registry"),
                     os.path.join(root, "registry", "registry")):
            if os.path.isdir(cand) and os.listdir(cand):
                reg = cand
                break
        if not reg:
            die("--persist-dump %s does not contain a non-empty registry/ "
                "directory" % root)
        n = 0
        for src in sorted(find_files(reg, (r".*",))):
            rel = "registry-default/registry/" + os.path.relpath(src, reg)
            files[rel] = read_file(src)
            n += 1
        log("registry-default: %d files from --persist-dump" % n)

    return files, modes


def entry_for(path, rel, args, source, subsystem, prefix=""):
    return {
        "destination": prefix + rel,
        "sha256": sha256_file(path),
        "size": os.path.getsize(path),
        "source": source,
        "subsystem": subsystem,
        "status": "UNKNOWN",
        "version": version_string(path) or "UNKNOWN",
    }


def check_lock(manifest, lock):
    """Compare known hashes with the lock; unknown entries are allowed."""
    problems = 0
    for e in manifest:
        if "destination" not in e:
            continue
        known = lock.get(e["destination"])
        if not known:
            continue
        if known["sha256"] != e["sha256"]:
            problems += 1
            log("HASH MISMATCH %s: lock=%s extracted=%s"
                % (e["destination"], known["sha256"], e["sha256"]))
        else:
            log("hash OK %s" % e["destination"])
    return problems


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("otas", nargs="+", help="full-OTA zips (LineageOS/OxygenOS)")
    ap.add_argument("--out", required=True, help="output directory")
    ap.add_argument("--firmware-only", action="store_true")
    ap.add_argument("--sensors-only", action="store_true")
    ap.add_argument("--include-modem", action="store_true",
                    help="include modem.mdt/b* from the OTA (inspection only; "
                         "the verified OOS 11 modem is the booting set)")
    ap.add_argument("--include-wlan", action="store_true",
                    help="include wlanmdsp.mbn from the OTA")
    ap.add_argument("--persist-dump", metavar="DIR",
                    help="read-only persist registry dump (registry/ tree) to "
                         "package as the fallback snapshot")
    ap.add_argument("--payload-extract", metavar="PATH")
    ap.add_argument("--build-label", default=None,
                    help="label for both tarballs (defaults: firmware=today, "
                         "sensors=OTA date)")
    ap.add_argument("--firmware-label", default=None)
    ap.add_argument("--sensors-label", default=None)
    ap.add_argument("--manifest", default=None,
                    help="write the JSON manifest here (default: <out>/manifest.json)")
    ap.add_argument("--lock", default=None,
                    help="manifests/firmware-subsystems.lock; known hashes are verified")
    ap.add_argument("--keep", action="store_true", help="keep the temp directory")
    args = ap.parse_args()

    if args.firmware_only and args.sensors_only:
        die("--firmware-only and --sensors-only are mutually exclusive")

    repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    payload_extract = find_payload_extract(args.payload_extract, repo_root)
    # mcopy has a built-in read-only FAT fallback; debugfs is only needed for
    # the vendor partition (IPA + sensor config), and its absence is reported.
    tools = which_required(["mcopy", "debugfs"])
    if "debugfs" in tools:
        log("WARN: debugfs missing (install e2fsprogs): vendor-partition files "
            "(ipa_fws.mbn, sensor configs) will be skipped")
    os.makedirs(args.out, exist_ok=True)
    lock = load_lock(args.lock)
    manifest = []

    tmpdir = tempfile.mkdtemp(prefix="guacamoleb-extract-")
    try:
        parts = [PART_MODEM, PART_DSP]
        if "debugfs" not in tools:
            parts.append(PART_VENDOR)
        images = {}
        for ota in args.otas:
            if not os.path.isfile(ota):
                die("OTA not found: %s" % ota)
            log("OTA: %s (%d bytes, sha256 %s)"
                % (ota, os.path.getsize(ota), sha256_file(ota)))
            got = extract_partitions(payload_extract, ota, tmpdir, parts)
            for p, img in got.items():
                images.setdefault(p, img)
            if len(images) == len(parts):
                break
        if PART_MODEM not in images:
            die("no modem partition found in any OTA (needed for DSP images)")

        for p, img in image_info(images).items():
            manifest.append({
                "partition": p,
                "image_sha256": sha256_file(img),
                "image_size": os.path.getsize(img),
                "status": "UNTESTED",
            })

        ota_date = ota_build_date(args.otas[0])
        today = datetime.date.today().strftime("%Y%m%d")
        fw_label = args.firmware_label or args.build_label or today
        sensors_label = args.sensors_label or args.build_label or ota_date
        build = args.build_label or ("%s/%s" % (fw_label, sensors_label))
        log("labels: firmware=%s sensors=%s (OTA date %s)"
            % (fw_label, sensors_label, ota_date))

        written = []
        if not args.sensors_only:
            files, modes = collect_firmware(tmpdir, images, args, manifest, tools)
            if not files:
                die("no firmware files collected")
            top = "firmware-oneplus-guacamoleb-%s" % fw_label
            tar_path = os.path.join(args.out, top + ".tar.gz")
            deterministic_tar(top, files, tar_path, modes)
            write_versions(os.path.join(args.out, top + ".VERSIONS"), files,
                           top, args)
            written.append(tar_path)
            log("wrote %s (%d files, sha256 %s)"
                % (tar_path, len(files), sha256_file(tar_path)))

        if not args.firmware_only:
            files, modes = collect_sensors(tmpdir, images, args, manifest, tools)
            if not files:
                die("no sensor files collected")
            top = "guacamoleb-sensors-%s" % sensors_label
            tar_path = os.path.join(args.out, top + ".tar.gz")
            deterministic_tar(top, files, tar_path, modes)
            written.append(tar_path)
            log("wrote %s (%d files, sha256 %s)"
                % (tar_path, len(files), sha256_file(tar_path)))

        manifest_path = args.manifest or os.path.join(args.out, "manifest.json")
        with open(manifest_path, "w", encoding="utf-8") as f:
            json.dump({
                "generated_by": "tools/firmware/extract-subsystem-firmware.py",
                "build": build,
                "otas": [{"path": os.path.basename(o),
                          "sha256": sha256_file(o),
                          "size": os.path.getsize(o)} for o in args.otas],
                "files": manifest,
            }, f, indent=2, sort_keys=True)
            f.write("\n")
        log("manifest: %s (%d records)" % (manifest_path, len(manifest)))

        if lock:
            bad = check_lock(manifest, lock)
            if bad:
                die("%d hash mismatch(es) against %s" % (bad, args.lock))
            log("lock verification passed for all known hashes")
    finally:
        if args.keep:
            log("temp directory kept: %s" % tmpdir)
        else:
            shutil.rmtree(tmpdir, ignore_errors=True)

    log("done")
    return 0


def ota_build_date(ota):
    """YYYYMMDD from a LineageOS/OxygenOS OTA filename, else today."""
    m = re.search(r"lineage-[0-9.]+-([0-9]{8})", os.path.basename(ota))
    if m:
        return m.group(1)
    m = re.search(r"(20[0-9]{6})", os.path.basename(ota))
    return m.group(1) if m else datetime.date.today().strftime("%Y%m%d")


def image_info(images):
    return images


def write_versions(path, files, top, args):
    lines = [
        "# %s - generated by tools/firmware/extract-subsystem-firmware.py" % top,
        "otas=" + ",".join(os.path.basename(o) for o in args.otas),
        "files=%d" % len(files),
        "",
    ]
    for rel in sorted(files):
        lines.append("%s  %s" % (sha256_bytes(files[rel]), rel))
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    log("wrote %s" % path)


if __name__ == "__main__":
    sys.exit(main())
