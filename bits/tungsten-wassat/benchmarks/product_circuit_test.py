#!/usr/bin/env python3
"""Exhaustive shuffled product circuits and independent certificate replay."""

import os
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory

from sc2026 import competition_output, lane_of, model_satisfies
from verify_product_balance import verify


def circuit(rng, fault):
    inputs = rng.randint(7, 11)
    mask = (1 << (1 << inputs)) - 1
    values = [0] + [mask // ((1 << (1 << i)) + 1) for i in range(inputs)]
    clauses = []

    def bits(x):
        return values[x] if x > 0 else mask ^ values[-x]

    def conjunction(*args):
        y, out = len(values), mask
        for x in args:
            clauses.append([-y, x])
            out &= bits(x)
        clauses.append([y, *(-x for x in args)])
        values.append(out)
        return y

    def compare(a, b):
        # Copy one input through an alias. Its polarity and the order
        # of variables in the gate will change during permutation.
        x = len(values)
        clauses.extend([[-x, a], [x, -a]])
        values.append(bits(a))
        e = len(values)
        clauses.extend([[x, b, e], [-x, -b, e], [-x, b, -e], [x, -b, -e]])
        values.append(mask ^ bits(x) ^ bits(b))
        return -conjunction(-conjunction(a, -b), -e), e

    roots, flags = [], []
    for k in range(5, inputs + 1):
        a, b, c, d = rng.sample(range(1, 5), 4)
        p, q = conjunction(a, b), conjunction(c, d)
        roots.append(compare(p, q)[0])
        r = conjunction(c, d, -k if fault and k == 5 else k)
        ge, eq = compare(r, conjunction(a, b, k))
        roots.append(ge)
        flags.append(eq)
    top = conjunction(*roots, -conjunction(*flags))
    clauses.append([top])
    expected = "sat" if bits(top) else "unsat"
    assert (expected == "sat") == fault
    perm = [0] + [x * rng.choice((-1, 1)) for x in rng.sample(range(1, top + 1), top)]
    rng.shuffle(clauses)
    text = [f"p cnf {top} {len(clauses)}"]
    for row in clauses:
        rng.shuffle(row)
        text.append(" ".join(str(perm[abs(x)] * (1 if x > 0 else -1)) for x in row) + " 0")
    return "\n".join(text) + "\n", expected


def check():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    rng = random.Random(int(os.environ.get("SEED", "1")))
    cases = int(os.environ.get("CASES", "120"))
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "circuit.cnf"
        proof = Path(tmp) / "output"
        for i in range(cases):
            text, expected = circuit(rng, i % 2 == 1)
            path.write_text(text)
            run = subprocess.run([solver, "--fast", path], text=True, capture_output=True, timeout=10,
                                 env={**os.environ, "WASSAT_PRODUCT_DUMP": "1"})
            status, model, error = competition_output(run.stdout)
            assert not error and status == expected, (i, error, status)
            if expected == "sat":
                assert run.returncode == 10 and model_satisfies(path, model)
                continue
            assert run.returncode == 20 and lane_of(run.stdout) == "product_circuit", i
            proof.write_text(run.stdout)
            verify(path, proof)
            # Repeating any one nonzero summand leaves a nonzero coefficient.
            row = next(line for line in run.stdout.splitlines() if line.startswith("c balance row "))
            proof.write_text(run.stdout + row + "\n")
            try:
                verify(path, proof)
            except ValueError as exc:
                assert "nonzero product coefficient" in str(exc)
            else:
                raise AssertionError(f"case {i} accepted a corrupted certificate")
    print(f"Passed {cases} shuffled product circuits including certificate checks")


if __name__ == "__main__":
    check()
