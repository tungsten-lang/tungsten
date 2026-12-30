"""Compare the one-page pilot and the final layout at the affected call sites."""
import csv
import sys
from pathlib import Path

from inspect_code import Image
from regions import digest, nonpadding, normalized

cases = {
    "resident-release/after/cinder/measure": [
        "_w:measure", "_w_strbuf_try_fill", "_w_strbuf_size", "_w_strbuf_clear"
    ],
    "release/w": [
        "_w:other", "_w:big_ops", "_w_string_to_i_direct", "___wy_f2a327e3", "_w_bit_shl"
    ],
}

out = csv.writer(sys.stdout, lineterminator="\n")
out.writerow("binary function pilot current instructions changed_words changed_operands pilot_hash current_hash".split())
for binary, labels in cases.items():
    images = [Image(Path(root) / binary) for root in sys.argv[1:]]
    for name in labels:
        starts = [image.names[name] for image in images]
        a, b = [nonpadding(image.instructions(start)) for image, start in zip(images, starts)]
        assert len(a) == len(b) and [x[2] for x in a] == [x[2] for x in b]
        words = sum(x[1] != y[1] for x, y in zip(a, b))
        operands = sum(x != y for x, y in zip(normalized(a), normalized(b)))
        out.writerow([binary, name, *map(hex, starts), len(a), words, operands, digest(a), digest(b)])
