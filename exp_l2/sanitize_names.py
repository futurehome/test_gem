#!/usr/bin/env python3
"""Rewrite Yosys escaped identifiers (\\foo.bar[0] ) into plain identifiers.

GEM's sverilogparse lexer ends an escaped identifier at '.' or '[', so Yosys
hierarchical net names cannot be parsed. Gate-level netlists are flat in
practice; a stable bijection is enough.
"""
import re
import sys

ESC = re.compile(r"\\([^\s]+)")


def main(src: str, dst: str) -> None:
    text = open(src, encoding="utf-8").read()
    mapping = {}

    def repl(m: re.Match) -> str:
        name = m.group(1)
        # The PDK RAM primitive must keep its name: GEM keys on it.
        if name.startswith("$__RAMGEM"):
            return "\\" + name + " "
        if name not in mapping:
            mapping[name] = "esc_%d" % len(mapping)
        return mapping[name] + " "

    out = ESC.sub(repl, text)
    # sverilogparse rejects the `signed` keyword in net declarations. Gate-level
    # nets carry no meaningful signedness; keep $signed(...) calls intact.
    out = re.sub(r"(?<![\w$])signed\s+", "", out)
    # Collapse the doubled space introduced by the replacement's trailing space.
    open(dst, "w", encoding="utf-8").write(out)
    print(f"{src}: {len(mapping)} escaped identifiers renamed -> {dst}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
