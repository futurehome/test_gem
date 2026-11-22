#!/usr/bin/env python3
"""Emit a minimal idle-stimulus VCD for the Vortex top (GEM replay input).

Only top-level INPUT ports are driven: clock, reset pulse, mem_req_ready high,
memory responses idle, DCR idle, start=0. The GPU then runs its reset
sequence and sits idle -- enough to prove the netlist+ gemparts execute.
"""
import sys

CYCLE_NS = 10
CYCLES = 60

# (name, width, has_explicit_range): the [0:0] ports of Vortex are unpacked
# arrays flattened by sv2v, so the VCD must carry the range even at width 1 --
# GEM matches inputs per pin index, not by bare name.
inputs = [
    ("clk", 1, False), ("reset", 1, False),
    ("mem_req_ready", 1, True), ("mem_rsp_valid", 1, True),
    ("mem_rsp_data", 512, True), ("mem_rsp_tag", 12, True),
    ("dcr_req_valid", 1, False), ("dcr_req_rw", 1, False),
    ("dcr_req_addr", 12, True), ("dcr_req_data", 32, True),
    ("start", 1, False),
]

ids = {name: "v%d" % i for i, (name, _, _) in enumerate(inputs)}


def main(path: str) -> None:
    out = []
    out += ["$date generated $end", "$version gem idle stimulus $end",
            "$timescale 1ns $end", "$scope module tb $end"]
    for name, width, ranged in inputs:
        rng = " [%d:0]" % (width - 1) if ranged else ""
        out.append("$var wire %d %s %s%s $end" % (width, ids[name], name, rng))
    out += ["$upscope $end", "$enddefinitions $end"]

    # Initial values at t=0: reset asserted, ready high, everything else idle.
    out.append("#0")
    out.append("0" + ids["clk"])
    out.append("1" + ids["reset"])
    out.append("1" + ids["mem_req_ready"])
    for name, width, ranged in inputs:
        if name in ("clk", "reset", "mem_req_ready"):
            continue
        if width == 1 and not ranged:
            out.append("0" + ids[name])
        else:
            out.append("b" + "0" * width + " " + ids[name])

    reset_released = 4 * CYCLE_NS       # 4 cycles of reset
    for c in range(CYCLES):
        t = c * CYCLE_NS
        out.append("#%d" % (t + CYCLE_NS // 2))
        out.append("1" + ids["clk"])
        out.append("#%d" % (t + CYCLE_NS))
        out.append("0" + ids["clk"])
        if t + CYCLE_NS == reset_released:
            out.append("0" + ids["reset"])

    out.append("#%d" % (CYCLES * CYCLE_NS + 1))
    with open(path, "w") as f:
        f.write("\n".join(out) + "\n")
    print("wrote %s: %d cycles, %d ns" % (path, CYCLES, CYCLES * CYCLE_NS))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "vortex_idle.vcd")
