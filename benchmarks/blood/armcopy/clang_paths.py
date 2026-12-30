"""Check whether a change to a short kernel also changed its caller or allocator."""
import csv
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "armreuse"))
from regions import Image, digest, nonpadding, normalized

if len(sys.argv) != 3:
    sys.exit("Pass the previous and current Clang arithmetic executables")
before, after = [Image(Path(name)) for name in sys.argv[1:]]
out = csv.writer(sys.stdout, lineterminator="\n")
out.writerow(["symbol", "old_pc", "new_pc", "old_count", "new_count", "same_words", "same_assembly"])
for name in (
    "_w:big_ops", "_w:BigInt#+__ovl_BigInt", "_w:BigInt#-__ovl_BigInt", "_w:BigInt#*__ovl_BigInt",
    "_w:__bigint_sub4_equal_raw", "_w:__bigint_mul2_raw", "_w:__bigint_mul4_raw",
    "_w_bigint_alloc_hot4_raw", "_w_bigint_alloc_hot8_raw", "_w_strbuf_try_fill",
    "_w_array_range_bit_sum",
):
    old_pc, new_pc = before.names[name], after.names[name]
    left = nonpadding(before.instructions(old_pc))
    right = nonpadding(after.instructions(new_pc))
    out.writerow([name, hex(old_pc), hex(new_pc), len(left), len(right),
                  digest(left) == digest(right), normalized(left) == normalized(right)])
