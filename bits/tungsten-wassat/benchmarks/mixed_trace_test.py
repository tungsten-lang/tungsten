#!/usr/bin/env python3
"""Compare polarity-sensitive traces with exhaustive DIMACS evaluation."""

from itertools import product
import os
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory

from sc2026 import competition_output, model_satisfies


def circuit(rng, trial):
    rows = [[1]]
    n = rng.randrange(3, 6)

    def pin():
        return rng.choice((-1, 1)) * rng.randint(1, n)

    for index in range(rng.randrange(2, 6)):
        x, y, z = pin(), pin(), pin()
        n += 1
        if index and rng.randrange(2):
            on = [[-n, x], [-n, y]]
            off = [[n, -x, -y]]
        else:
            if not index or rng.randrange(2):
                z = -y
            on = [[-n, x, z], [-n, -x, y]]
            off = [[n, x, -z], [n, -x, -y]]
            if rng.randrange(2):
                off.reverse()
        rows.extend(rng.choice((on, off, on+off, on+off)))
    rows.append([n])
    if trial % 5 == 0:
        row = rng.choice(rows[1:-1])
        row[rng.randrange(len(row))] *= -1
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
            hits += "c lane: mixed_trace" in result.stdout
    assert hits and models
    print(f"400 cases, {hits} mixed trace refutations, {models} checked models")


if __name__ == "__main__":
    check()
