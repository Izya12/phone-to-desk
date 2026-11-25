#!/usr/bin/env python3
"""M2 DP-2p pre-deployment verification (offline, read-only).

1. SHA-256 of every referenced artifact (production DP-2p boot image, M2 boot
   image, M2 kernel, DP-2p DTB, M1/M2 module archives, protected rollback images).
2. Boot image structure: kernel / DTB / ramdisk / cmdline, kernel release banner.
3. DTB preservation: M2 embedded DTB vs validated DP-2p DTB (byte identity) plus
   explicit node/property assertions for every subsystem the task lists.
4. Kernel config: diff vs the DP-2p (Candidate B) config and required =y checks
   for the reused Stage A initramfs (UFS, loop, ext4, zstd initramfs, USB, HID).
5. Modules: M1 == M2 archive, device tree manifest (captured read-only over SSH)
   == M2 archive, depmod metadata, vermagic samples.

Writes only a report + temp extraction dirs under --out.
"""
import gzip
import hashlib
import importlib.util
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PAGE = 4096
TAR = shutil.which("tar") or r"C:\Windows\System32\tar.exe"

EXPECT = {
    # name: (path, expected sha256, note)
    "dp2p_boot": ("build/matched/boot-dp2p-btf.img",
                  "45055780f4757f4d70e6d3a4e785891199a7e243b49c468c561b4f9968035df2",
                  "current production boot_a image (DP-2p)"),
    "dp2p_boot_dup": ("artifacts/displayport/20261122-dp/boot-dp2p-btf.img",
                      "45055780f4757f4d70e6d3a4e785891199a7e243b49c468c561b4f9968035df2",
                      "DP-2p copy in the delpoyment artifact dir"),
    "m2_boot": ("build/m2-dp2p/boot-m2-dp2p.img",
                "f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95",
                "M2 candidate boot image"),
    "m2_boot_dup": ("artifacts/kernel-matched/20261122-m2/boot-m2-dp2p.img",
                    "f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95",
                    "M2 boot image archived copy"),
    "m2_kernel_gz": ("build/m2-dp2p/Image-m2-dp2p.gz",
                     "1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb",
                     "M2 kernel payload (gzip)"),
    "m2_kernel": ("build/m2-dp2p/Image-m2-dp2p",
                  "4a6a018a1edd84223796a721063163a48ad3ee417172bd910c0078ebbd8bb922",
                  "M2 kernel payload (uncompressed)"),
    "dp2p_dtb": ("artifacts/displayport/20261122-dp/dp2p-panel.dtb",
                 "8d1944903f290fed347a5703a021d10db463b0916dc0f51ec1b872001e3f7749",
                 "DP-2p DTB (validated with HDMI + XFCE)"),
    "modules_zst": ("build/m2-dp2p/modules-7.0.0-sm8150-panel.tar.zst",
                    "d5957374272967963320796877d862d52426a42ddde2c53036eef12c1f7fde7b",
                    "M1/M2 module archive (zstd)"),
    "modules_tar": ("build/m2-dp2p/modules-7.0.0-sm8150-panel.tar",
                    "068bce883b3cd1939e5263af36c66c18b9ce1fbe9c322d1dd4fa46e1c04f9385",
                    "M1/M2 module archive (plain tar)"),
    "m1_modules_gz": ("build/matched/modules-7.0.0-sm8150-panel.tar.gz",
                      None, "M1 archive that was installed on the device"),
    "candidate_b": ("artifacts/internal-display/panel/boot-panel-btf.img",
                    "1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263",
                    "protected rollback: Candidate B"),
    "stage_a": ("artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img",
                "3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0",
                "protected rollback: Stage A"),
    "config_m2": ("build/m2-dp2p/config-m2-dp2p.aarch64",
                  "498c7381d73fa90510f014625f5ba9fbc5afad4d7b8bfb73ab7d92f704a41fe3",
                  "M2 kernel config"),
    "config_dp2p": ("artifacts/internal-display/audit/config-b.aarch64",
                    "93dd1a968234ef506297911df279daba76846422e34e666ec3f28fc47eb42c30",
                    "DP-2p (Candidate B) kernel config"),
    "system_map": ("build/m2-dp2p/System.map-m2-dp2p",
                   "2fde75cf6fda4ca78f8d85de04f17927cdad3109336ccfe6a9f2f87cd2626485",
                   "M2 System.map (layout)"),
}

REQUIRED_BUILTIN = [
    # reused Stage A initramfs (zstd cpio) decompression
    "CONFIG_RD_ZSTD",
    # UFS host + storage discovery
    "CONFIG_SCSI_UFSHCD", "CONFIG_SCSI_UFS_QCOM", "CONFIG_EFI_PARTITION",
    "CONFIG_BLK_DEV_LOOP",           # userdata GPT image is loop-mounted by init
    "CONFIG_EXT4_FS",                # root + boot filesystem
    # early USB / SSH recovery path
    "CONFIG_USB", "CONFIG_USB_SUPPORT", "CONFIG_USB_GADGET", "CONFIG_USB_CONFIGFS",
    "CONFIG_USB_LIBCOMPOSITE", "CONFIG_USB_F_NCM", "CONFIG_USB_DWC3",
    "CONFIG_USB_DWC3_QCOM",
    # input path used by the initramfs udev data
    "CONFIG_INPUT", "CONFIG_HID",
    # display / DP
    "CONFIG_DRM_MSM", "CONFIG_DRM_MSM_DSI", "CONFIG_DRM_MSM_DP",
    "CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01_GUACAMOLEB", "CONFIG_TYPEC_MUX_FSA4480",
    "CONFIG_TYPEC_QCOM_PMIC",
    # crash capture used for the display-incident analysis
    "CONFIG_PSTORE", "CONFIG_PSTORE_RAM",
    # module loader semantics
    "CONFIG_MODULES", "CONFIG_MODULE_COMPRESS_ZSTD", "CONFIG_DEBUG_INFO_BTF",
    "CONFIG_DEBUG_INFO_BTF_MODULES",
]

MUST_BE_UNSET = ["CONFIG_MODULE_ALLOW_BTF_MISMATCH", "CONFIG_MODVERSIONS", "CONFIG_MODULE_SIG",
                 "CONFIG_LOCALVERSION_AUTO"]

KEY_MODULES = [
    "kernel/drivers/net/wireless/ath/ath10k/ath10k_snoc.ko.zst",
    "kernel/drivers/net/wireless/ath/ath10k/ath10k_core.ko.zst",
    "kernel/drivers/bluetooth/btqca.ko.zst",
    "kernel/drivers/bluetooth/hci_uart.ko.zst",
    "kernel/drivers/hid/hid-generic.ko.zst",
    "kernel/drivers/hid/usbhid/usbhid.ko.zst",
    "kernel/drivers/input/evdev.ko.zst",
    "kernel/drivers/input/misc/uinput.ko.zst",
    "kernel/drivers/usb/class/cdc-acm.ko.zst",
    "kernel/drivers/usb/typec/altmodes/typec_displayport.ko.zst",
    "kernel/drivers/hid/hid-generic.ko.zst",
    "kernel/drivers/watchdog/qcom-wdt.ko.zst",
]

DTB_PROBE = {
    # path suffix -> property checks (property, expected bytes or predicate)
    "ufs": {"node_re": r"/soc@0/ufshc@[0-9a-f]+", "props": {"limit-hs-gear": b"\x00\x00\x00\x03"}},
    "panel": {"node_re": r"/soc@0/.*dsi.*/panel@0|/soc@0/.*/panel@0", "props": {}},
}


def sha256_bytes(b):
    return hashlib.sha256(b).hexdigest()


def sha256_file(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def parse_boot(blob):
    if blob[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")
    (ksize, kaddr, rsize, raddr, ssize, saddr, tags, page, version) = struct.unpack_from("<9I", blob, 8)
    if version != 0 or page != PAGE or ssize != 0:
        raise SystemExit(f"unexpected boot header v{version} page{page} ssize{ssize}")
    payload = blob[PAGE:PAGE + ksize]
    r_off = PAGE + ((ksize + PAGE - 1) // PAGE) * PAGE
    ramdisk = blob[r_off:r_off + rsize]
    magic = b"\xd0\x0d\xfe\xed"
    pos = max(0, len(payload) - 524288)
    dtb = None
    while True:
        idx = payload.find(magic, pos)
        if idx < 0:
            break
        totalsize = struct.unpack_from(">I", payload, idx + 4)[0]
        if idx + totalsize == len(payload):
            dtb = payload[idx:]
            break
        pos = idx + 4
    kernel = payload[:len(payload) - len(dtb)] if dtb else payload
    cmdline = blob[64:64 + 512].split(b"\0")[0].decode("ascii", "replace")
    return {"ksize": ksize, "payload": payload, "kernel": kernel, "dtb": dtb,
            "ramdisk": ramdisk, "cmdline": cmdline,
            "kernel_sha256": sha256_bytes(kernel), "dtb_sha256": sha256_bytes(dtb) if dtb else None,
            "ramdisk_sha256": sha256_bytes(ramdisk)}


def gunzip(b):
    return gzip.decompress(b)


def release_from_image(img):
    m = re.search(rb"Linux version ([0-9][^\s\x00]*)", img)
    return m.group(1).decode() if m else None


def read_config(path):
    cfg = {}
    for line in Path(path).read_text(errors="replace").splitlines():
        m = re.match(r"^(CONFIG_[A-Z0-9_]+)=(.*)$", line)
        if m:
            cfg[m.group(1)] = m.group(2)
        m = re.match(r"^# (CONFIG_[A-Z0-9_]+) is not set$", line)
        if m:
            cfg[m.group(1)] = "n"
    return cfg


def config_diff(a, b):
    keys = sorted(set(a) | set(b))
    out = []
    for k in keys:
        if a.get(k) != b.get(k):
            out.append((k, a.get(k, "<absent>"), b.get(k, "<absent>")))
    return out


def load_fdt_module():
    spec = importlib.util.spec_from_file_location("fdtc", ROOT / "tools/m2/fdt_semantic_compare.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def tar_members(path):
    r = subprocess.run([TAR, "-tf", str(path)], capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit(f"tar -tf failed for {path}: {r.stderr}")
    return [l for l in r.stdout.splitlines() if l]


def tar_read_member(path, member):
    r = subprocess.run([TAR, "-xOf", str(path), member], capture_output=True)
    if r.returncode != 0:
        raise SystemExit(f"tar -xOf failed {path}:{member}: {r.stderr}")
    return r.stdout


def main():
    out = ROOT / "artifacts/m2-preflight"
    out.mkdir(parents=True, exist_ok=True)
    report = []

    def emit(s=""):
        report.append(s)

    ok_all = True

    def chk(label, cond, detail=""):
        nonlocal ok_all
        if not cond:
            ok_all = False
        emit(f"[{'PASS' if cond else 'FAIL'}] {label}" + (f"  {detail}" if detail else ""))
        return cond

    # ---------- 1. checksums ----------
    emit("### 1. ARTIFACT SHA-256")
    hashes = {}
    for name, (rel, expected, note) in EXPECT.items():
        p = ROOT / rel
        if not p.exists():
            chk(f"{name}: {rel}", False, "MISSING")
            continue
        h = sha256_file(p)
        hashes[name] = h
        if expected:
            chk(f"{name}: {rel} = {h}", h == expected, f"({note}, {p.stat().st_size} B)")
        else:
            emit(f"[INFO] {name}: {rel} = {h}  ({note}, {p.stat().st_size} B)")
    emit()

    # ---------- 2. boot images ----------
    emit("### 2. BOOT IMAGES, KERNEL RELEASE, PADDING")
    dp = parse_boot((ROOT / EXPECT["dp2p_boot"][0]).read_bytes())
    m2 = parse_boot((ROOT / EXPECT["m2_boot"][0]).read_bytes())
    emit(f"DP-2p header: kernel {dp['ksize']} B, ramdisk {len(dp['ramdisk'])} B, cmdline {dp['cmdline'][:80]}...")
    emit(f"M2    header: kernel {m2['ksize']} B, ramdisk {len(m2['ramdisk'])} B, cmdline {m2['cmdline'][:80]}...")
    chk("ramdisk byte-identical to reused Stage A initramfs (DP-2p vs M2)",
        dp["ramdisk_sha256"] == m2["ramdisk_sha256"],
        dp["ramdisk_sha256"])
    chk("initramfs == known Stage A hash 6559c500...",
        m2["ramdisk_sha256"] == "6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe")
    chk("boot cmdline identical DP-2p vs M2", dp["cmdline"] == m2["cmdline"])
    dtb_m2 = m2["dtb"]
    chk("M2 embedded DTB == validated DP-2p DTB (byte-identical)",
        sha256_bytes(dtb_m2) == EXPECT["dp2p_dtb"][1], sha256_bytes(dtb_m2))
    chk("M2 boot image size <= boot_a partition size (100663296)",
        (ROOT / EXPECT["m2_boot"][0]).stat().st_size <= 100663296,
        f"{(ROOT / EXPECT['m2_boot'][0]).stat().st_size} B")
    dp_kernel_img = gunzip(dp["kernel"])
    m2_kernel_img = gunzip(m2["kernel"])
    dp_rel = release_from_image(dp_kernel_img)
    m2_rel = release_from_image(m2_kernel_img)
    emit(f"DP-2p kernel release: {dp_rel}")
    emit(f"M2    kernel release: {m2_rel}")
    chk("M2 kernel release == 7.0.0-sm8150-panel", m2_rel == "7.0.0-sm8150-panel", str(m2_rel))
    chk("DP-2p kernel release == 7.0.0-sm8150", dp_rel == "7.0.0-sm8150", str(dp_rel))
    chk("M2 boot image kernel payload == Image-m2-dp2p.gz",
        m2["kernel_sha256"] == EXPECT["m2_kernel_gz"][1], m2["kernel_sha256"])
    img_unc = (ROOT / EXPECT["m2_kernel"][0]).read_bytes()
    chk("Image-m2-dp2p.gz decompresses to Image-m2-dp2p",
        sha256_bytes(m2_kernel_img) == sha256_bytes(img_unc))
    emit(f"uncompressed M2 Image banner: {release_from_image(img_unc)}")
    # banner build marker
    mb = re.search(rb"#\d+ SMP PREEMPT [A-Z][a-z]{2} [A-Z][a-z]{2} [ 0-9]\d [0-9:]{8} UTC 20\d\d", m2_kernel_img)
    emit(f"M2 kernel banner: {mb.group(0).decode() if mb else 'not found'}")
    emit()

    # ---------- 3. DTB preservation ----------
    emit("### 3. DTB PRESERVATION (M2 == validated DP-2p DTB)")
    fdt = load_fdt_module()
    tree = fdt.parse(dtb_m2)
    emit(f"DTB nodes: {len(tree)}")
    # UFS HS-G3 gate
    ufs = [p for p in tree if re.search(r"/soc@0/ufshc@[0-9a-f]+$", p)]
    for p in ufs:
        g = tree[p].get("limit-hs-gear")
        emit(f"  {p}: limit-hs-gear = {int.from_bytes(g, 'big') if g else 'ABSENT'}")
        chk("UFS HS-G3 limit-hs-gear=<3> preserved", g == b"\x00\x00\x00\x03", p)
    # Bluetooth GPIO46 fix: the validated bt-fix1 DTB has no GPIO46 wake IRQ and
    # a proper qup-uart13-default pinctrl state.  Compare the BT subtree exactly.
    btnode = "/soc@0/geniqup@cc0000/serial@c8c000"
    btchild = btnode + "/bluetooth"
    bt_fix1 = ROOT / "artifacts/pmos/2026-11-21-bt/fix/bt-fix1.dtb"
    chk("BT UART13 node present and enabled", btnode in tree and
        (tree[btnode].get("status") or b"").rstrip(b"\x00") == b"okay")
    if bt_fix1.exists():
        ft = fdt.parse(bt_fix1.read_bytes())
        chk("BT UART13 serial node identical to validated bt-fix1 DTB",
            tree.get(btnode) == ft.get(btnode))
        chk("wcn3990 bluetooth child node identical to validated bt-fix1 DTB",
            tree.get(btchild) == ft.get(btchild))
        emit(f"  BT UART13 interrupts = {(tree.get(btnode) or {}).get('interrupts', b'').hex()}"
             f" (no GPIO46 wake IRQ: {'interrupts-extended' not in (tree.get(btnode) or {})})")
        pn = [p for p in tree if "qup-uart13-default-state" in p]
        chk("qup-uart13-default-state pinctrl present (same as bt-fix1)",
            bool(pn) and all(tree[p] == ft.get(p) for p in pn))
    # Wi-Fi (MPSS remoteproc, wlan)
    wlan = [p for p in tree if "wifi" in p or "wlan" in p or "18800000.wifi" in p]
    emit(f"  WLAN nodes: {wlan[:4]}")
    mpss = [p for p in tree if "remoteproc" in p or "mpss" in p]
    emit(f"  MPSS/remoteproc nodes: {sorted(mpss)[:6]}")
    chk("WLAN device tree node present", any("18800000" in p for p in wlan) or bool(wlan))
    chk("MPSS remoteproc node present", bool(mpss))
    # DSI panel
    panels = [p for p in tree if p.endswith("/panel@0")]
    emit(f"  DSI panel nodes: {panels}")
    chk("internal AMOLED panel@0 node present", bool(panels))
    # Type-C / FSA4480 / DP alt mode / DP controller
    fsa = [p for p in tree if "fsa4480" in p or "typec-mux" in p or "i2c@890000" in p]
    alt = [p for p in tree if "altmodes" in p or "displayport" in p]
    dpc = [p for p in tree if p.endswith("displayport-controller@ae90000")]
    for p in dpc:
        st = (tree[p].get("status") or b"").rstrip(b"\x00")
        emit(f"  {p}: status={st}")
        chk("DP controller status = okay", st == b"okay")
    emit(f"  FSA4480 / Type-C mux nodes: {fsa}")
    emit(f"  Alt-mode / displayport nodes: {alt[:6]}")
    chk("FSA4480/Type-C mux node present", bool(fsa))
    chk("DP alt-mode connector nodes present", any("altmode" in p for p in alt))
    chk("DisplayPort controller node present", bool(dpc))
    # ramoops
    rm = [p for p in tree if "ramoops" in p]
    emit(f"  ramoops nodes: {rm}")
    if rm:
        pr = tree[rm[0]]
        for k in ("compatible", "reg", "record-size", "console-size", "pmsg-size"):
            v = pr.get(k)
            emit(f"    {rm[0]}:{k} = {v.hex() if v else 'ABSENT'}")
    chk("ramoops reserved-memory node present", bool(rm))
    # /chosen: the bootloader hands over a simple-framebuffer; the kernel cmdline
    # lives in the Android boot-image header (verified identical above), not here.
    chosen = [p for p in tree if p.endswith("/chosen")]
    if chosen:
        cp = tree[chosen[0]]
        emit(f"  /chosen properties: {sorted(cp)}")
        fb = [k for k in cp if cp[k] and k != "phandle"]
        emit(f"  /chosen/framebuffer node: {[p for p in tree if p.startswith('/chosen/framebuffer')]}")
        chk("/chosen/simple-framebuffer handoff node present",
            any(p.startswith("/chosen/framebuffer") for p in tree))
    chk("cmdline (boot header) is the Stage A cmdline reused by M2",
        "pmos_root_uuid=1068bfc7-40ba-43ec-89d3-d3be21571a70" in m2["cmdline"] and
        "pmos_boot_uuid=2c7390a1-0a2c-45ac-a723-457f7fd3dd65" in m2["cmdline"] and
        "pmos_rootfsopts=defaults" in m2["cmdline"] and "splash" in m2["cmdline"])
    # semantic compare against the DP-2p DTB file (must be zero differences)
    dp_dtb_bytes = (ROOT / EXPECT["dp2p_dtb"][0]).read_bytes()
    chk("M2 DTB bytes == dp2p-panel.dtb bytes", dtb_m2 == dp_dtb_bytes)
    # compare against the older panel DTB to show the 9 DP-2p additions are kept
    panel_dtb = ROOT / "build/panel-dtb/panel.dtb"
    if panel_dtb.exists():
        base = fdt.parse(panel_dtb.read_bytes())
        added = sorted(set(tree) - set(base))
        removed = sorted(set(base) - set(tree))
        emit(f"  panel->DP-2p: nodes {len(base)} -> {len(tree)}; added={len(added)} removed={len(removed)}")
        for p in added:
            emit(f"    + {p}")
        chk("no node removed vs panel DTB", not removed, str(removed[:3]))
    emit()

    # ---------- 4. kernel config ----------
    emit("### 4. KERNEL CONFIG (M2 vs validated DP-2p)")
    cfg_m2 = read_config(ROOT / EXPECT["config_m2"][0])
    cfg_dp = read_config(ROOT / EXPECT["config_dp2p"][0])
    diff = config_diff(cfg_dp, cfg_m2)
    emit(f"config diff DP-2p -> M2 ({len(diff)} entries):")
    for k, a, b in diff:
        emit(f"  {k}: {a} -> {b}")
    chk("config diff is exactly the 2 intended changes (LOCALVERSION + BTF workaround)",
        len(diff) == 2 and
        dict((k, (a, b)) for k, a, b in diff).get("CONFIG_LOCALVERSION") == ('"-sm8150"', '"-sm8150-panel"') and
        dict((k, (a, b)) for k, a, b in diff).get("CONFIG_MODULE_ALLOW_BTF_MISMATCH") is not None)
    for c in REQUIRED_BUILTIN:
        v = cfg_m2.get(c)
        chk(f"{c} = y", v == "y", str(v))
    chk("CONFIG_MODULE_ALLOW_BTF_MISMATCH not set", cfg_m2.get("CONFIG_MODULE_ALLOW_BTF_MISMATCH", "n") == "n")
    chk("CONFIG_MODULE_COMPRESS_ZSTD = y", cfg_m2.get("CONFIG_MODULE_COMPRESS_ZSTD") == "y")
    chk("CONFIG_LOCALVERSION = -sm8150-panel", cfg_m2.get("CONFIG_LOCALVERSION") == '"-sm8150-panel"')
    chk("CONFIG_MODVERSIONS not set", cfg_m2.get("CONFIG_MODVERSIONS", "n") == "n")
    chk("CONFIG_MODULE_SIG not set", cfg_m2.get("CONFIG_MODULE_SIG", "n") == "n")
    # drivers intentionally shipped as loadable modules (must exist in the -panel tree)
    for c in ("CONFIG_HID_GENERIC", "CONFIG_TYPEC_DP_ALTMODE", "CONFIG_ATH10K_SNOC",
              "CONFIG_BT_QCA", "CONFIG_HID", "CONFIG_USB_HID", "CONFIG_INPUT_EVDEV",
              "CONFIG_WATCHDOG"):
        v = cfg_m2.get(c)
        chk(f"{c} = y or m", v in ("y", "m"), str(v))
    emit()

    # ---------- 5. modules ----------
    emit("### 5. MODULES: ARCHIVES, DEVICE TREE, DEPMOD, VERMAGIC")
    m2_hashes = {}
    for line in (ROOT / "build/m2-dp2p/m2-module-hashes.txt").read_text().splitlines():
        h, p = line.split(None, 1)
        m2_hashes[p.strip()] = h
    m1_hash_file = sha256_file(ROOT / "build/m2-dp2p/m1-module-hashes.txt")
    m2_hash_file = sha256_file(ROOT / "build/m2-dp2p/m2-module-hashes.txt")
    chk("M1 module hash list == M2 module hash list", m1_hash_file == m2_hash_file, f"{len(m2_hashes)} entries")
    emit(f"module count in M2 hash list: {len(m2_hashes)}")
    members_zst = tar_members(ROOT / EXPECT["modules_zst"][0])
    mods = [m for m in members_zst if m.endswith(".ko.zst")]
    chk("M2 tar.zst contains 825 .ko.zst modules", len(mods) == 825, str(len(mods)))
    for req in ("modules.dep", "modules.alias", "modules.builtin", "modules.softdep",
                "modules.symbols", "modules.order", "modules.builtin.modinfo"):
        rel = f"lib/modules/7.0.0-sm8150-panel/{req}"
        chk(f"depmod metadata in archive: {req}", rel in members_zst)
    dep = tar_read_member(ROOT / EXPECT["modules_zst"][0],
                          "lib/modules/7.0.0-sm8150-panel/modules.dep").decode(errors="replace")
    dep_lines = [l for l in dep.splitlines() if l.strip()]
    emit(f"modules.dep entries: {len(dep_lines)}")
    chk("modules.dep paths rooted at the -panel release dir",
        all("7.0.0-sm8150" not in l or "7.0.0-sm8150-panel" in l for l in dep_lines))
    rel_prefix = "lib/modules/7.0.0-sm8150-panel/"
    for key in KEY_MODULES:
        present = (rel_prefix + key) in members_zst
        chk(f"key module in archive: {key}", present)
    # vermagic + BTF from the container ELF audit of the decompressed archive
    audit = ROOT / "artifacts/m2-preflight/module-elf-audit.txt"
    if audit.exists():
        at = audit.read_text(errors="replace")
        vm_hist = re.findall(r"^\s+(\d+)\s+(7\.0\.0-sm8150-panel SMP[^\n]*)$", at, re.M)
        emit(f"archive vermagic histogram: {[(n, v) for n, v in vm_hist]}")
        chk("all 825 archive modules carry vermagic 7.0.0-sm8150-panel",
            len(vm_hist) == 1 and vm_hist[0][0] == "825")
        chk("all 825 archive modules have a .BTF section (magic 0xeb9f)",
            "modules without a usable .BTF: 0" in at and "magic=0xeb9f" in at)
        chk("archive ELF audit result PASS", "# RESULT: PASS" in at)
    else:
        chk("container module ELF audit present", False, str(audit))
    # device manifest captured read-only over SSH
    snap = ROOT / "artifacts/m2-preflight/device-readonly-snapshot-20261122.clean.txt"
    if snap.exists():
        text = snap.read_text(errors="replace")
        m = re.search(r"=== MODULE CONTENT MANIFEST \(-panel\) ===\n(.*?)\n=== VERMAGIC", text, re.S)
        if m:
            dev = {}
            for line in m.group(1).splitlines():
                parts = line.split(None, 1)
                if len(parts) == 2 and parts[0].startswith(tuple("0123456789abcdef")):
                    dev[parts[1].strip()] = parts[0]
            emit(f"device /lib/modules/7.0.0-sm8150-panel manifest entries: {len(dev)}")
            chk("device module tree count == 825", len(dev) == 825, str(len(dev)))
            chk("device module tree is byte-identical to the M2 module archive",
                dev == m2_hashes,
                f"{len(set(dev.items()) & set(m2_hashes.items()))} matching entries")
            if dev != m2_hashes:
                only_dev = set(dev) - set(m2_hashes)
                only_arc = set(m2_hashes) - set(dev)
                emit(f"  only on device: {sorted(only_dev)[:5]}")
                emit(f"  only in archive: {sorted(only_arc)[:5]}")
        # vermagic captured on the device
        vm = re.findall(r"^(7\.0\.0-sm8150-panel SMP[^\n]*)$", text, re.M)
        chk("device rootfs module vermagic samples all -panel", bool(vm) and len(vm) >= 5, f"{len(vm)} samples")
    emit()

    # ---------- 6. summary ----------
    emit("### RESULT")
    emit("ALL CHECKS PASS" if ok_all else "SOME CHECKS FAILED")
    report_path = out / "m2-preflight-verification.txt"
    report_path.write_text("\n".join(report) + "\n", encoding="utf-8")
    print("\n".join(report))
    print(f"\nreport: {report_path}")
    raise SystemExit(0 if ok_all else 1)


if __name__ == "__main__":
    main()
