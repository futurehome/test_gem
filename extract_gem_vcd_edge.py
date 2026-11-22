#!/usr/bin/env python3
"""Extract a GEM input VCD from a Verilator VCD, quantized to clock edges.

The raw trace has ~37k time points for 1394 cycles (Verilator writes a point
whenever any traced signal settles). GEM steps once per VCD time point, so the
CPU reference would take hours. The Vortex top is fully synchronous: only the
values present just before each rising clock edge matter, so keep exactly two
points per cycle -- inputs (t-1ps) then clk rising (t), and clk falling.

Usage: extract_gem_vcd_edge.py <in.vcd> <out.vcd> [scope-suffix]
"""
import re
import sys

INPUTS = [
    ("reset", 1),
    ("mem_req_ready", 1), ("mem_rsp_valid", 1),
    ("mem_rsp_data", 512), ("mem_rsp_tag", 12),
    ("dcr_req_valid", 1), ("dcr_req_rw", 1),
    ("dcr_req_addr", 12), ("dcr_req_data", 32),
    ("start", 1),
]
VAR_RE = re.compile(r"\$var\s+(\w+)\s+(\d+)\s+(\S+)\s+([^\s$]+)(?:\s*\[(\d+):(\d+)\])?\s*\$end")
RANGED = {"mem_req_ready", "mem_rsp_valid"}
# vcd-ng only accepts short value-change identifiers.
IDS = {name: chr(ord("a") + i) for i, (name, _) in enumerate([("clk", 1)] + INPUTS)}


def main(src, dst, suffix="vortex"):
    lines = open(src).read().splitlines()
    scopes, vars_ = [], []
    for i, line in enumerate(lines):
        s = line.strip()
        if s.startswith("$scope"):
            scopes.append(s.split()[2])
        elif s.startswith("$upscope"):
            if scopes:
                scopes.pop()
        elif s.startswith("$var"):
            m = VAR_RE.match(s)
            if m:
                _t, w, ident, name, msb, lsb = m.groups()
                vars_.append((tuple(scopes), name, msb, lsb, ident, int(w)))
        elif s.startswith("$enddefinitions"):
            start = i + 1
            break
    else:
        raise SystemExit("no $enddefinitions")

    cands = sorted({".".join(v[0]) for v in vars_ if v[0] and v[0][-1] == suffix})
    if not cands:
        raise SystemExit("no scope ending in %r" % suffix)
    scope = cands[0]

    # canonical base -> traced ident (prefer whole-vector var, else index 0)
    sel = {}
    for sc, name, msb, lsb, ident, w in vars_:
        if ".".join(sc) != scope:
            continue
        base = re.sub(r"\[\d+\]$", "", name)
        bit = re.search(r"\[(\d+)\]$", name)
        bit = int(bit.group(1)) if bit else None
        if base not in sel or (bit in (None, 0) and w > 1 and sel[base][3] <= 1):
            sel[base] = (ident, msb, lsb, w, bit)

    clk_id = sel["clk"][0]
    val = {}
    clk = 0

    def cur(name, width):
        ent = sel.get(name)
        if not ent:
            return "0" * width
        ident, msb, lsb, w, bit = ent
        v = val.get(ident)
        if v is None:
            return "0" * width
        return format(v, "0%db" % w)[-width:]

    def snapshot():
        return {name: cur(name, width) for name, width in INPUTS}

    out = []
    last = {"clk": None}

    def emit_inputs(t, snap):
        changed = [(n, w, v) for (n, w) in INPUTS for v in [snap[n]] if last.get(n) != v]
        if not changed:
            return
        out.append("#%d" % t)
        for n, w, v in changed:
            last[n] = v
            ident = IDS[n]
            if w > 1 or n in RANGED:
                out.append("b%s %s" % (v, ident))
            else:
                out.append("%s%s" % (v, ident))

    def emit_clk(t, v):
        if last.get("clk") == v:
            return
        last["clk"] = v
        out.append("#%d" % t)
        out.append("%s%s" % (v, IDS["clk"]))

    # Apply the dump's t=0 values first: reset is asserted there, and emitting
    # the empty initial state would leave the DUT out of reset for one cycle.
    idents = {v[0] for v in sel.values()}
    for line in lines[start:]:
        sline = line.strip()
        if not sline:
            continue
        if sline[0] == "#":
            if int(sline[1:]) > 0:
                break
            continue
        if sline[0] in "01xz" and sline[1:] in idents:
            val[sline[1:]] = int(sline[0], 2) if sline[0] in "01" else 0
        elif sline[0] == "b":
            parts = sline.split()
            if len(parts) == 2 and parts[1] in idents:
                bits = parts[0][1:].replace("x", "0").replace("z", "0")
                try:
                    val[parts[1]] = int(bits, 2)
                except ValueError:
                    pass

    # initial snapshot at t=0, clock low
    emit_inputs(0, snapshot())
    emit_clk(0, 0)

    t = 0
    for line in lines[start:]:
        s = line.strip()
        if not s:
            continue
        if s[0] == "#":
            t = int(s[1:])
            continue
        if s[0] in "01xz":
            ident = s[1:]
            if ident == clk_id:
                new = int(s[0]) if s[0] in "01" else 0
                if clk == 0 and new == 1:
                    # setup values just before the edge
                    emit_inputs(max(t - 1, 0), snapshot())
                    emit_clk(t, 1)
                elif clk == 1 and new == 0:
                    emit_clk(t, 0)
                clk = new
            elif ident in {v[0] for v in sel.values()}:
                val[ident] = int(s[0], 2) if s[0] in "01" else 0
        elif s[0] == "b":
            parts = s.split()
            if len(parts) == 2 and parts[1] in {v[0] for v in sel.values()}:
                bits = parts[0][1:].replace("x", "0").replace("z", "0")
                try:
                    val[parts[1]] = int(bits, 2)
                except ValueError:
                    pass

    decls = []
    for name, width in [("clk", 1)] + INPUTS:
        rng = " [%d:0]" % (width - 1) if (width > 1 or name in RANGED) else ""
        decls.append("$var wire %d %s %s%s $end" % (width, IDS[name], name, rng))
    with open(dst, "w") as f:
        f.write("$version gem edge-quantized stimulus $end\n$timescale 1ps $end\n")
        f.write("$scope module tb $end\n")
        f.write("\n".join(decls) + "\n$upscope $end\n$enddefinitions $end\n")
        f.write("\n".join(out) + "\n")
    print("scope %s -> %s (%d lines, %d time points)" % (scope, dst, len(out), sum(1 for l in out if l.startswith('#'))))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "vortex")
