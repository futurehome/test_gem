#!/bin/bash
# Regenerate extrom_test/{expected,stim}.vcd from the RTL netlist.
# The reference is a Verilator run of extrom_test.v with behavioral models for
# $GEM_EXTROM_ (table.bin) and DFF; vcd_split.py flattens the dump to the
# netlist top-level names and checks it against table.bin.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
CASE=$(cd "$HERE/.." && pwd)
VERILATOR=${VERILATOR:-/home/eda/proj/test_gem/tools/oss-cad-suite/bin/verilator}
PY=${PY:-python3}

"$PY" - "$CASE/table.bin" "$HERE/table.hex" <<'PY'
import struct, sys
src, dst = sys.argv[1], sys.argv[2]
data = open(src, "rb").read()
assert len(data) % 4 == 0, "table.bin must hold 32-bit words"
with open(dst, "w") as f:
    for i in range(0, len(data), 4):
        f.write("%08x\n" % struct.unpack("<I", data[i:i + 4])[0])
PY

CXX=${CXX:-/home/eda/proj/test_dc/tools/mm/envs/gcc12/bin/x86_64-conda-linux-gnu-c++}
GCC_LIB=${GCC_LIB:-/home/eda/proj/test_dc/tools/mm/envs/gcc12/lib}

rm -rf "$HERE/obj_sim"
"$VERILATOR" --binary --timing --trace -Wno-fatal -Wno-lint \
    --top-module tb_extrom --Mdir "$HERE/obj_sim" -o extrom_sim \
    -MAKEFLAGS "CXX=$CXX" \
    -LDFLAGS "-L$GCC_LIB -Wl,-rpath,$GCC_LIB" \
    "$HERE/tb_extrom.sv" "$CASE/extrom_test.v" "$HERE/gem_cells_sim.v"

cd "$HERE"
LD_LIBRARY_PATH="$GCC_LIB${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ./obj_sim/extrom_sim
"$PY" "$HERE/vcd_split.py" "$HERE/raw.vcd" "$CASE/expected.vcd" "$CASE/expected_stim.vcd" "$CASE/table.bin"
"$PY" "$HERE/vcd_split.py" --pair "$CASE/expected.vcd" "$CASE/expected_stim.vcd" "$CASE/table.bin"
