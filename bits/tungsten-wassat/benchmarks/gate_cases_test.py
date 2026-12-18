#!/usr/bin/env python3
"""Check the gate cases shortcut and near misses against exhaustive search."""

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

    def add(x, y, z=None):
        nonlocal n
        n += 1
        if z is None:
            rows.extend([[-x, -y, n], [-n, x], [-n, y]])
        else:
            rows.extend([[-n, x, z], [-n, -x, y]])
            pair = [[n, x, -z], [n, -x, -y]]
            if rng.randrange(2):
                pair.reverse()
            rows.extend(pair)
        return n

    def pin():
        return rng.choice((-1, 1)) * rng.randint(1, n)

    for _ in range(rng.randrange(4)):
        add(pin(), pin(), pin() if rng.randrange(2) else None)
    x = pin()
    a = add(x, -x if trial % 4 else pin())
    w = add(-pin(), -pin())
    b = add(-w, pin())
    rows.append([w if trial % 3 == 0 else pin()])
    rows.append([-add(-a, -b)])
    if trial % 5 == 4:
        row = rng.choice(rows)
        row[rng.randrange(len(row))] *= -1
    sat = any(all(any(bits[abs(x) - 1] == (x > 0) for x in row) for row in rows)
              for bits in product((0, 1), repeat=n))
    return (f"p cnf {n} {len(rows)}\n" +
            "".join(" ".join(map(str, row)) + " 0\n" for row in rows)), sat


def check():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    env = {**os.environ, "WASSAT_LONG_SEARCH": "1", "WASSAT_FLAT_64": "1"}
    rng = random.Random(843)
    hits = models = 0
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "test.cnf"
        for i in range(300):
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
            hits += "c lane: gate_cases" in result.stdout
    assert hits and models
    print(f"300 cases, {hits} gate refutations, {models} checked models")


if __name__ == "__main__":
    check()
