#!/usr/bin/env python3
"""Turn a Verilator raw VCD for tb_extrom into the case golden files.

  vcd_split.py raw.vcd expected.vcd expected_stim.vcd [table.bin]
  vcd_split.py --pair expected.vcd expected_stim.vcd table.bin

`expected.vcd` carries clk/rst/addr/q/qd in one flat scope (`gem_top_module`);
`expected_stim.vcd` is exactly the stimulus fed to the DUT (clk/rst/addr).
Both keep explicit #t timestamps and only emit real value changes. With
table.bin given, the script checks the dumped q/qd against the ROM contents,
and `--pair` re-checks the two published files against each other (tables,
inputs, register latency), so a mismatched golden/stimulus pair cannot ship.
"""
import re
import struct
import sys

SIGNALS = [
    ("clk", 1),
    ("rst", 1),
    ("addr", 4),
    ("q", 32),
    ("qd", 32),
]
INPUTS = {"clk", "rst", "addr"}
ORDER = {name: i for i, (name, _) in enumerate(SIGNALS)}

VAR_RE = re.compile(r"\$var\s+(\w+)\s+(\d+)\s+(\S+)\s+([^\s$]+)")


TS_RE = re.compile(r"\$timescale\s+(\d+)\s*(fs|ps|ns|us|ms|s)\b")
TS_TO_NS = {"fs": 1e-6, "ps": 1e-3, "ns": 1.0, "us": 1e3, "ms": 1e6, "s": 1e9}


def parse(path, want=None):
    want = want or {name for name, _ in SIGNALS}
    text = open(path).read()
    m = TS_RE.search(text)
    scale = TS_TO_NS[m.group(2)] * int(m.group(1)) if m else 1.0
    if abs(scale * 1000 - round(scale * 1000)) > 1e-9:
        raise SystemExit("timescale does not resolve to whole ns")
    scale = round(scale * 1000) / 1000.0
    lines = text.splitlines()
    id2name = {}
    for line in lines:
        s = line.strip()
        if s.startswith("$var"):
            m = VAR_RE.match(s)
            if not m:
                continue
            _t, width, ident, name = m.groups()
            name = re.sub(r"\[\d+(:\d+)?\]$", "", name)
            if name in ORDER:
                id2name[ident] = name
        elif s.startswith("$enddefinitions"):
            break

    names = {name for name in id2name.values()}
    missing = want - names
    if missing:
        raise SystemExit("raw VCD misses signals: %s" % sorted(missing))

    hist = {name: [] for name in want}
    t = 0

    def push(name, value):
        h = hist[name]
        if not h or h[-1][1] != value:
            h.append((t, value))

    for line in lines[lines.index("$enddefinitions $end") + 1:]:
        s = line.strip()
        if not s:
            continue
        if s[0] == "#":
            raw_t = int(s[1:]) * scale
            if abs(raw_t - round(raw_t)) > 1e-9:
                raise SystemExit("non-integer ns timestamp %r" % s)
            t = int(round(raw_t))
        elif s[0] in "01xzXZ" and len(s) > 1:
            name = id2name.get(s[1:])
            if name:
                push(name, 1 if s[0] == "1" else 0)
        elif s[0] in "bB":
            parts = s[1:].split()
            if len(parts) != 2:
                continue
            bits, ident = parts
            name = id2name.get(ident)
            if name:
                width = dict(SIGNALS)[name]
                push(name, int(bits.replace("x", "0").replace("z", "0"), 2) & ((1 << width) - 1))
    return hist


def value_at(hist, t):
    v = 0
    for (tt, val) in hist:
        if tt > t:
            break
        v = val
    return v


def emit(hist, path, keep):
    ids = {}
    n = 0
    for name, _ in SIGNALS:
        if name in keep:
            ids[name] = chr(33 + n) if n < 94 else chr(33 + n // 94) + chr(33 + n % 94)
            n += 1

    out = ["$timescale 1ns $end", "$scope module gem_top_module $end"]
    for name, w in SIGNALS:
        if name not in keep:
            continue
        if w == 1:
            out.append("$var wire 1 %s %s $end" % (ids[name], name))
        else:
            out.append("$var wire %d %s %s [%d:0] $end" % (w, ids[name], name, w - 1))
    out += ["$upscope $end", "$enddefinitions $end"]

    times = sorted({t for name in keep for t, _ in hist[name]})
    cur = {name: None for name in keep}
    for t in times:
        changed = []
        for name in keep:
            v = value_at(hist[name], t)
            if v != cur[name]:
                cur[name] = v
                changed.append(name)
        if not changed:
            continue
        changed.sort(key=lambda x: ORDER[x])
        out.append("#%d" % t)
        for name in changed:
            v = cur[name]
            if dict(SIGNALS)[name] == 1:
                out.append("%d%s" % (v, ids[name]))
            else:
                out.append("b%s %s" % (format(v, "0%db" % dict(SIGNALS)[name]), ids[name]))
    out.append("")
    open(path, "w").write("\n".join(out))


def check(hist, table_path):
    table = [w for (w,) in struct.iter_unpack("<I", open(table_path, "rb").read())]
    times = sorted({t for name, _ in SIGNALS for t, _ in hist[name]})
    for t in times:
        addr = value_at(hist["addr"], t)
        if value_at(hist["q"], t) != (table[addr] if addr < len(table) else 0):
            raise SystemExit("q mismatch at t=%d (addr=%d)" % (t, addr))
    for p in range(5, 170, 10):
        if value_at(hist["qd"], p) != value_at(hist["q"], p):
            raise SystemExit("qd mismatch at posedge t=%d" % p)
    return len(times)


def check_pair(expected_path, stim_path, table_path):
    exp = parse(expected_path)
    st = parse(stim_path, {"clk", "rst", "addr"})
    table = [w for (w,) in struct.iter_unpack("<I", open(table_path, "rb").read())]
    times = sorted({t for h in exp.values() for t, _ in h}
                   | {t for h in st.values() for t, _ in h})
    for t in times:
        for name in ("clk", "rst", "addr"):
            if value_at(exp[name], t) != value_at(st[name], t):
                raise SystemExit("input %s differs at t=%d" % (name, t))
        addr = value_at(st["addr"], t)
        if value_at(exp["q"], t) != (table[addr] if addr < len(table) else 0):
            raise SystemExit("pair: q mismatch at t=%d (addr=%d)" % (t, addr))
    for p in range(5, 170, 10):
        if value_at(exp["qd"], p) != value_at(exp["q"], p):
            raise SystemExit("pair: qd mismatch at posedge t=%d" % p)
    print("pair ok: %d timestamps, expected.vcd <-> expected_stim.vcd" % len(times))


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == "--pair":
        if len(sys.argv) != 5:
            raise SystemExit(__doc__)
        check_pair(sys.argv[2], sys.argv[3], sys.argv[4])
        return
    if len(sys.argv) < 4:
        raise SystemExit(__doc__)
    raw, expected, stim = sys.argv[1:4]
    hist = parse(raw)
    if len(sys.argv) > 4:
        n = check(hist, sys.argv[4])
        print("checked %d timestamps against %s" % (n, sys.argv[4]))
    emit(hist, expected, {"clk", "rst", "addr", "q", "qd"})
    emit(hist, stim, INPUTS)
    print("wrote %s and %s" % (expected, stim))


if __name__ == "__main__":
    main()
