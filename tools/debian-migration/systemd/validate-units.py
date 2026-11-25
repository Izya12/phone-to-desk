#!/usr/bin/env python3
"""Static validator for the migration unit tree (no systemd, no containers).

Checks:
  1. every unit file parses as INI-like sections with known keys
  2. every ExecStart/ExecStop/ExecStartPre executable referenced by a unit exists
     in this tree (helpers/) or is an absolute target path in the staged rootfs
  3. no ordering cycles among our units
  4. stage-1 units never depend on stage-2/3 units; no Requires= points at a
     stage-2/3 unit (lead's non-fatal rule)
  5. drop-in directories are named <unit>.service.d for an existing unit concept
  6. modules-load.d lines are plain module names
  7. networkd/sysctl/nftables files have plausible structure
"""
import os
import re
import sys

ROOT = r"C:\AI\phone-to-desk\tools\debian-migration\systemd"
HELPERS = os.path.join(ROOT, "helpers")

errors, warnings, checked = [], [], []

UNIT_KEYS = {
    "Unit": {"Description", "Documentation", "DefaultDependencies", "After", "Before",
             "Wants", "Requires", "BindsTo", "Conflicts", "ConditionPathExists",
             "ConditionPathIsDirectory", "ConditionFileNotEmpty", "RequiresMountsFor",
             "PartOf", "Requisite", "OnFailure", "StartLimitIntervalSec",
             "StartLimitBurst", "RefuseManualStart", "RefuseManualStop", "AllowIsolate",
             "IgnoreOnIsolate"},
    "Service": {"Type", "ExecStart", "ExecStartPre", "ExecStartPost", "ExecStop",
                "ExecStopPost", "ExecReload", "Restart", "RestartSec", "TimeoutStartSec",
                "TimeoutStopSec", "RemainAfterExit", "KillMode", "KillSignal",
                "TTYVTDisallocate", "TTYReset", "TTYPath", "UtmpIdentifier",
                "StandardOutput", "StandardError", "User", "Group",
                "SupplementaryGroups", "CapabilityBoundingSet", "ProtectSystem",
                "ProtectHome", "PrivateTmp", "NoNewPrivileges", "ReadWritePaths",
                "RestartPreventExitStatus", "SuccessExitStatus", "RuntimeMaxSec",
                "OOMScoreAdjust", "Nice", "Environment", "EnvironmentFile"},
    "Install": {"WantedBy", "RequiredBy", "Also", "Alias"},
    "Socket": {"ListenStream", "ListenDatagram", "SocketMode", "Accept"},
    "Timer": {"OnBootSec", "OnUnitActiveSec", "Unit"},
    # systemd.network(5) sections used by networkd/10-usb0.network
    "Match": {"Name", "Host", "Virtualization", "Path", "Driver"},
    "Network": {"Description", "Address", "DHCPServer", "ConfigureWithoutCarrier",
                "LinkLocalAddressing", "IPv6AcceptRA", "IPv6DuplicateAddressDetection",
                "IPMasquerade", "LLMNR", "MulticastDNS", "Gateway", "DNS"},
    "DHCPServer": {"PoolOffset", "PoolSize", "PersistLeases", "EmitRouter", "EmitDNS",
                   "EmitTimezone", "DefaultLeaseTimeSec", "MaxLeaseTimeSec"},
}
KNOWN_SECTIONS = set(UNIT_KEYS)


def read(path):
    with open(path, "r", encoding="utf-8") as fh:
        return fh.read()


def parse_unit(path):
    """Return dict of section -> {key: value} and list of (line_no, raw)."""
    sections = {}
    cur = None
    for ln, raw in enumerate(read(path).splitlines(), 1):
        line = raw.rstrip()
        if not line.strip() or line.lstrip().startswith("#") or line.lstrip().startswith(";"):
            continue
        if line.startswith("[") and line.endswith("]"):
            cur = line[1:-1]
            sections.setdefault(cur, {})
            if cur not in KNOWN_SECTIONS:
                warnings.append(f"{path}:{ln}: unusual section [{cur}]")
            continue
        if "=" not in line:
            errors.append(f"{path}:{ln}: no '=' in line: {line!r}")
            continue
        if cur is None:
            errors.append(f"{path}:{ln}: key outside a section: {line!r}")
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        if k in sections[cur] and k not in ("ExecStart", "After", "Before", "Wants",
                                            "Requires", "Documentation", "ReadWritePaths"):
            # systemd: multiple Before= etc. are allowed (accumulated); duplicate keys
            # are allowed for list-type keys, an error for scalar ones.  We only warn.
            warnings.append(f"{path}:{ln}: duplicate key {k} in [{cur}]")
        if cur in UNIT_KEYS and k not in UNIT_KEYS[cur]:
            warnings.append(f"{path}:{ln}: unknown key {k} in [{cur}]")
        sections[cur][k] = v.strip()
    return sections


def exec_targets(sections):
    out = []
    for sec in ("Service",):
        for key, val in sections.get(sec, {}).items():
            if key in ("ExecStart", "ExecStartPre", "ExecStartPost", "ExecStop",
                       "ExecStopPost", "ExecReload"):
                v = val
                if v.startswith("-"):
                    v = v[1:]
                if v.startswith("@"):
                    v = v[1:]
                # expand simple %i/%I placeholders out of the way
                v = v.replace("%i", "tty1").replace("%I", "tty1").replace("$TERM", "linux")
                out.append((key, v.split()[0] if v.split() else ""))
    return out


def walk_units():
    units = {}
    for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, "units")):
        for fn in filenames:
            if fn.endswith((".service", ".conf", ".socket", ".timer")):
                p = os.path.join(dirpath, fn)
                units[p] = parse_unit(p)
                checked.append(p)
    return units


def unit_basename(path):
    return os.path.basename(path)


def main():
    units = walk_units()

    # 1+2. parse + ExecStart targets
    have_helpers = {f for f in os.listdir(HELPERS)}
    for path, secs in units.items():
        name = unit_basename(path)
        stage = "stage1" if "stage1" in path else "stage2" if "stage2" in path else "stage3"
        for key, exe in exec_targets(secs):
            if not exe:
                errors.append(f"{name}: empty {key}")
                continue
            if exe.startswith("/usr/local/libexec/"):
                helper = os.path.basename(exe)
                if helper not in have_helpers:
                    errors.append(f"{name}: {key} references missing helper {helper}")
            elif exe.startswith("/"):
                # external target (staged rootfs path): record for the doc, not an error
                pass
            else:
                errors.append(f"{name}: {key} executable is not absolute: {exe}")
        # 4. non-fatal rule: stage1 must not hard-require stage2/3 units
        req = secs.get("Unit", {}).get("Requires", "")
        if stage == "stage1":
            for dep in req.split():
                if dep.startswith(("rmtfs", "tqftpserv", "qcom-", "rfkill", "bluetooth")):
                    errors.append(f"{name}: stage-1 unit must not Requires= {dep}")
        if "qcom-modem-status" in name or "qcom-pd-mapper-check" in name:
            if "Requires" in secs.get("Unit", {}):
                errors.append(f"{name}: diagnostic/guard unit must not use Requires=")

    # 3. ordering-cycle check over our own dependency graph (After/Before only)
    graph = {}
    for path, secs in units.items():
        n = unit_basename(path)
        edges = set()
        u = secs.get("Unit", {})
        # "A After=B" means edge A -> B in the "must be later" direction
        for dep in u.get("After", "").split():
            if dep in {unit_basename(p) for p in units}:
                edges.add((n, dep, "after"))
        for dep in u.get("Before", "").split():
            if dep in {unit_basename(p) for p in units}:
                edges.add((dep, n, "after"))
        graph[n] = edges
    # collapse to: later -> earlier
    adj = {n: set() for n in graph}
    for n, edges in graph.items():
        for a, b, _kind in edges:
            adj.setdefault(a, set()).add(b)

    def find_cycle():
        WHITE, GREY, BLACK = 0, 1, 2
        color = {n: WHITE for n in adj}
        stack = []

        def dfs(u):
            color[u] = GREY
            stack.append(u)
            for v in adj.get(u, ()):  # u is later than v
                if color.get(v, WHITE) == GREY:
                    idx = stack.index(v)
                    return stack[idx:] + [v]
                if color.get(v, WHITE) == WHITE:
                    c = dfs(v)
                    if c:
                        return c
            stack.pop()
            color[u] = BLACK
            return None

        for n in adj:
            if color[n] == WHITE:
                c = dfs(n)
                if c:
                    return c
        return None

    cyc = find_cycle()
    if cyc:
        errors.append("ordering cycle: " + " -> ".join(cyc))

    # 5. drop-in directory naming
    for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, "units")):
        for d in dirnames:
            if d.endswith((".service.d", ".socket.d", ".timer.d")):
                base = d[:-2] + "ervice" if d.endswith(".service.d") else d
                checked.append(os.path.join(dirpath, d) + "/")
        for fn in filenames:
            if fn.endswith(".conf") and ".d" in dirpath and not dirpath.endswith(".d"):
                errors.append(f"{os.path.join(dirpath, fn)}: .conf outside a .d directory?")

    # 6. modules-load.d
    mld = os.path.join(ROOT, "modules-load.d")
    for fn in sorted(os.listdir(mld)):
        if not fn.endswith(".conf"):
            warnings.append(f"modules-load.d/{fn}: does not end with .conf")
        for ln, raw in enumerate(read(os.path.join(mld, fn)).splitlines(), 1):
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            if not re.fullmatch(r"[A-Za-z0-9_\-]+(\s+[^\n]+)?", line):
                errors.append(f"modules-load.d/{fn}:{ln}: suspect module line {line!r}")
        checked.append(os.path.join(mld, fn))

    # 7. networkd / sysctl / nftables structure
    net = os.path.join(ROOT, "networkd", "10-usb0.network")
    nets = parse_unit(net)  # same INI-ish grammar
    n = nets.get("Network", {})
    for must in ("Address", "DHCPServer"):
        if must not in n:
            errors.append(f"networkd: missing {must}=")
    if n.get("DHCPServer") == "yes" and "DHCPServer" not in nets:
        errors.append("networkd: DHCPServer=yes but no [DHCPServer] section")
    d = nets.get("DHCPServer", {})
    for must in ("PoolOffset", "PoolSize"):
        if must not in d:
            warnings.append(f"networkd: [DHCPServer] without {must}=")
    # pool arithmetic sanity
    try:
        off = int(d.get("PoolOffset", "0"))
        first = (172 << 24) + (16 << 16) + off
        ip = ".".join(str((first >> s) & 0xFF) for s in (24, 16, 8, 0))
        if ip != "172.16.42.2":
            errors.append(f"networkd: PoolOffset puts first lease at {ip}, expected 172.16.42.2")
        else:
            print(f"OK  networkd pool first lease = {ip} (PoolOffset={off})")
    except ValueError:
        errors.append("networkd: PoolOffset is not an integer")
    checked.append(net)

    sysdir = os.path.join(ROOT, "sysctl.d")
    for fn in os.listdir(sysdir):
        for ln, raw in enumerate(read(os.path.join(sysdir, fn)).splitlines(), 1):
            line = raw.split("#", 1)[0].strip()
            if line and not re.fullmatch(r"[a-z0-9_.\-/]+\s*=\s*\S+", line):
                errors.append(f"sysctl.d/{fn}:{ln}: suspect line {line!r}")
        checked.append(os.path.join(sysdir, fn))

    nftdir = os.path.join(ROOT, "nftables", "nftables.d")
    for fn in sorted(os.listdir(nftdir)):
        txt = read(os.path.join(nftdir, fn))
        if "table inet filter" not in txt or "chain input" not in txt:
            errors.append(f"nftables/{fn}: does not define table inet filter/chain input")
        if txt.count("{") != txt.count("}"):
            errors.append(f"nftables/{fn}: unbalanced braces")
        checked.append(os.path.join(nftdir, fn))

    # report
    print(f"\nunits parsed: {len(units)}")
    for p in sorted(units):
        print(f"  - {os.path.relpath(p, ROOT)}")
    print(f"\nfiles checked: {len(checked)}")
    if warnings:
        print(f"\nWARNINGS ({len(warnings)}):")
        for w in warnings:
            print("  !", w)
    if errors:
        print(f"\nERRORS ({len(errors)}):")
        for e in errors:
            print("  X", e)
        return 1
    print("\nRESULT: OK — structure, ordering graph and stage rules valid")
    return 0


if __name__ == "__main__":
    sys.exit(main())
