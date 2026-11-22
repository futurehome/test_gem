#!/usr/bin/env python3
"""Extract a GEM-replayable input VCD from a Verilator full-design VCD.

The Verilator trace is taken at --trace-depth 2, so the DUT (Vortex) instance
scope carries its ports: mem_rsp_*, dcr_req_*, start, reset, clk.  GEM wants
exactly those inputs in one scope, with the netlist's port names and widths.

Usage:
  extract_gem_vcd.py probe  <in.vcd>
  extract_gem_vcd.py extract <in.vcd> <out.vcd> [--scope-suffix rtlsim_shim.vortex]
"""
import re
import sys

# Canonical GEM input port list (name, width) - matches the Vortex netlist top.
INPUTS = [
    ("clk", 1), ("reset", 1),
    ("mem_req_ready", 1), ("mem_rsp_valid", 1),
    ("mem_rsp_data", 512), ("mem_rsp_tag", 12),
    ("dcr_req_valid", 1), ("dcr_req_rw", 1),
    ("dcr_req_addr", 12), ("dcr_req_data", 32),
    ("start", 1),
]
OUTPUTS = [
    ("mem_req_valid", 1), ("mem_req_rw", 1), ("mem_req_byteen", 64),
    ("mem_req_addr", 26), ("mem_req_data", 512), ("mem_req_tag", 12),
    ("mem_rsp_ready", 1), ("dcr_rsp_valid", 1), ("dcr_rsp_data", 32),
    ("busy", 1),
]

VAR_RE = re.compile(r"\$var\s+(\w+)\s+(\d+)\s+(\S+)\s+([^\s$]+)(?:\s*\[(\d+):(\d+)\])?\s*\$end")


def parse_header(lines):
    """Return list of (scope_path_tuple, var dict) plus index after $enddefinitions."""
    scopes = []
    vars_ = []          # (scope_tuple, name, msb, lsb, ident, raw_width)
    for i, line in enumerate(lines):
        s = line.strip()
        if s.startswith("$scope"):
            parts = s.split()
            scopes.append(parts[2])
        elif s.startswith("$upscope"):
            if scopes:
                scopes.pop()
        elif s.startswith("$var"):
            m = VAR_RE.match(s)
            if m:
                _typ, width, ident, name, msb, lsb = m.groups()
                vars_.append((tuple(scopes), name, int(msb) if msb else None,
                              int(lsb) if lsb else None, ident, int(width)))
        elif s.startswith("$enddefinitions"):
            return vars_, i
    raise RuntimeError("no $enddefinitions")


def pick_scope(vars_, suffix):
    found = sorted({".".join(v[0]) for v in vars_ if v[0] and v[0][-1] == suffix})
    return found


def extract(src, dst, scope_name, wanted, scope_alias="tb"):
    with open(src) as f:
        lines = f.read().splitlines()
    vars_, idx = parse_header(lines)

    # Variables in the chosen scope: ident -> (name, msb, lsb, width)
    selected = {}
    for sc, name, msb, lsb, ident, width in vars_:
        if ".".join(sc) == scope_name:
            selected[ident] = (name, msb, lsb, width)

    # Verilator bit-blasts unpacked array ports: "mem_rsp_data[0]" with [511:0].
    # Index each traced var under its canonical base name so the GEM port list
    # (mem_rsp_data, width 512) can resolve to it.
    by_name = {}
    for ident, (name, msb, lsb, width) in selected.items():
        base = re.sub(r"\[\d+\]$", "", name)
        bit = None
        m = re.search(r"\[(\d+)\]$", name)
        if m:
            bit = int(m.group(1))
        by_name.setdefault(base, []).append((ident, msb, lsb, width, bit))
    if not selected:
        raise SystemExit("scope %r has no vars" % scope_name)

    wanted_names = {n for n, _ in wanted}
    present = {re.sub(r"\[\d+\]$", "", v[0]) for v in selected.values()}
    missing = wanted_names - present
    if missing:
        print("WARNING: missing inputs in scope: %s" % sorted(missing))

    # Canonical var ids (ASCII-safe, like make_idle_vcd.py)
    out_ids = {}
    decls = []
    for i, (name, width) in enumerate(wanted):
        ident = "g%d" % i
        out_ids[name] = (ident, width)
        rng = "" if (width == 1 and name not in ("mem_req_ready", "mem_rsp_valid")) else " [%d:0]" % (width - 1)
        decls.append("$var wire %d %s %s%s $end" % (width, ident, name, rng))

    # State: per-source ident value (int or None), and per-bit for bit-blasted.
    val = {}
    bitval = {}          # (name, bit) -> '0'/'1'/'x'/'z'
    last_out = {}        # canonical name -> emitted vector string
    body = []
    time = 0

    def source_value(name, width):
        """Assemble the current value of a canonical signal from traced vars."""
        entries = by_name.get(name, [])
        if not entries:
            return None
        # Prefer a var that carries the whole vector ([width-1:0] or wider).
        vec = [e for e in entries if e[3] > 1 and e[1] is not None]
        if vec:
            ident, msb, lsb, w, _ = vec[0]
            v = val.get(ident)
            if v is None:
                return None
            text = format(v, "0%db" % w)[-w:]
            return text[-width:]
        # Otherwise a single-bit var (possibly bit-blasted name[N]).
        for ident, msb, lsb, w, bit in entries:
            if bit in (None, 0):
                v = val.get(ident)
                if v is None:
                    return None
                return format(v, "0%db" % w)[-1:]
        return None

    def flush(t):
        changed = []
        for name, width in wanted:
            v = source_value(name, width)
            if v is None:
                continue
            if last_out.get(name) != v:
                last_out[name] = v
                changed.append((name, width, v))
        if changed:
            body.append("#%d" % t)
            for name, width, v in changed:
                ident = out_ids[name][0]
                body.append(("b%s %s" % (v, ident)) if width > 1 or name in ("mem_req_ready", "mem_rsp_valid")
                            else ("%s%s" % (v, ident)))

    # Apply the dump's t=0 values first: reset is asserted there.
    idents = set(selected)
    for line in lines[idx + 1:]:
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

    flush(0)
    for line in lines[idx + 1:]:
        s = line.strip()
        if not s:
            continue
        if s[0] == "#":
            flush(int(s[1:]))
            time = int(s[1:])
        elif s[0] in "01xz":
            ident = s[1:]
            if ident in selected:
                val[ident] = int(s[0], 2) if s[0] in "01" else (0 if s[0] == "x" else 0)
        elif s[0] == "b":
            parts = s.split()
            if len(parts) == 2 and parts[0][1:] and parts[1] in selected:
                bits = parts[0][1:]
                try:
                    val[parts[1]] = int(bits.replace("x", "0").replace("z", "0"), 2)
                except ValueError:
                    pass

    ts = "1ns"
    for line in lines:
        if line.strip().startswith("$timescale"):
            ts = line.strip()[len("$timescale"):-len("$end")].strip()
            break
    with open(dst, "w") as f:
        f.write("$version gem extracted stimulus $end\n$timescale %s $end\n" % ts)
        f.write("$scope module %s $end\n" % scope_alias)
        f.write("\n".join(decls) + "\n$upscope $end\n$enddefinitions $end\n")
        f.write("\n".join(body) + "\n")
    print("wrote %s (%d changes, scope %s)" % (dst, len(body), scope_name))


def main():
    mode = sys.argv[1]
    if mode == "probe":
        with open(sys.argv[2]) as f:
            lines = f.read().splitlines()
        vars_, _ = parse_header(lines)
        scopes = sorted({".".join(v[0]) for v in vars_})
        print("scopes: %d" % len(scopes))
        for sc in scopes:
            if "Vortex" in sc or "vortex" in sc:
                names = sorted({v[1] for v in vars_ if ".".join(v[0]) == sc})
                print("  %s: %d vars, e.g. %s" % (sc, len(names), names[:8]))
    else:
        src, dst = sys.argv[2], sys.argv[3]
        suffix = sys.argv[4] if len(sys.argv) > 4 else "vortex"
        with open(src) as f:
            lines = f.read().splitlines()
        vars_, _ = parse_header(lines)
        cands = pick_scope(vars_, suffix)
        if not cands:
            raise SystemExit("no scope ending in %r" % suffix)
        scope = cands[0]
        print("using scope %s" % scope)
        extract(src, dst, scope, INPUTS)


if __name__ == "__main__":
    main()
