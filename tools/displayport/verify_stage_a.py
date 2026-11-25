#!/usr/bin/env python3
"""Stage A verification: exact property-level comparison of the candidate DTB
against the exact installed DTB, plus protection checks for the working
subsystems (UFS HS-G3 cap, Bluetooth, aliases) and graph resolution.

No libfdt and no device access: parses the two blobs directly.

Usage: verify_stage_a.py INSTALLED_DTB CANDIDATE_DTB
"""
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from fdt_overlay_sim import Fdt

PHANDLE_PROPS = {
    "clocks", "assigned-clocks", "assigned-clock-parents", "resets", "phys",
    "power-domains", "iommus", "dmas", "io-channels", "operating-points-v2",
    "required-opps", "remote-endpoint", "interrupt-parent", "pinctrl-0",
    "pinctrl-1", "interconnects", "msi-parent", "phandle", "linux,phandle",
    "pwms", "mboxes", "qcom,smem", "memory-region", "nvmem",
}
IGNORE = {"phandle", "linux,phandle"}


def load(path):
    f = Fdt(Path(path).read_bytes())
    nodes = {}
    for n in f.iter_nodes():
        nodes[n.path()] = {k: f.getprop(n, k) for k in n.props}
    ph = {}
    for p, props in nodes.items():
        v = props.get("phandle")
        if v and len(v) == 4:
            ph[struct.unpack(">I", v)[0]] = p
    return nodes, ph


def is_ref(name):
    return name in PHANDLE_PROPS or name.endswith("-supply") or name.endswith("-supplies")


def decode(pr, name, ph):
    v = pr.get(name)
    if v is None:
        return None
    text = v.rstrip(b"\x00")
    if not is_ref(name):
        try:
            s = text.decode("utf-8")
            if s and all(32 <= ord(c) < 127 for c in s) and b"\x00" not in text:
                return ("str", s)
        except Exception:
            pass
        if len(v) % 4 == 0 and len(v):
            return ("cells", struct.unpack(">%dI" % (len(v)//4), v))
        return ("bytes", v.hex())
    if len(v) % 4:
        return ("raw", v.hex())
    cells = struct.unpack(">%dI" % (len(v)//4), v)
    out = []
    for c in cells:
        out.append("PH:" + ph.get(c, "?%d" % c))
    return ("ref", tuple(out))


def show(val):
    if val is None:
        return "MISSING"
    kind, v = val
    if kind == "str":
        return repr(v)
    if kind in ("cells", "ref"):
        return "[" + ", ".join(x.split("/")[-1] if isinstance(x, str) and x.startswith("PH:") else str(x) for x in v) + "]"
    return v


def main(installed, candidate):
    a, aph = load(installed)
    b, bph = load(candidate)

    lines = []
    ok = True

    def out(s=""):
        lines.append(s)

    out("Stage A device-tree verification")
    out(f"installed : {installed}")
    out(f"candidate : {candidate}")
    out(f"nodes     : {len(a)} -> {len(b)}")
    out()

    added = sorted(set(b) - set(a))
    removed = sorted(set(a) - set(b))
    out(f"ADDED NODES ({len(added)})")
    for p in added:
        out(f"  + {p}")
        for k, v in b[p].items():
            out(f"      {k} = {show(decode(b[p], k, bph))}")
    out()
    if removed:
        ok = False
        out(f"REMOVED NODES ({len(removed)})  <-- UNEXPECTED")
        for p in removed:
            out(f"  - {p}")
        out()
    else:
        out("REMOVED NODES (0)")

    changed = []
    for path in sorted(set(a) & set(b)):
        for k in sorted(set(a[path]) | set(b[path])):
            if k in IGNORE:
                continue
            av = decode(a[path], k, aph)
            bv = decode(b[path], k, bph)
            if av != bv:
                changed.append((path, k, av, bv))
    out()
    out(f"CHANGED PROPERTIES ({len(changed)})")
    for path, k, av, bv in changed:
        out(f"  ~ {path} : {k} = {show(av)} -> {show(bv)}")

    # ---- protection checks -------------------------------------------------
    out()
    out("PROTECTED SUBSYSTEM CHECKS")

    def check(name, cond, detail=""):
        nonlocal ok
        ok &= bool(cond)
        out(("PASS " if cond else "FAIL ") + name + (f"  ({detail})" if detail else ""))

    ufs = "/soc@0/ufshc@1d84000"
    gear = b[ufs].get("limit-hs-gear")
    check("UFS node present in both", ufs in a and ufs in b)
    check("UFS limit-hs-gear = <3> preserved",
          gear is not None and struct.unpack(">I", gear)[0] == 3)
    changed_ufs = [k for (p, k, _, _) in changed if p == ufs]
    check("no other UFS property changed", not changed_ufs, str(changed_ufs))
    check("UFS controller status unchanged",
          a[ufs].get("status") == b[ufs].get("status"),
          str(b[ufs].get("status", b"").rstrip(b"\0")))
    ufsp = "/soc@0/phy@1d87000"
    check("UFS PHY node untouched", a.get(ufsp) == b.get(ufsp))

    uart = "/soc@0/geniqup@cc0000/serial@c8c000"
    bt = uart + "/bluetooth"
    check("BT UART node present", uart in b)
    check("BT child node present", bt in b)
    check("BT compatible preserved",
          b[bt].get("compatible", b"").rstrip(b"\0") == b"qcom,wcn3990-bt")
    check("BT max-speed preserved", b[bt].get("max-speed") == a[bt].get("max-speed"),
          str(struct.unpack(">I", b[bt]["max-speed"])[0]))
    for p in ("vddio-supply", "vddxo-supply", "vddrf-supply", "vddch0-supply",
              "firmware-name"):
        check(f"BT {p} byte-identical", a[bt].get(p) == b[bt].get(p))
    check("BT interrupt config unchanged (plain GIC, no wake IRQ)",
          a[uart].get("interrupts") == b[uart].get("interrupts") and
          "interrupts-extended" not in b[uart])
    check("hsuart0 alias preserved",
          b["/aliases"].get("hsuart0") == a["/aliases"].get("hsuart0"))
    check("UFS/BT nodes not affected by any change",
          not [1 for (p, _, _, _) in changed if p.startswith(ufs) or p.startswith(uart)])

    # no MDSS / DP / FSA4480 / altmode in Stage A
    check("mdss still disabled", b["/soc@0/display-subsystem@ae00000"].get("status").rstrip(b"\0") == b"disabled")
    check("mdss_dp still disabled",
          b["/soc@0/display-subsystem@ae00000/displayport-controller@ae90000"].get("status").rstrip(b"\0") == b"disabled")
    check("no DP altmode node", not any("altmodes" in p for p in b))
    check("no FSA4480 node", not any("typec-mux" in p or "fsa4480" in p.lower() for p in b))
    check("i2c4 / qupv3_id_0 untouched",
          a.get("/soc@0/geniqup@8c0000/i2c@890000") == b.get("/soc@0/geniqup@8c0000/i2c@890000"))

    # ---- expected change set ----------------------------------------------
    out()
    out("EXPECTED CHANGE SET")
    want_nodes = {
        "/soc@0/spmi@c440000/pmic@2/typec@1500/connector",
        "/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports",
        "/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@0",
        "/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@0/endpoint",
        "/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@1",
        "/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@1/endpoint",
    }
    check("added node set is exactly the connector subtree", set(added) == want_nodes)
    check("no unexpected property changes",
          len(changed) == 10,
          ", ".join(f"{Path(p).name}:{k}" for p, k, _, _ in changed))

    # ---- graph resolution --------------------------------------------------
    out()
    out("GRAPH RESOLUTION")
    ph_b = bph
    con = "/soc@0/spmi@c440000/pmic@2/typec@1500/connector"

    def ref(path, prop):
        v = b[path].get(prop)
        if not v or len(v) != 4:
            return None
        return ph_b.get(struct.unpack(">I", v)[0])

    pairs = [
        (con + "/ports/port@0/endpoint", "remote-endpoint",
         "/soc@0/usb@a6f8800/usb@a600000/ports/port@0/endpoint"),
        ("/soc@0/usb@a6f8800/usb@a600000/ports/port@0/endpoint", "remote-endpoint",
         con + "/ports/port@0/endpoint"),
        (con + "/ports/port@1/endpoint", "remote-endpoint",
         "/soc@0/phy@88e8000/ports/port@0/endpoint"),
        ("/soc@0/phy@88e8000/ports/port@0/endpoint", "remote-endpoint",
         con + "/ports/port@1/endpoint"),
    ]
    for path, prop, want in pairs:
        got = ref(path, prop)
        check(f"{path.split('/')[-2]}/{path.split('/')[-1]}.{prop} -> {want.split('/')[-3:]}",
              got == want, str(got))

    for ep in (con + "/ports/port@0/endpoint", con + "/ports/port@1/endpoint",
               "/soc@0/usb@a6f8800/usb@a600000/ports/port@0/endpoint",
               "/soc@0/phy@88e8000/ports/port@0/endpoint"):
        check(f"{ep.split('/')[-3]}/{ep.split('/')[-1]} has a phandle", ep in bph.values())

    cons = [
        ("/soc@0/spmi@c440000/pmic@2/typec@1500", "vdd-pdphy-supply",
         "/soc@0/rsc@18200000/pm8150-rpmh-regulators/ldo2"),
    ]
    for path, prop, want in cons:
        check(f"{path.split('/')[-1]}.{prop} -> ldo2", ref(path, prop) == want)

    out()
    out("RESULT: " + ("ALL CHECKS PASS" if ok else "FAILURES PRESENT"))
    report = "\n".join(lines) + "\n"
    print(report)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2]))
