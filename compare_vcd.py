#!/usr/bin/env python3
"""Compare DUT output ports between a reference Verilator VCD and a GEM
(naive_sim) replay VCD.

Both files may express a port as a whole vector or bit-blasted (name[i]).
Missing/X bits compare as 0 (GEM's two-state model).
"""
import re
import sys

OUTPUTS = [
    ("mem_req_valid", 1), ("mem_req_rw", 1), ("mem_req_byteen", 64),
    ("mem_req_addr", 26), ("mem_req_data", 512), ("mem_req_tag", 12),
    ("mem_rsp_ready", 1), ("dcr_rsp_valid", 1), ("dcr_rsp_data", 32),
    ("busy", 1),
]
VAR_RE = re.compile(r"\$var\s+(\w+)\s+(\d+)\s+(\S+)\s+([^\s$]+)(?:\s*\[(\d+):(\d+)\])?\s*\$end")


def load(path, scope):
    """Return (times, values) where values[name] = list of (time, bitstring)."""
    lines = open(path).read().splitlines()
    scopes, wanted = [], {}
    cur = None
    for i, line in enumerate(lines):
        s = line.strip()
        if s.startswith("$scope"):
            scopes.append(s.split()[2]); cur = None
        elif s.startswith("$upscope"):
            if scopes: scopes.pop()
        elif s.startswith("$var"):
            m = VAR_RE.match(s)
            if not m:
                continue
            _t, w, ident, name, msb, lsb = m.groups()
            full = ".".join(scopes)
            if full != scope:
                continue
            base = re.sub(r"\[\d+\]$", "", name)
            bit = re.search(r"\[(\d+)\]$", name)
            wanted[ident] = (base, int(msb) if msb else None,
                             int(lsb) if lsb else None, int(w),
                             int(bit.group(1)) if bit else None)
        elif s.startswith("$enddefinitions"):
            start = i + 1
            break
    else:
        raise SystemExit("no enddefinitions")

    # name -> {bit: current} (bit None for whole-vector var)
    state = {}
    hist = {name: [] for name, _ in OUTPUTS}
    t = 0

    def assemble(name, width):
        d = state.get(name)
        if not d:
            return None
        if None in d:  # whole vector
            v = d[None]
            return format(v, "0%db" % width)[-width:]
        bits = []
        for b in range(width - 1, -1, -1):
            v = d.get(b)
            bits.append(format(v, "b")[-1] if v is not None else "0")
        return "".join(bits)

    def snap():
        for name, width in OUTPUTS:
            h = hist[name]
            v = assemble(name, width)
            if v is None:
                continue
            if not h or h[-1][1] != v:
                h.append((t, v))

    for line in lines[start:]:
        s = line.strip()
        if not s:
            continue
        if s[0] == "#":
            snap(); t = int(s[1:])
        elif s[0] in "01xz":
            ident = s[1:]
            if ident in wanted:
                base, msb, lsb, w, bit = wanted[ident]
                val = int(s[0], 2) if s[0] in "01" else 0
                state.setdefault(base, {})[bit] = val
        elif s[0] == "b":
            parts = s.split()
            if len(parts) == 2 and parts[1] in wanted:
                ident = parts[1]
                base, msb, lsb, w, bit = wanted[ident]
                bits = parts[0][1:].replace("x", "0").replace("z", "0")
                try:
                    state.setdefault(base, {})[bit] = int(bits, 2)
                except ValueError:
                    pass
    snap()
    return hist


def value_at(hist, t):
    v = None
    for tt, vv in hist:
        if tt > t:
            break
        v = vv
    return v


def main(ref, ref_scope, rep, rep_scope, t_start=0, shift=0):
    a = load(ref, ref_scope)
    b = load(rep, rep_scope)
    bad = 0
    for name, width in OUTPUTS:
        ha, hb = a[name], b[name]
        ta = max((t for t, _ in ha), default=0)
        tb = max((t for t, _ in hb), default=0)
        tmax = min(ta, tb)
        times = sorted({t for t, _ in ha} | {t for t, _ in hb})
        first = None
        checked = 0
        for t in times:
            if t < t_start:
                continue
            if t + shift > tmax:
                break
            va = value_at(ha, t)
            vb = value_at(hb, t + shift)
            if va is None or vb is None:
                continue
            checked += 1
            if va != vb:
                first = (t, va, vb)
                bad += 1
                break
        status = "OK" if first is None else "MISMATCH"
        print("%-16s %s (%d times)" % (name, status, checked))
        if first:
            t, va, vb = first
            print("   first diff at t=%d\n   ref=%s\n   rep=%s" % (t, va, vb))
    print("signals with mismatch: %d/%d" % (bad, len(OUTPUTS)))


if __name__ == "__main__":
    start = int(sys.argv[5]) if len(sys.argv) > 5 else 0
    shift = int(sys.argv[6]) if len(sys.argv) > 6 else 0
    main(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], start, shift)
