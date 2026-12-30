"""Count the linked ARM64 paths and the number of 16 KiB pages they occupy."""
import csv
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "armreuse"))
from regions import Image, digest, nonpadding, summary

out = csv.writer(sys.stdout, lineterminator="\n")
out.writerow("build,symbol,start,pages,words,moves,stack,calls,branches,carry,umulh,pairs,sha256".split(","))
for arg in sys.argv[1:]:
    name, exe = arg.split("=", 1)
    image = Image(Path(exe))
    for symbol in ("_w:big_ops", "_w:other", "_w:BigInt#-__ovl_BigInt",
                   "_w:BigInt#*__ovl_BigInt", "_w:__bigint_mul2_raw", "_w:__bigint_mul4_raw",
                   "_w:__bigint_sub4_equal_raw", "_w_array_range_bit_sum",
                   "_w_preflight", "_w_bit_shl", "_w_bigint_loop_add",
                   "_w:receiver_loop", "_w:FirstStep#advance", "_w:SecondStep#advance",
                   "_w:advance_call", "_w:measure", "_w_strbuf_try_fill"):
        if symbol not in image.names:
            continue
        base = image.names[symbol]
        code = nonpadding(image.instructions(base))
        pages = ((base + 4 * len(code) - 1) >> 14) - (base >> 14) + 1
        out.writerow([name, symbol, hex(base), pages, *summary(code), digest(code)])
