"""Count static ARM64 instructions in the direct linker's text ranges."""
import csv
import struct
import sys
from pathlib import Path

BASE = 0x100000000
PAGE = 16384
FIELDS = "functions split_pages words mov_x mov_w ldr_sp str_sp adjacent_reload reverse_copy".split()


def collect(path):
    image = path.read_bytes()
    # The direct linker's Mach-O maps addresses to offsets from __TEXT.
    assert image[:4] == bytes.fromhex("cffaedfe")
    ranges = {}
    for line in Path(str(path) + ".map").read_text().splitlines():
        address, length, name = line.split(maxsplit=2)
        start, n = int(address, 16) - BASE, int(length, 16)
        assert 0 <= start <= start + n <= len(image) and (start | n) % 4 == 0
        if n:
            ranges.setdefault((start, n), []).append(name)
    totals = [0] * len(FIELDS)
    last = 0
    for (start, n), aliases in sorted(ranges.items()):
        assert start >= last
        last = start + n
        words = struct.unpack_from(f"<{n // 4}I", image, start)
        counts = [1, int(n <= PAGE and (start % PAGE) + n > PAGE), len(words), 0, 0, 0, 0, 0, 0]
        prev = 0
        for op in words:
            mov = op & 0xffe0ffe0 == 0xaa0003e0
            counts[3] += mov
            counts[4] += op & 0xffe0ffe0 == 0x2a0003e0
            counts[5] += op & 0xffc003e0 == 0xf94003e0
            counts[6] += op & 0xffc003e0 == 0xf90003e0
            counts[7] += op & 0xffc003e0 == 0xf94003e0 and prev == op ^ 0x400000
            counts[8] += mov and prev == (0xaa0003e0 | ((op & 31) << 16) | ((op >> 16) & 31))
            prev = op
        totals = [a + b for a, b in zip(totals, counts)]
        for name in aliases:
            if name in ("_w:big_ops", "_w:other", "_w:BigInt#+__ovl_BigInt", "_w_strbuf_try_fill",
                        "_w_bit_shl", "_w_bigint_loop_add", "_w_preflight", "_w:measure"):
                yield [name, hex(start + BASE), *counts]
    yield ["all", "", *totals]


if __name__ == "__main__":
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(["build", "symbol", "address", *FIELDS])
    for arg in sys.argv[1:]:
        label, binary = arg.split("=", 1)
        for row in collect(Path(binary)):
            writer.writerow([label, *row])
