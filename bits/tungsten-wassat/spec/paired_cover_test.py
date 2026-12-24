"""Compare paired-cover decisions with plain exact cover on small instances."""

import itertools
import os
import random
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path


def instance(rng, blocks):
    # Match occurrences between the two halves, with two or three
    # variables in each intersection. Shuffle the order within rows.
    sizes = [rng.randint(2, 3) for _ in range(4 * blocks)]
    n = sum(sizes)
    rows = []
    for _ in range(2):
        rng.shuffle(sizes)
        labels = list(range(1, n + 1))
        rng.shuffle(labels)
        groups = [[labels.pop() for _ in range(k)] for k in sizes]
        for j, group in enumerate(groups):
            row = group + groups[(j & ~3) + (j + 1) % 4]
            rng.shuffle(row)
            rows.append(row)
    conflicts = {tuple(sorted((-v, -w))) for r in rows for v, w in itertools.combinations(r, 2)}
    return n, rows, sorted(conflicts)


def exact(rows):
    if not rows:
        return True
    for v in min(rows, key=len):
        used = {u for r in rows if v in r for u in r}
        if exact([r - used for r in rows if v not in r]):
            return True
    return False


def check(binary):
    rng = random.Random(2024)
    counts = Counter()
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "instance.cnf"
        for size in range(1, 7):
            for _ in range(24):
                n, rows, pairs = instance(rng, size)
                sat = exact(list(map(set, rows)))
                cnf = rows + pairs
                path.write_text(f"p cnf {n} {len(cnf)}\n" + "".join(" ".join(map(str, r)) + " 0\n" for r in cnf))
                env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
                env["WASSAT_LONG_SEARCH"] = "1"
                run = subprocess.run([binary, path, "--fast", "--sequential"], env=env,
                                     text=True, capture_output=True, timeout=10)
                assert run.returncode == (10 if sat else 20), (n, sat, run.stdout, run.stderr)
                assert "c lane: paired_cover" in run.stdout, run.stdout
                if sat:
                    model = {int(v) for line in run.stdout.splitlines() if line.startswith("v ")
                             for v in line.split()[1:] if v != "0"}
                    assert len(model) == n and all(any(x in model for x in r) for r in cnf)
                counts[sat] += 1
    assert counts[True] and counts[False]
    print(f"{counts[True]} models and {counts[False]} refutations matched exact cover")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve())
