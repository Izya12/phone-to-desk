#!/usr/bin/env python3
"""Stage B1 verification (typec-only isolation candidate).

Proves that the candidate adds ONLY the Type-C side of Stage B on top of the
installed Stage A DTB, and that MDSS/DP remain exactly as in Stage A.

Usage: verify_stage_b1.py INSTALLED_STAGE_A_DTB STAGE_B1_DTB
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
PIN_STATE = "/soc@0/pinctrl@3100000/fsa-usbc-ana-en"
FSA = "/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42"
FSA_EP = FSA + "/port/endpoint"
CONN = "/soc@0/spmi@c440000/pmic@2/typec@1500/connector"
SBU_EP = CONN + "/ports/port@2/endpoint"
MDSS = "/soc@0/display-subsystem@ae00000"
DP = MDSS + "/displayport-controller@ae90000"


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


def show(pr, name, ph):
    v = pr.get(name)
    if v is None:
        return None
    if is_ref(name):
        if len(v) % 4 == 0 and v:
            return tuple("PH:" + ph.get(c, "?%d" % c)
                         for c in struct.unpack(">%dI" % (len(v)//4), v))
        return v.hex()
    t = v.rstrip(b"\x00")
    try:
        s = t.decode("utf-8")
        if s and all(32 <= ord(c) < 127 for c in s) and b"\x00" not in t:
            return repr(s)
    except Exception:
        pass
    if v and len(v) % 4 == 0:
        return struct.unpack(">%dI" % (len(v)//4), v)
    return v.hex()


def main(installed, candidate):
    a, aph = load(installed)
    b, bph = load(candidate)
    ok = True
    lines = []

    def out(s=""):
        lines.append(s)

    def check(name, cond, detail=""):
        nonlocal ok
        ok &= bool(cond)
        out(("PASS " if cond else "FAIL ") + name + (f"  ({detail})" if detail else ""))

    out("Stage B1 (Type-C isolation) verification")
    out(f"installed Stage A : {installed}")
    out(f"candidate         : {candidate}")
    out(f"nodes             : {len(a)} -> {len(b)}")
    out()

    added = sorted(set(b) - set(a))
    removed = sorted(set(a) - set(b))
    out(f"ADDED NODES ({len(added)})")
    for p in added:
        out(f"  + {p}")
    check("no nodes removed", not removed, str(removed))

    changed = []
    for path in sorted(set(a) & set(b)):
        for k in sorted(set(a[path]) | set(b[path])):
            if k in IGNORE:
                continue
            av = show(a[path], k, aph)
            bv = show(b[path], k, bph)
            if av != bv:
                changed.append((path, k, av, bv))
    out(f"CHANGED PROPERTIES ({len(changed)})")
    for path, k, av, bv in changed:
        out(f"  ~ {path} : {k} = {av} -> {bv}")

    want_nodes = {PIN_STATE, FSA, FSA + "/port", FSA_EP,
                  CONN + "/altmodes", CONN + "/altmodes/displayport",
                  CONN + "/ports/port@2", SBU_EP}
    check("added node set is exactly the Type-C set", set(added) == want_nodes,
          str(sorted(set(added) ^ want_nodes)))
    want_props = {
        ("/soc@0/geniqup@8c0000", "status"),
        ("/soc@0/geniqup@8c0000/i2c@890000", "status"),
        ("/soc@0/geniqup@8c0000/i2c@890000", "clock-frequency"),
    }
    check("changed property set is exactly the Type-C set",
          {(p, k) for (p, k, _, _) in changed} == want_props,
          str(sorted({(p, k) for (p, k, _, _) in changed} ^ want_props)))

    def u32(path, name):
        v = b[path].get(name)
        return None if v is None else struct.unpack(">%dI" % (len(v)//4), v)

    def s(path, name):
        v = b.get(path, {}).get(name)
        return None if v is None else v.rstrip(b"\0")

    check("i2c4 enabled @100 kHz",
          s("/soc@0/geniqup@8c0000/i2c@890000", "status") == b"okay"
          and u32("/soc@0/geniqup@8c0000/i2c@890000", "clock-frequency") == (100000,))
    check("QUPv3 wrapper 0 enabled", s("/soc@0/geniqup@8c0000", "status") == b"okay")
    check("FSA4480 compatible/reg",
          s(FSA, "compatible") == b"fcs,fsa4480" and u32(FSA, "reg") == (0x42,))
    check("FSA4480 mode-switch/orientation-switch/pinctrl",
          "mode-switch" in b[FSA] and "orientation-switch" in b[FSA]
          and s(FSA, "pinctrl-names") == b"default")
    check("GPIO100 pin state",
          s(PIN_STATE, "pins") == b"gpio100" and s(PIN_STATE, "function") == b"gpio"
          and u32(PIN_STATE, "drive-strength") == (2,)
          and "bias-disable" in b[PIN_STATE] and "output-low" in b[PIN_STATE])
    check("altmode svid/vdo",
          b[CONN + "/altmodes/displayport"].get("svid") == struct.pack(">H", 0xFF01)
          and b[CONN + "/altmodes/displayport"].get("vdo") == struct.pack(">I", 0x00001C46))

    def ref(path, prop):
        v = b.get(path, {}).get(prop)
        if not v or len(v) != 4:
            return None
        return bph.get(struct.unpack(">I", v)[0])

    check("connector port@0/1 links unchanged",
          ref(CONN + "/ports/port@0/endpoint", "remote-endpoint")
          == "/soc@0/usb@a6f8800/usb@a600000/ports/port@0/endpoint"
          and ref(CONN + "/ports/port@1/endpoint", "remote-endpoint")
          == "/soc@0/phy@88e8000/ports/port@0/endpoint")
    check("connector port@2 <-> FSA4480",
          ref(SBU_EP, "remote-endpoint") == FSA_EP and ref(FSA_EP, "remote-endpoint") == SBU_EP)
    check("FSA4480 pinctrl-0 -> GPIO100 state", ref(FSA, "pinctrl-0") == PIN_STATE)

    # display must be untouched
    check("mdss still disabled", s(MDSS, "status") == b"disabled")
    check("mdss_dp still disabled", s(DP, "status") == b"disabled")
    check("no data-lanes introduced", "data-lanes" not in b[DP + "/ports/port@1/endpoint"])
    check("no FSA4480 data-lanes mapping", "data-lanes" not in b[FSA])

    # Stage A + protected subsystems
    stage_a_props = [
        ("/soc@0/spmi@c440000/pmic@2/typec@1500", "status"),
        ("/soc@0/spmi@c440000/pmic@2/typec@1500", "vdd-pdphy-supply"),
        (CONN, "compatible"), (CONN, "power-role"), (CONN, "data-role"),
        (CONN, "self-powered"), (CONN, "source-pdos"), (CONN, "sink-pdos"),
        (CONN, "op-sink-microwatt"),
        ("/soc@0/usb@a6f8800/usb@a600000", "dr_mode"),
        ("/soc@0/usb@a6f8800/usb@a600000", "usb-role-switch"),
        ("/soc@0/phy@88e8000", "orientation-switch"),
        ("/soc@0/spmi@c440000/pmic@2/usb-vbus-regulator@1100", "status"),
        ("/soc@0/spmi@c440000/pmic@2/usb-vbus-regulator@1100", "regulator-min-microamp"),
        ("/soc@0/spmi@c440000/pmic@2/usb-vbus-regulator@1100", "regulator-max-microamp"),
    ]
    for path, prop in stage_a_props:
        check(f"Stage A preserved: {path.split('/')[-1]}.{prop}",
              a.get(path, {}).get(prop) == b.get(path, {}).get(prop))

    ufs = "/soc@0/ufshc@1d84000"
    check("UFS node byte-identical + gear 3",
          a[ufs] == b[ufs] and struct.unpack(">I", b[ufs]["limit-hs-gear"])[0] == 3)
    uart = "/soc@0/geniqup@cc0000/serial@c8c000"
    check("BT UART + bluetooth byte-identical",
          a[uart] == b[uart] and a[uart + "/bluetooth"] == b[uart + "/bluetooth"])
    check("hsuart0 alias preserved", a["/aliases"].get("hsuart0") == b["/aliases"].get("hsuart0"))
    check("no unrelated node changed",
          all((p, k) in want_props or p.startswith((PIN_STATE, FSA,
                                                    CONN + "/altmodes", CONN + "/ports/port@2"))
              for (p, k, _, _) in changed))

    out()
    out("RESULT: " + ("ALL CHECKS PASS" if ok else "FAILURES PRESENT"))
    print("\n".join(lines) + "\n")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2]))
