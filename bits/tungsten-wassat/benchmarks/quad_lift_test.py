#!/usr/bin/env python3
"""Compare four-row selector lifting with an eight-variable exhaustive oracle.

    WASSAT=<binary> [CASES=128] [SEED=1] python3 quad_lift_test.py

Two blocks share eight variables. Independent satisfiable blocks exercise
the production admission thresholds without enlarging the oracle's search.
"""

from collections import Counter
from itertools import combinations
import os
from pathlib import Path
import random
import subprocess
import tempfile

from sc2026 import competition_output, model_satisfies


def block(items):
    a, b, c, d = (items[i:i + 2] for i in range(0, 8, 2))
    return [a + c, a + b, b + d, c + d]


def exclusions(rows):
    return [[-a, -b] for row in rows for a, b in combinations(row, 2)]


def trial(rng, kind):
    choices, conflicts = [], []
    for _ in range(2):
        items = rng.sample(range(1, 9), 8)
        rows = block(items)
        choices.extend(rows)
        pairs = exclusions(rows)
        if kind == 1:
            # One missing cross pair still leaves each endpoint with a
            # whole excluded quadrant on the other diagonal.
            pairs.remove([-items[0], -items[2]])
        elif kind == 2:
            pairs = [p for p in pairs if rng.randrange(2)]
        elif kind == 3:
            # A single variable can coexist with either diagonal.
            pairs = [p for p in pairs if -1 not in p]
        conflicts.extend(pairs)
    conflicts.extend([p[::-1] for p in rng.sample(conflicts, min(6, len(conflicts)))])
    for _ in range(rng.randrange(7)):
        conflicts.append([-x for x in rng.sample(range(1, 9), rng.choice([1, 2, 3]))])
    for row in choices + conflicts:
        rng.shuffle(row)
    rng.shuffle(conflicts)
    return choices, conflicts


def satisfiable(rows):
    for bits in range(1 << 8):
        if all(any(bool(bits & (1 << (abs(x) - 1))) == (x > 0) for x in row) for row in rows):
            return True
    return False


def main():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin" / "wassat"))
    rng = random.Random(int(os.getenv("SEED", "1")))
    cases = int(os.getenv("CASES", "128"))
    padding = [row for i in range(9, 801, 8) for row in block(list(range(i, i + 8)))]
    tail = exclusions(padding)
    counts = Counter()
    # The earlier exact-one solver can finish these small cores first.
    env = dict(os.environ, WASSAT_BLOCK_CSP="0", WASSAT_COLORING="1", WASSAT_PROFILE="1")
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "blocks.cnf"
        permutation = random.Random(int(os.getenv("SEED", "1")))
        for i in range(cases):
            choices, conflicts = trial(rng, i % 4)
            expected = "sat" if satisfiable(choices + conflicts) else "unsat"
            rows = choices + padding + conflicts + tail
            if (i // 4) % 2:
                labels = permutation.sample(range(1, 801), 800)
                rows = [[labels[x - 1] if x > 0 else -labels[-x - 1] for x in row] for row in rows]
            path.write_text(f"p cnf 800 {len(rows)}\n" +
                            "".join(" ".join(map(str, row)) + " 0\n" for row in rows))
            result = subprocess.run([solver, str(path), "--fast"], capture_output=True,
                                    text=True, timeout=10, env=env)
            actual, model, error = competition_output(result.stdout)
            if error or actual != expected or result.returncode != (10 if expected == "sat" else 20):
                raise SystemExit(f"case {i} expected {expected}, got {actual}, exit {result.returncode}, {error}")
            if actual == "sat" and not model_satisfies(path, model):
                raise SystemExit(f"case {i} returned an invalid model")
            route = "lifted" if "quad_lift " in result.stderr else "original"
            counts[route, actual] += 1
    if cases >= 32 and len(counts) < 4:
        raise SystemExit(f"incomplete coverage {counts}")
    print(f"{cases} cases passed, {dict(counts)}")


if __name__ == "__main__":
    main()
