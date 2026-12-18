#!/usr/bin/env python3
"""Compare local counting identities with exhaustive DIMACS evaluation."""

from itertools import product
import os
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory

from sc2026 import competition_output, model_satisfies


def circuit(rng, trial):
    # Two bounded half adders, followed by an implication between
    # leaves. Mutations include repeated variables, weakened ranges,
    # changed signs, missing adder clauses, and overlapping scopes.
    rows = []
    for x in (1, 5):
        y, a, b = x + 1, x + 2, x + 3
        rows.extend([[-a, x, y], [b, -x], [a, -b, y], [-a, -b, x], [a, b, -y]])
    rows.extend([[1, 2], [1, -2], [5, 6], [5, -6], [-1, -2], [-5, -6]])
    a, b, c = rng.sample([3, 4, 7, 8], 3)
    rows.extend([[9, -a, -b], [-9, -c]])
    n = 9
    for _ in range(trial % 5):
        row = rng.choice(rows)
        j = rng.randrange(len(row))
        mode = rng.randrange(4)
        if mode == 0:
            rows.remove(row)
        elif mode == 1:
            row[j] *= -1
        elif mode == 2:
            row[j] = rng.choice((-1, 1)) * rng.randint(1, n)
        else:
            row.append(rng.choice((-1, 1)) * rng.randint(1, n))
    sat = any(all(any(bits[abs(x)-1] == (x > 0) for x in c) for c in rows)
              for bits in product((False, True), repeat=n))
    return (f"p cnf {n} {len(rows)}\n" +
            "".join(" ".join(map(str, c)) + " 0\n" for c in rows)), sat


def check():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    env = {**os.environ, "WASSAT_LONG_SEARCH": "1", "WASSAT_FLAT_64": "1"}
    rng = random.Random(633)
    hits = models = 0
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "test.cnf"
        for i in range(400):
            src, sat = circuit(rng, i)
            path.write_text(src)
            result = subprocess.run([solver, path, "--fast", "--sequential"], env=env, timeout=10,
                                    capture_output=True, text=True)
            status, model, error = competition_output(result.stdout)
            assert result.returncode == (10 if sat else 20), (src, result)
            assert not error and status == ("sat" if sat else "unsat"), (src, result)
            if sat:
                assert model_satisfies(path, model), (src, result)
                models += 1
            hits += "c lane: sum_trace" in result.stdout
    assert hits and models
    print(f"400 cases, {hits} sum trace refutations, {models} checked models")


if __name__ == "__main__":
    check()
