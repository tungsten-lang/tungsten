#!/usr/bin/env python3
"""TUNGSTEN_CC wrapper for the layout control. Link the same Clang objects three ways."""
import os
from pathlib import Path
import subprocess
import sys

cc = os.environ["REAL_CC"]
args = sys.argv[1:]
if "-order_file" in args and "-o" in args and "-c" not in args:
    dest = Path(os.environ["VARIANTS"])
    # The driver passes -Xlinker -order_file -Xlinker file.
    index = args.index("-order_file") + 2
    output = args.index("-o") + 1
    order = Path(args[index]).read_text()
    assert order.splitlines()[-1] == "_w_method_call_pic_3_any"
    for name, symbols in {
        "repeat": [],
        "placed": ["_w:__bigint_mul2_raw", "_w:__bigint_mul4_raw"],
        "scanonly": ["_w_array_range_bit_sum"],
    }.items():
        folder = dest / name
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / "layout.order"
        path.write_text(order + "".join(s + "\n" for s in symbols))
        flags = args.copy()
        flags[index] = str(path)
        flags[output] = str(folder / "llvm")
        subprocess.run([cc, *flags], check=True)

os.execv(cc, [cc, *args])
