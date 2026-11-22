#!/usr/bin/env python3
"""Build a GEM case stimulus/expected pair from a full-design Verilator VCD.

  extract_ref.py <netlist.gv> <ref.vcd> <stim.vcd> <expected.vcd> [ref scope]

Both outputs are flat (scope `gem_top_module`), use whole-vector declarations
with the netlist top-level port names and widths, keep the reference
timestamps, and emit value changes only. Because both files come from the same
reference dump, the pair is consistent by construction; the script also checks
that every port was found and that no port width disagrees with the netlist.
"""
import re
import sys

VAR_RE = re.compile(r"\$var\s+(\w+)\s+(\d+)\s+(\S+)\s+([^\s$]+)")
MOD_RE = re.compile(r"^\s*module\s+(\w+)\s*\(", re.M)


def parse_netlist_ports(path):
    """Return [(name, width, is_input)] for the last top module in the file."""
    text = open(path, errors="replace").read()
    mods = list(MOD_RE.finditer(text))
    if not mods:
        raise SystemExit("no module header in %s" % path)
    start = mods[-1].start()
    body = text[start:]
    # port declarations up to the first endmodule
    end = body.find("endmodule")
    body = body[:end]
    ports = []
    order = re.search(r"module\s+\w+\s*\(([^;]*)\)", body, re.S)
    if not order:
        raise SystemExit("cannot parse port list")
    for raw in order.group(1).split(","):
        name = raw.strip().split()[-1] if raw.strip() else ""
        if not name:
            continue
        ports.append(name)

    decl = {}
    for m in re.finditer(r"^\s*(input|output|inout)\s+(?:wire\s+|reg\s+)?(?:\[(\d+):(\d+)\]\s*)?([^;]+);", body, re.M):
        kind, msb, lsb, names = m.groups()
        width = (int(msb) - int(lsb) + 1) if msb is not None else 1
        rng = (int(msb), int(lsb)) if msb is not None else None
        for n in names.split(","):
            n = n.strip()
            if not n:
                continue
            decl.setdefault(n, []).append((width, kind, rng))
    out = []
    for p in ports:
        if p in decl:
            width, kind, rng = decl[p][0]
            out.append((p, width, kind != "output", rng))
    return out


def strip_name(name):
    return re.sub(r"\[\d+(?::\d+)?\]$", "", name)


def main():
    if len(sys.argv) < 5:
        raise SystemExit(__doc__)
    netlist, ref, out_stim, out_expected = sys.argv[1:5]
    scope = sys.argv[5] if len(sys.argv) > 5 else "TOP.rtlsim_shim.vortex"

    ports = parse_netlist_ports(netlist)
    if not ports:
        raise SystemExit("no ports parsed from netlist")

    lines = open(ref).read().splitlines()
    # scan the header: var id -> (base name, width), only in the target scope
    scopes = []
    cand = {}
    start = None
    for i, line in enumerate(lines):
        s = line.strip()
        if s.startswith("$scope"):
            scopes.append(s.split()[2])
        elif s.startswith("$upscope"):
            if scopes:
                scopes.pop()
        elif s.startswith("$var"):
            m = VAR_RE.match(s)
            if not m:
                continue
            _typ, width, ident, name = m.groups()
            if scope and ".".join(scopes) != scope:
                continue
            cand.setdefault(strip_name(name), []).append((int(width), ident, name))
        elif s.startswith("$enddefinitions"):
            start = i + 1
            break
    if start is None:
        raise SystemExit("no $enddefinitions")

    chosen = {}
    for name, width, _is_input, _rng in ports:
        options = [c for c in cand.get(name, []) if c[0] == width]
        if not options:
            raise SystemExit("port %s (width %d) not found; candidates: %s"
                             % (name, width, cand.get(name)))
        # Prefer plain names (no vx_ alias duplicates) and index [0].
        options.sort(key=lambda c: (c[2].startswith("vx_"), c[2]))
        chosen[name] = options[0][1]

    ident2port = {ident: name for name, ident in chosen.items()}
    t = 0
    hist = {name: [] for name, _, _, _ in ports}
    for line in lines[start:]:
        s = line.strip()
        if not s:
            continue
        if s[0] == "#":
            t = int(s[1:])
        elif s[0] in "01xzXZ":
            name = ident2port.get(s[1:])
            if name is None:
                continue
            v = 0 if s[0] in "0xXzZ" else 1
            h = hist[name]
            if not h or h[-1][1] != v:
                h.append((t, v))
        elif s[0] in "bB":
            parts = s.split()
            if len(parts) != 2:
                continue
            name = ident2port.get(parts[1])
            if name is None:
                continue
            bits = parts[0][1:].replace("x", "0").replace("z", "0")
            v = int(bits, 2) if bits else 0
            h = hist[name]
            if not h or h[-1][1] != v:
                h.append((t, v))

    empty = [n for n, h in hist.items() if not h]
    if empty:
        raise SystemExit("no transitions captured for: %s" % empty)

    def emit(path, keep):
        ids = {}
        for i, (name, _w, _in, _rng) in enumerate(ports):
            if name in keep:
                ids[name] = chr(33 + len(ids))
        out = ["$timescale 1ps $end", "$scope module gem_top_module $end"]
        for name, w, _in, rng in ports:
            if name not in keep:
                continue
            if rng is None:
                out.append("$var wire %d %s %s $end" % (w, ids[name], name))
            else:
                out.append("$var wire %d %s %s [%d:%d] $end"
                           % (w, ids[name], name, rng[0], rng[1]))
        out += ["$upscope $end", "$enddefinitions $end"]
        widths = {n: w for n, w, _in, _rng in ports}
        cur = {n: 0 for n in keep}
        ptr = {n: 0 for n in keep}
        times = sorted({t for n in keep for t, _ in hist[n]})
        lines = []
        for t in times:
            changed = []
            for name in keep:
                h = hist[name]
                i = ptr[name]
                v = cur[name]
                while i < len(h) and h[i][0] <= t:
                    v = h[i][1]
                    i += 1
                if i != ptr[name]:
                    ptr[name] = i
                    cur[name] = v
                    changed.append(name)
            if not changed:
                continue
            lines.append("#%d" % t)
            for name in changed:
                w = widths[name]
                if w == 1:
                    lines.append("%d%s" % (cur[name], ids[name]))
                else:
                    lines.append("b%s %s" % (format(cur[name], "0%db" % w), ids[name]))
        out.extend(lines)
        out.append("")
        open(path, "w").write("\n".join(out))

    inputs = {n for n, _w, is_in, _rng in ports if is_in}
    emit(out_stim, inputs)
    emit(out_expected, {n for n, _w, _is_in, _rng in ports})
    print("ports: %d (%d inputs)" % (len(ports), len(inputs)))
    print("timestamps: %d" % len({t for h in hist.values() for t, _ in h}))
    print("wrote %s and %s" % (out_stim, out_expected))


if __name__ == "__main__":
    main()
