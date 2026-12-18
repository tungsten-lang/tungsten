#!/usr/bin/env python3
"""Compare guarded gate reduction with exhaustive search of the primary inputs."""

from itertools import product
import os
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory

from sc2026 import competition_output, model_satisfies


def circuit(rng, residual):
    rows = [[1]]
    gates = []
    inputs = 11 if residual else 8

    def add(a, b, c=None):
        gates.append((a, b, c))
        v = inputs + len(gates)
        if c is None:
            rows.extend([[-a, -b, v], [-v, a], [-v, b]])
        else:
            rows.extend([[-v, a, c], [-v, -a, b], [v, a, -c], [v, -a, -b]])
        return v

    def pin():
        return rng.choice((-1, 1)) * rng.randint(1, inputs + len(gates))

    def conditional(s, x, y):
        return add(-add(s, -x), -add(-s, -y))

    parity = add(5, 6, -6)
    nested = conditional(3, conditional(4, 7, 8), rng.choice([7, 8]))
    rows.append([-add(2, -nested)])
    for guard in (2, -2, 2, -2, 2, parity, -parity):
        if rng.randrange(3):
            x = rng.choice((7, 8))
            y = pin()
            word = add(x, y, -y)
        else:
            word = rng.choice((7, 8))
        rows.append([-add(guard, -word)])
    for _ in range(rng.randint(1, 12)):
        v = add(pin(), pin(), pin() if rng.randrange(2) else None)
    rows.append([rng.choice((-v, v))])
    if residual:
        # Forbid every assignment to a separate triple, or leave one open.
        for x, y, z in list(product((1, -1), repeat=3))[:rng.randint(7, 8)]:
            v = add(add(9*x, 10*y), 11*z)
            rows.append([-v])

    def satisfies(bits):
        values = [None, True, *bits]

        def value(lit):
            return values[abs(lit)] == (lit > 0)

        for a, b, c in gates:
            values.append(value(b) if value(a) else c is not None and value(c))
        return all(any(value(x) for x in row) for row in rows)

    sat = any(satisfies(bits) for bits in product((False, True), repeat=inputs-1))
    src = f"p cnf {v} {len(rows)}\n" + "".join(" ".join(map(str, row)) + " 0\n" for row in rows)
    return src, sat


def check():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    env = {**os.environ, "WASSAT_LONG_SEARCH": "1", "WASSAT_FLAT_64": "1"}
    rng = random.Random(479)
    hits = models = queries = 0
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "test.cnf"
        for i in range(300):
            src, sat = circuit(rng, i % 5 == 0)
            path.write_text(src)
            result = subprocess.run([solver, path, "--fast", "--sequential"], env=env, timeout=10,
                                    capture_output=True, text=True)
            status, model, error = competition_output(result.stdout)
            assert result.returncode == (10 if sat else 20), (src, result)
            assert not error and status == ("sat" if sat else "unsat"), (src, result)
            if sat:
                assert model_satisfies(path, model), (src, result)
                models += 1
            if "c lane: guarded_gates" in result.stdout:
                hits += 1
                queries += "queries=0" not in result.stdout
    assert hits and models and queries
    print(f"300 cases, {hits} refutations ({queries} with residual search), {models} checked models")


if __name__ == "__main__":
    check()
