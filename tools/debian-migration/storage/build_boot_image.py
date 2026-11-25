#!/usr/bin/env python3
"""Build build/debian-rootfs/boot-debian-test.img — the Debian chain boot image.

What goes in (all inputs verified against pinned SHA-256 before use):

  kernel section   build/m2-dp2p/Image-m2-dp2p.gz      (sha256 1ab5a8e1…)
                   + the DP-2p DTB extracted from the M2 boot image
                     (sha256 8d194490…), appended exactly like the proven
                     image does (header v0 / mkbootimg legacy layout)
  ramdisk          the PROVEN pmOS mkinitfs ramdisk (sha256 6559c500…)
                   + exactly one added file: /init.debian (the PID-1 wrapper)
  header geometry  copied from build/m2-dp2p/boot-m2-dp2p.img
                   (v0, page 4096, kernel_addr 0x8000, ramdisk_addr 0x1000000,
                    tags_addr 0x100, os_version 0)
  cmdline          the proven M2 cmdline, unchanged, plus the debian.* tokens
                   and rdinit=/init.debian

Why v0 + appended DTB: that is the exact shape of the M2 image that is flashed
on boot_a and that boots the device today (verified: kernel section =
Image.gz + 100 618-byte FDT, header_version 0). Reproducing it means the only
differences from the proven image are the ramdisk and the cmdline.

Usage:
  python tools/debian-migration/storage/build_boot_image.py --all
  python tools/debian-migration/storage/build_boot_image.py --verify-only
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bootimg_v2  # noqa: E402
import repack_ramdisk  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
REFERENCE = os.path.join(ROOT, "build", "m2-dp2p", "boot-m2-dp2p.img")
KERNEL = os.path.join(ROOT, "build", "m2-dp2p", "Image-m2-dp2p.gz")
OUT_IMAGE = os.path.join(ROOT, "build", "debian-rootfs", "boot-debian-test.img")
WORK = os.path.join(ROOT, "artifacts", "debian-migration", "storage")
WRAPPER = os.path.join(HERE, "initramfs", "init.debian")

# Pinned facts (docs/debian-migration/_established-facts.md §1/§2 and the M2 build log).
EXPECT = {
    "m2_boot_image_sha256": "f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95",
    "m2_boot_image_size": 27590656,
    "pmos_ramdisk_sha256": "6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe",
    "pmos_ramdisk_size": 10464295,
    "m2_kernel_sha256": "1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb",
    "m2_kernel_size": 17017577,
    "dp2p_dtb_sha256": "8d1944903f290fed347a5703a021d10db463b0916dc0f51ec1b872001e3f7749",
    "dp2p_dtb_size": 100618,
    "proven_cmdline": (
        "quiet splash plymouth.ignore-serial-consoles plymouth.prefer-fbcon "
        "pmos_boot_uuid=2c7390a1-0a2c-45ac-a723-457f7fd3dd65 "
        "pmos_root_uuid=1068bfc7-40ba-43ec-89d3-d3be21571a70 "
        "pmos_rootfsopts=defaults"
    ),
}
# The marker/flags appended to the proven cmdline. Total must stay < 512 bytes.
#   rdinit=/init.debian        start the wrapper instead of the proven /init
#   debian.boot=1              enable the Debian chain (absent -> control image)
#   debian.marker=...          identifies the build in the boot log
#   debian.image=...           image path inside the outer (pmOS) filesystem
#   panic=30                   if Debian PID 1 dies, reboot instead of hanging;
#                              with boot_a untouched that reboot returns to
#                              M2 + pmOS (independent recovery for case B)
DEBIAN_TOKENS = (
    "rdinit=/init.debian "
    "debian.boot=1 "
    "debian.marker=storage-plan-v1 "
    "debian.image=/var/lib/debian/debian-root.img "
    "panic=30"
)
BOOT_A_PARTITION_BYTES = 100663296  # boot_a partition size (artifacts/device/.../boot_a.img)


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def sha256_bytes(b):
    return hashlib.sha256(b).hexdigest()


def require(cond, msg):
    if not cond:
        raise SystemExit("CHECK FAILED: " + msg)
    print("  OK   " + msg)


def docker_zstd(args, mount_dir, timeout=300):
    """Run zstd inside a throw-away alpine container (no large images)."""
    cmd = ["docker", "run", "--rm", "-v", "%s:/w" % mount_dir, "alpine:3.20",
           "sh", "-c", "apk add --no-cache zstd >/dev/null 2>&1; cd /w && " + args]
    print("+ " + " ".join(cmd))
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    if p.returncode != 0:
        sys.stderr.write(p.stdout + p.stderr)
        raise SystemExit("docker/zstd failed (rc=%d)" % p.returncode)
    return p.stdout


def build(args):
    os.makedirs(os.path.join(ROOT, "build", "debian-rootfs"), exist_ok=True)
    os.makedirs(WORK, exist_ok=True)
    report = {}

    print("== 1. verify inputs ==")
    require(sha256_file(REFERENCE) == EXPECT["m2_boot_image_sha256"],
            "reference boot image sha256 == %s" % EXPECT["m2_boot_image_sha256"])
    require(os.path.getsize(REFERENCE) == EXPECT["m2_boot_image_size"],
            "reference boot image size == %d" % EXPECT["m2_boot_image_size"])
    require(sha256_file(KERNEL) == EXPECT["m2_kernel_sha256"],
            "Image-m2-dp2p.gz sha256 == %s" % EXPECT["m2_kernel_sha256"])
    require(sha256_file(WRAPPER) and os.path.getsize(WRAPPER) > 0,
            "/init.debian wrapper present (%d B)" % os.path.getsize(WRAPPER))

    print("== 2. split the reference image ==")
    ref = bootimg_v2.parse(REFERENCE)
    require(ref["header_version"] == 0, "reference header_version == 0 (legacy v0)")
    require(ref["page_size"] == 4096, "reference page_size == 4096")
    require(ref["second_size"] == 0, "reference has no second stage")
    require(ref["sections"]["kernel"][:len(open(KERNEL, "rb").read())]
            == open(KERNEL, "rb").read(), "kernel section starts with Image-m2-dp2p.gz")
    dtb = ref["appended_dtb"]
    require(sha256_bytes(dtb) == EXPECT["dp2p_dtb_sha256"],
            "appended DTB sha256 == %s (extracted, not regenerated)" % EXPECT["dp2p_dtb_sha256"])
    require(len(dtb) == EXPECT["dp2p_dtb_size"], "appended DTB size == %d" % EXPECT["dp2p_dtb_size"])
    ramdisk = ref["sections"]["ramdisk"]
    require(sha256_bytes(ramdisk) == EXPECT["pmos_ramdisk_sha256"],
            "proven pmOS ramdisk sha256 == %s" % EXPECT["pmos_ramdisk_sha256"])
    require(len(ramdisk) == EXPECT["pmos_ramdisk_size"], "proven ramdisk size == %d" % EXPECT["pmos_ramdisk_size"])

    print("== 3. decompress the proven ramdisk (zstd) ==")
    tmp = tempfile.mkdtemp(prefix="debian-ramdisk-", dir=WORK)
    ramdisk_path = os.path.join(tmp, "ramdisk.zst")
    cpio_path = os.path.join(tmp, "ramdisk.cpio")
    with open(ramdisk_path, "wb") as w:
        w.write(ramdisk)
    docker_zstd("zstd -d -q -f -o ramdisk.cpio ramdisk.zst", tmp)
    cpio = open(cpio_path, "rb").read()
    print("  decompressed cpio: %d B sha256 %s" % (len(cpio), sha256_bytes(cpio)))
    report["proven_ramdisk_cpio_sha256"] = sha256_bytes(cpio)

    print("== 4. add ONLY /init.debian (byte surgery, originals untouched) ==")
    new_cpio_path = os.path.join(tmp, "ramdisk-debian.cpio")
    before = repack_ramdisk.summarise(cpio)
    entries, trailer, _ = repack_ramdisk.parse(cpio)
    require(trailer is not None, "proven cpio has a TRAILER!!! entry")
    require(before["member_index"]["init"]["entry_sha256"] and
            before["member_index"]["init_2nd.sh"], "proven /init + init_2nd.sh present")
    report["proven_members"] = before["member_count"]
    report["proven_init_sha256"] = before["member_index"]["init"]["sha256"]
    report["proven_init_2nd_sha256"] = before["member_index"]["init_2nd.sh"]["sha256"]

    wrapper_bytes = open(WRAPPER, "rb").read()
    max_ino = max(int(e.raw[6:14], 16) for e in entries)
    blob = repack_ramdisk.make_entry("/init.debian", wrapper_bytes, 0o755, max_ino + 1)
    new_cpio = cpio[:trailer.offset] + blob + cpio[trailer.offset:]
    with open(new_cpio_path, "wb") as w:
        w.write(new_cpio)

    after = repack_ramdisk.summarise(new_cpio)
    problems = []
    for path, m in before["member_index"].items():
        m2 = after["member_index"].get(path)
        if m2 is None:
            problems.append("original member %s disappeared" % path)
        elif m2["entry_sha256"] != m["entry_sha256"]:
            problems.append("original member %s changed" % path)
    extra = set(after["member_index"]) - set(before["member_index"])
    if extra != {"init.debian"}:
        problems.append("unexpected added members: %s" % sorted(extra))
    require(not problems, "all %d original members are byte-identical; only /init.debian added (%s)"
            % (before["member_count"], problems or "clean"))

    # A newc mode without S_IF* bits is rejected by the kernel cpio unpacker
    # ("unknown file type"), so the wrapper would silently not exist at boot.
    added_meta = after["member_index"]["init.debian"]
    require(added_meta["mode_full"] == "0100755",
            "/init.debian cpio mode is 0100755 (regular file, rwxr-xr-x), got %s"
            % added_meta["mode_full"])
    require(after["modes_ok"],
            "every cpio entry carries a real file type %s" % after["filetype_counts"])
    require(before["modes_ok"], "the proven cpio already had valid file types %s"
            % before["filetype_counts"])
    audit_path = os.path.join(WORK, "cpio-mode-audit.txt")
    with open(audit_path, "w", encoding="utf-8") as w:
        w.write("cpio mode audit — build/debian-rootfs/boot-debian-test.img ramdisk\n")
        w.write("generated by tools/debian-migration/storage/build_boot_image.py\n\n")
        w.write("proven pmOS cpio : %d entries, %d members, file types %s, modes ok=%s\n"
                % (before["entry_count"], before["member_count"],
                   before["filetype_counts"], before["modes_ok"]))
        w.write("debian cpio      : %d entries, %d members, file types %s, modes ok=%s\n"
                % (after["entry_count"], after["member_count"],
                   after["filetype_counts"], after["modes_ok"]))
        w.write("added member     : /init.debian mode=%s (%s) size=%d sha256=%s\n"
                % (added_meta["mode_full"], added_meta["filetype"],
                   added_meta["size"], added_meta["sha256"]))
        w.write("original members changed: %s\n" % (problems or "none"))
        w.write("\noriginal top-level scripts (must be unchanged):\n")
        for path in ("init", "init_2nd.sh", "init_functions.sh", "init_functions_2nd.sh"):
            m = after["member_index"].get(path)
            w.write("  %-22s mode=%s sha256=%s\n" % (path, m["mode_full"], m["sha256"]))
        w.write("\nfile type histogram (debian cpio):\n")
        for k in sorted(after["filetype_counts"]):
            w.write("  %-12s %d\n" % (k, after["filetype_counts"][k]))
    print("  cpio mode audit -> %s" % audit_path)
    report["cpio_mode_audit"] = {
        "proven": {"entries": before["entry_count"], "types": before["filetype_counts"],
                   "modes_ok": before["modes_ok"]},
        "debian": {"entries": after["entry_count"], "types": after["filetype_counts"],
                   "modes_ok": after["modes_ok"]},
        "added_init_debian_mode": added_meta["mode_full"],
    }
    report["wrapper_sha256"] = sha256_bytes(wrapper_bytes)
    report["wrapper_size"] = len(wrapper_bytes)

    print("== 5. recompress the ramdisk (zstd -19) ==")
    docker_zstd("zstd -19 -T0 -q -f -o ramdisk-debian.zst ramdisk-debian.cpio", tmp)
    new_ramdisk = open(os.path.join(tmp, "ramdisk-debian.zst"), "rb").read()
    report["new_ramdisk_sha256"] = sha256_bytes(new_ramdisk)
    report["new_ramdisk_size"] = len(new_ramdisk)
    print("  new ramdisk: %d B sha256 %s" % (len(new_ramdisk), report["new_ramdisk_sha256"]))
    require(len(new_ramdisk) < 100 * 1024 * 1024, "new ramdisk is < 100 MiB")

    # Stable copies for the offline harness and for review.
    stable_zst = os.path.join(WORK, "initramfs-debian.cpio.zst")
    stable_cpio = os.path.join(WORK, "initramfs-debian.cpio")
    shutil.copyfile(os.path.join(tmp, "ramdisk-debian.zst"), stable_zst)
    shutil.copyfile(new_cpio_path, stable_cpio)
    report["initramfs_cpio_zst"] = stable_zst
    report["initramfs_cpio_zst_sha256"] = sha256_bytes(open(stable_zst, "rb").read())
    report["initramfs_cpio_sha256"] = sha256_bytes(open(stable_cpio, "rb").read())
    print("  stable copies: %s, %s" % (stable_zst, stable_cpio))

    print("== 6. assemble the boot image ==")
    cmdline = EXPECT["proven_cmdline"] + " " + DEBIAN_TOKENS
    require(len(cmdline.encode()) + 1 <= 512,
            "cmdline fits the 512-byte header field (%d B)" % len(cmdline.encode()))
    require("debian.boot=1" in cmdline and "rdinit=/init.debian" in cmdline,
            "cmdline carries rdinit=/init.debian and debian.boot=1")
    require(EXPECT["proven_cmdline"] in cmdline,
            "proven M2 cmdline is preserved verbatim (pmOS fallback stays possible)")
    toks = cmdline.split()
    require(not any(t.startswith("root=") for t in toks),
            "cmdline has no root= token (the initramfs mounts the root itself; "
            "the ABL-added root=PARTUUID at boot is ignored by PID 1)")
    require(not any(t.startswith("init=") for t in toks),
            "cmdline has no init= token (only rdinit= selects PID 1)")
    require("panic=30" in toks, "cmdline sets panic=30 so a dead PID 1 reboots instead of hanging")

    secs = {
        "kernel": open(KERNEL, "rb").read() + dtb,
        "ramdisk": new_ramdisk,
        "second": b"",
        "recovery_dtbo": b"",
        "dtb": b"",
    }
    hdr = {
        "kernel_addr": ref["kernel_addr"], "ramdisk_addr": ref["ramdisk_addr"],
        "second_addr": ref["second_addr"], "tags_addr": ref["tags_addr"],
        "page_size": ref["page_size"], "header_version": 0,
        "os_version": ref["os_version"], "name": ref["name"], "cmdline": cmdline,
        "recovery_dtbo_offset": ref["recovery_dtbo_offset"],
        "header_size": 0, "dtb_addr": 0,
    }
    img = bootimg_v2.pack(hdr, secs)
    with open(OUT_IMAGE, "wb") as w:
        w.write(img)
    print("  wrote %s (%d B)" % (OUT_IMAGE, len(img)))

    print("== 7. verify the written image ==")
    chk = bootimg_v2.parse(OUT_IMAGE)
    require(chk["header_version"] == 0 and chk["page_size"] == 4096, "output is v0/page4096")
    require(chk["kernel_payload"] == open(KERNEL, "rb").read(), "kernel payload byte-identical to Image-m2-dp2p.gz")
    require(chk["appended_dtb"] == dtb, "appended DTB byte-identical to the M2 DTB")
    require(chk["sections"]["ramdisk"] == new_ramdisk, "ramdisk is our rebuilt one")
    require(chk["cmdline"] == cmdline, "cmdline round-trips")
    require(chk["id_raw"] == bootimg_v2.compute_id(secs, 0), "legacy SHA-1 id field correct")
    require(chk["content_end"] == len(img), "no trailing bytes after the last section")
    require(not chk["avb_footer_present"], "no AVB footer (temporary fastboot boot image, not a flashed one)")
    require(len(img) < BOOT_A_PARTITION_BYTES,
            "image (%d B) is smaller than the boot_a partition (%d B)" % (len(img), BOOT_A_PARTITION_BYTES))
    require(os.path.getsize(WRAPPER) < 64 * 1024, "wrapper stays small (%d B)" % os.path.getsize(WRAPPER))

    report.update({
        "out_image": OUT_IMAGE,
        "out_image_size": len(img),
        "out_image_sha256": sha256_bytes(img),
        "cmdline": cmdline,
        "cmdline_bytes": len(cmdline.encode()),
        "boot_a_partition_bytes": BOOT_A_PARTITION_BYTES,
        "cmdline_headroom_bytes": BOOT_A_PARTITION_BYTES - len(img),
        "kernel_payload_sha256": sha256_bytes(secs["kernel"]),
        "control_mode": "same image, marker debian.boot absent -> wrapper execs /init (proven pmOS boot)",
        "sections": {k: {"size": len(v), "sha256": sha256_bytes(v)} for k, v in secs.items() if v},
    })
    json_path = os.path.join(WORK, "boot-debian-test.build.json")
    with open(json_path, "w", encoding="utf-8") as w:
        json.dump(report, w, indent=2)
    print("\n== RESULT ==")
    print("boot image   %s" % OUT_IMAGE)
    print("size         %d B (boot_a partition %d B, headroom %d B)"
          % (len(img), BOOT_A_PARTITION_BYTES, BOOT_A_PARTITION_BYTES - len(img)))
    print("sha256       %s" % report["out_image_sha256"])
    print("initramfs    %d B sha256 %s" % (len(new_ramdisk), report["new_ramdisk_sha256"]))
    print("wrapper      %d B sha256 %s" % (len(wrapper_bytes), report["wrapper_sha256"]))
    print("json         %s" % json_path)
    return 0


def verify_only(args):
    chk = bootimg_v2.parse(OUT_IMAGE)
    print(json.dumps({
        "image": OUT_IMAGE, "size": chk["file_size"],
        "sha256": sha256_file(OUT_IMAGE), "cmdline": chk["cmdline"],
        "kernel_size": chk["kernel_size"], "ramdisk_size": chk["ramdisk_size"],
        "dtb_size": chk["dtb_size"],
        "id_ok": chk["id_raw"] == bootimg_v2.compute_id(chk["sections"], chk["header_version"]),
        "fits_boot_a": chk["file_size"] < BOOT_A_PARTITION_BYTES,
    }, indent=2))
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--all", action="store_true", help="build the image end to end")
    ap.add_argument("--verify-only", action="store_true")
    a = ap.parse_args()
    if a.verify_only:
        return verify_only(a)
    if a.all:
        return build(a)
    ap.print_help()
    return 2


if __name__ == "__main__":
    sys.exit(main() or 0)
