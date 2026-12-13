#!/usr/bin/env python3
"""Build signed multiplier miters and check both sides by exhaustive simulation."""

import os
from itertools import product
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from sc2026 import competition_output, lane_of, model_satisfies


def circuit(n, fault=""):
    # Collect partial products by column and add each column with half
    # adders. The low two inputs are absent from the width guard.
    x = [1] + list(range(3, 2*n, 2))
    y = [2] + list(range(4, 2*n+1, 2))
    gates = [None] * (2*n + 1)

    def both(a, b):
        gates.append((a, b))
        return len(gates)-1

    def xor(a, b):
        return both(-both(a, b), -both(-a, -b))

    pairs = {}

    def bit(i, j):
        a = x[min(i, n-1)]
        b = y[min(j, n-1)]
        if (a, b) not in pairs:
            pairs[a, b] = both(a, b)
        return pairs[a, b]

    outputs = []
    carry = []
    for col in range(1, 2*n):
        terms = carry + [bit(i, col-i) for i in range(1, col+1)]
        carry = []
        s = terms[0]
        for t in terms[1:]:
            z = both(s, t)
            carry.append(z)
            s = both(-z, -both(-s, -t))
        t = bit(0, col)
        z = both(t, s)
        carry.append(z)
        outputs.append(both(-z, -both(-t, -s)))
    high = outputs[n-2:]
    pos = both(high[1], high[0])
    neg = both(-high[1], -high[0])
    mismatch = both(-neg, -pos)
    for v in high[2:-1]:
        pos = both(pos, v)
        neg = both(neg, -v)
    full = both(-both(-neg, -high[-1]), -both(-pos, high[-1]))

    guard = None
    for i in range(1, n-1):
        a = xor(x[-1], x[i])
        b = xor(y[n-1-i], y[-1])
        prefix = b if i == 1 else -both(-b, -prefix)
        bad = both(a, prefix) if i == 1 else both(prefix, a)
        guard = -bad if i == 1 else both(-bad, guard)
    short = both(-mismatch, guard)
    root = both(-both(short, -full), -both(-short, full))
    if fault == "guard":
        gates[short] = (-mismatch, -guard)
    if fault == "product":
        gates[high[0]] = (gates[high[0]][0], x[0])
    if fault == "comparison":
        gates[root] = (gates[root][0], -gates[root][1])

    rows = []
    for v in range(2*n+1, root+1):
        a, b = gates[v]
        rows.extend([[-v, a], [-v, b], [v, -a, -b]])
    rows.append([-root])
    return root, rows, gates, x, y


def simulate(gates, x, y):
    # A Python integer holds the values for all input pairs in parallel.
    n = len(x)
    lanes = 1 << (2*n)
    mask = (1 << lanes)-1
    signals = [0] * len(gates)
    for i, bit in enumerate(x + y):
        step = 1 << i
        signals[bit] = mask // ((1 << step) + 1) << step

    def read(lit):
        return signals[lit] if lit > 0 else mask ^ signals[-lit]

    for v in range(2*n+1, len(gates)):
        a, b = gates[v]
        signals[v] = read(a) & read(b)
    return signals[-1] == mask


def main():
    bit = Path(__file__).resolve().parents[1]
    binary = os.environ.get("WASSAT", bit / "bin/wassat")
    checker = bit / "competition/check_signed_product.py"
    with TemporaryDirectory() as directory:
        path = Path(directory) / "miter.cnf"
        total = 0
        for n, fault in product(range(4, 9), ("", "guard", "product", "comparison")):
            root, rows, gates, x, y = circuit(n, fault)
            unsat = simulate(gates, x, y)
            if unsat != (not fault):
                raise AssertionError((n, fault, unsat))
            with path.open("w") as stream:
                print("p cnf", root, len(rows), file=stream)
                for row in rows:
                    print(*row, 0, file=stream)
            run = subprocess.run([binary, path, "--fast"], capture_output=True, text=True, timeout=5)
            status, model, error = competition_output(run.stdout)
            ok = run.returncode == 20 and status == "unsat" and lane_of(run.stdout) == "signed_product"
            if not unsat:
                ok = run.returncode == 10 and status == "sat" and model_satisfies(path, model)
            if not ok or error:
                raise AssertionError((n, fault, run.returncode, error, run.stdout[:240]))
            # Test the independent verifier against the exhaustive truth
            # table too. A crash must not count as rejecting a bad miter.
            check = subprocess.run([sys.executable, "-B", checker, path],
                                   capture_output=True, text=True, timeout=5)
            accepted = check.returncode == 0 and check.stdout.startswith("s VERIFIED UNSAT")
            rejected = check.returncode == 1 and check.stderr.startswith("signed product rejected:")
            if not (accepted if unsat else rejected):
                raise AssertionError((n, fault, check.returncode, check.stdout, check.stderr))
            total += 1
    print(f"{total} signed product circuits passed")


if __name__ == "__main__":
    main()
