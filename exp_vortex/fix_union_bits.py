#!/usr/bin/env python3
"""Replace sv2v's unelaborated $bits(union packed {...}) with the resolved width.

sv2v cannot fold $bits() of a packed union, so it leaves the SystemVerilog
expression in the output; Yosys (even -sv) rejects the union keyword. The union
here is VX_gpu_pkg::kmu_args_t, whose only enabled member is
kmu_compute_args_t, and the package asserts $bits(kmu_compute_args_t) ==
KMU_ARGS_BITS. For the L2/64-bit-word config: KMU_COMPUTE_BITS = 228,
KMU_ARGS_BITS = 229, so the union is 229 bits.
"""
import re
import sys

UNION = re.compile(r"\$bits\(\s*union packed \{.*?\n\s*\}\)", re.S)
WIDTH = 229

src, dst = sys.argv[1], sys.argv[2]
text = open(src).read()
out, n = UNION.subn(str(WIDTH), text)
open(dst, "w").write(out)
print(f"{src}: replaced {n} union $bits() expressions with {WIDTH} -> {dst}")
