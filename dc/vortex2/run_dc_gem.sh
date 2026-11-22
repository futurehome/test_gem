#!/bin/bash
# Post-process a DC GEM netlist: sanitize GEM-unfriendly names, validate the
# AIG builds (level_test catches combinational loops), then map to .gemparts.
set -euo pipefail
NETLIST=${1:?usage: run_dc_gem.sh <dc_gatelevel.gv> <out_prefix>}
PREFIX=${2:?}
DIR=$(cd "$(dirname "$NETLIST")" && pwd)
BASE=$(basename "$NETLIST" .gv)
SAN="$DIR/${BASE}_clean.gv"
PY=/home/eda/proj/test_dc/tools/py312/bin/python3
GEM=/home/eda/proj/test_gem/GEM/target/release

"$PY" /home/eda/proj/test_gem/exp_l2/sanitize_names.py "$NETLIST" "$SAN"
echo "RAMGEM blocks: $(grep -c RAMGEM_SYNC "$SAN")"
time "$GEM/level_test" --top-module Vortex "$SAN" > "$DIR/level.log" 2>&1
grep -E "Number of levels|nets without driving" "$DIR/level.log"
time "$GEM/cut_map_interactive" --top-module Vortex "$SAN" "${PREFIX}.gemparts" \
    > "$DIR/cutmap.log" 2>&1
tail -3 "$DIR/cutmap.log"
ls -lh "${PREFIX}.gemparts"
