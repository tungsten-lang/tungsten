#!/usr/bin/env python3
"""Check directed paths on all loop-free three-vertex graphs against Warshall's algorithm."""

from itertools import product
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def cases():
    vertices = "abc"
    edges = [(x, y) for x, y in product(vertices, repeat=2) if x != y]
    for mask in range(1 << len(edges)):
        path = {e for i, e in enumerate(edges) if mask & (1 << i)}
        hyps = "".join(f" (h{x}{y} : R {x} {y})" for x, y in sorted(path))
        for z in vertices:
            path |= {(x, y) for x, y in product(vertices, repeat=2) if (x, z) in path and (z, y) in path}
        for a, b in product(vertices, repeat=2):
            args = f"(R : α → α → Prop) (a b c : α){hyps}"
            trans = "(t : ∀ x y z, R x y → R y z → R x z)"
            yield f"{args} : reachable R {a} {b}", a == b or (a, b) in path
            yield f"{args} {trans} : R {a} {b}", (a, b) in path


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: auto_relation_paths.py SATORI_BINARY")
    examples = list(cases())
    source = "import graph\n" + "".join(f"+ row{i} {claim} := by auto\n"
                                        for i, (claim, _) in enumerate(examples))
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "paths.sat"
        path.write_text(source, encoding="utf-8")
        run = subprocess.run([sys.argv[1], "check", "--no-cache", str(path)],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
    if run.returncode != 1:
        raise SystemExit(run.stdout[-1200:])
    proofs = set(re.findall(r"^✓ row(\d+) :", run.stdout, re.M))
    rejected = set(re.findall(r"\(theorem row(\d+)\): [^\n]*auto failed", run.stdout))
    for i, (claim, valid) in enumerate(examples):
        if (str(i) in proofs) != valid or (str(i) in rejected) == valid:
            raise SystemExit(f"wrong path result for row{i} {claim} (valid={valid})")
    print(f"{len(proofs)} directed paths proved, {len(rejected)} unreachable pairs rejected")


if __name__ == "__main__":
    main()
