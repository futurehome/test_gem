#!/usr/bin/env python3
"""Build a GEM input VCD from a captured prologue bundle.

Bundle records (GEM_PROLOGUE=<path>, written by the rtlsim CP hooks):
  type 0: host device-memory write  (u64 addr, u32 len, bytes)
  type 1: DCR write                 (u32 addr, u32 value)
  type 2: kernel start

VX_gem_top consumes only host_wr_*/dcr_req_*/start; the GPU's own memory
traffic is served by the in-DUT VX_mem_model, so this waveform does not depend
on the kernel's data flow. Re-running the same workload needs no Verilator.

Usage: gen_stimulus.py <prologue.bin> <out.vcd> [idle_cycles]
"""
import struct
import sys

MAGIC = b"GEMPRO1"
CLK_NS = 10
RESET_CYCLES = 16
IDLE_CYCLES = 2000

# (name, width, ranged)
SIGNALS = [
    ("clk", 1, False),
    ("reset", 1, False),
    ("host_wr_valid", 1, False),
    ("host_wr_sector", 26, True),
    ("host_wr_byteen", 64, True),
    ("host_wr_data", 512, True),
    ("dcr_req_valid", 1, False),
    ("dcr_req_rw", 1, False),
    ("dcr_req_addr", 12, True),
    ("dcr_req_data", 32, True),
    ("start", 1, False),
]
RANGED = {n: r for n, _, r in SIGNALS}
IDS = {n: chr(ord("a") + i) for i, (n, _, _) in enumerate(SIGNALS)}


def parse(path):
    data = open(path, "rb").read()
    if not data.startswith(MAGIC):
        raise SystemExit("bad magic in %s (got %r)" % (path, data[:8]))
    off = 8
    recs = []
    while off < len(data):
        t = data[off]; off += 1
        if t == 0:
            addr, ln = struct.unpack_from("<QI", data, off); off += 12
            recs.append(("dram", addr, data[off:off + ln])); off += ln
        elif t == 1:
            addr, val = struct.unpack_from("<II", data, off); off += 8
            recs.append(("dcr", addr, val))
        elif t == 2:
            recs.append(("start",))
        else:
            raise SystemExit("bad record type %d at %d" % (t, off - 1))
    return recs


class Vcd:
    def __init__(self):
        self.entries = []   # (time_ns, text)

    def at(self, t, text):
        self.entries.append((t, text))

    def sig(self, t, name, value):
        width = dict((n, w) for n, w, _ in SIGNALS)[name]
        self.at(t, "#%d" % t)
        if width == 1 and not RANGED[name]:
            self.at(t, "%s%s" % (value, IDS[name]))
        else:
            self.at(t, "b%s %s" % (value, IDS[name]))

    def dump(self, path):
        entries = sorted(self.entries, key=lambda e: e[0])
        decls = []
        for name, width, ranged in SIGNALS:
            rng = " [%d:0]" % (width - 1) if ranged else ""
            decls.append("$var wire %d %s %s%s $end" % (width, IDS[name], name, rng))
        with open(path, "w") as f:
            f.write("$version gem stimulus from prologue $end\n$timescale 1ns $end\n")
            f.write("$scope module tb $end\n")
            f.write("\n".join(decls) + "\n$upscope $end\n$enddefinitions $end\n")
            f.write("\n".join(text for _, text in entries) + "\n")


def main():
    src, dst = sys.argv[1], sys.argv[2]
    idle = int(sys.argv[3]) if len(sys.argv) > 3 else IDLE_CYCLES
    recs = parse(src)

    sectors = []   # (sector, byteen, 64 bytes)
    acts = []      # ("dcr", addr, val) | ("start",)
    for r in recs:
        if r[0] == "dram":
            _, addr, payload = r
            i = 0
            while i < len(payload):
                ba = addr + i
                sector = ba >> 6
                off = ba & 63
                n = min(64 - off, len(payload) - i)
                byteen = ((1 << n) - 1) << off
                buf = bytearray(64)
                buf[off:off + n] = payload[i:i + n]
                sectors.append((sector, byteen, bytes(buf)))
                i += n
        elif r[0] == "dcr":
            acts.append(("dcr", r[1], r[2]))
        else:
            acts.append(("start",))

    total = RESET_CYCLES + 4 + 2 * len(sectors) + 4 * len(acts) + idle
    v = Vcd()

    # t=0 initial state
    v.at(0, "#0")
    v.at(0, "0" + IDS["clk"])
    v.at(0, "1" + IDS["reset"])
    for name, width, ranged in SIGNALS:
        if name in ("clk", "reset"):
            continue
        if width == 1 and not ranged:
            v.at(0, "0" + IDS[name])
        else:
            v.at(0, "b" + "0" * width + " " + IDS[name])

    # clock for the whole run
    for c in range(total):
        v.sig(c * CLK_NS + CLK_NS // 2, "clk", "1")
        v.sig((c + 1) * CLK_NS, "clk", "0")

    # release reset, then host writes, DCRs, start
    v.sig(RESET_CYCLES * CLK_NS + 1, "reset", "0")

    c = RESET_CYCLES + 4
    for sector, byteen, data in sectors:
        v.sig(c * CLK_NS + 1, "host_wr_valid", "1")
        v.sig(c * CLK_NS + 1, "host_wr_sector", format(sector, "026b"))
        v.sig(c * CLK_NS + 1, "host_wr_byteen", format(byteen, "064b"))
        v.sig(c * CLK_NS + 1, "host_wr_data", "".join(format(b, "08b") for b in data))
        c += 1
        v.sig(c * CLK_NS + 1, "host_wr_valid", "0")
        c += 1

    for act in acts:
        if act[0] == "dcr":
            v.sig(c * CLK_NS + 1, "dcr_req_valid", "1")
            v.sig(c * CLK_NS + 1, "dcr_req_rw", "1")
            v.sig(c * CLK_NS + 1, "dcr_req_addr", format(act[1], "012b"))
            v.sig(c * CLK_NS + 1, "dcr_req_data", format(act[2], "032b"))
            c += 2
            v.sig(c * CLK_NS + 1, "dcr_req_valid", "0")
            c += 2
        else:
            v.sig(c * CLK_NS + 1, "start", "1")
            c += 2
            v.sig(c * CLK_NS + 1, "start", "0")
            c += 2

    v.dump(dst)
    print("prologue: %d sector writes, %d dcr/start records, %d cycles -> %s"
          % (len(sectors), len(acts), total, dst))


if __name__ == "__main__":
    main()
