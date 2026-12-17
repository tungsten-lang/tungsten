#!/usr/bin/env python3
"""Check two-counter updates and three-counter exchanges independently of Satori."""

from itertools import combinations_with_replacement, product
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def decreases(a, b):
    # A positive linear form decreasing on both steps certifies termination.
    for p, q in product(range(1, 10), repeat=2):
        if all(p * dx + q * dy < 0 for dx, dy in (a, b)):
            return True
    # Otherwise find a nonempty finite sequence with nonnegative total
    # change in both counters. Start high enough for every prefix, and
    # the sequence can be repeated forever on pairs of natural numbers.
    for i, j in product(range(10), repeat=2):
        if i + j and all(i * x + j * y >= 0 for x, y in zip(a, b)):
            return False
    raise AssertionError(f"neither certificate found for {a}, {b}")


def update(f, delta):
    if delta < 0:
        return f"{f} y + {-delta} = {f} x"
    if delta > 0:
        return f"{f} y = {f} x + {delta}"
    return f"{f} y = {f} x"


def claim(*steps):
    names = "pqrstu"[:len(steps[0])]
    edges = ["(" + " ∧ ".join(update(f, d) for f, d in zip(names, step)) + ")" for step in steps]
    return (f"(R : α → α → Prop) ({' '.join(names)} : α → ℕ) "
            f"(h : ∀ x y, R x y → {' ∨ '.join(edges)}) : "
            "∃ m : α → ℕ, ∀ x y, R x y → m y < m x")


def cases():
    for a, b in combinations_with_replacement(product(range(-2, 3), repeat=2), 2):
        yield claim(a, b), decreases(a, b)
    # A decreasing weight on each exchange requires a*p > b*q,
    # c*q > d*r and e*r > f*p. Such positive rational weights exist
    # iff the product of the three exchange rates is less than one.
    # Otherwise c*e, b*e and b*d repetitions leave all counters >= start.
    for a, b, c, d, e, f in product((1, 2), repeat=6):
        yield claim((-a, b, 0), (0, -c, d), (f, 0, -e)), a * c * e > b * d * f
    # Consuming one unit creates a million in the next counter. The
    # final counter only drains. Working backwards, each weight must be
    # greater than a million times its successor, exceeding 64 bits.
    cascade = []
    for i in range(6):
        step = [0] * 6
        step[i] = -1
        if i < 5:
            step[i + 1] = 1_000_000
        cascade.append(step)
    yield claim(*cascade), True


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: auto_ranking.py SATORI_BINARY")
    examples = list(cases())
    source = "import ranking\n" + "".join(f"+ row{i} {claim} := by auto\n"
                                         for i, (claim, _) in enumerate(examples))
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "updates.sat"
        path.write_text(source, encoding="utf-8")
        run = subprocess.run([sys.argv[1], "check", "--no-cache", str(path)],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
    if run.returncode != 1:
        raise SystemExit(run.stdout[-1200:])
    proofs = set(re.findall(r"^✓ row(\d+) :", run.stdout, re.M))
    rejected = set(re.findall(r"\(theorem row(\d+)\): [^\n]*auto failed", run.stdout))
    for i, (claim, valid) in enumerate(examples):
        if (str(i) in proofs) != valid or (str(i) in rejected) == valid:
            raise SystemExit(f"wrong result for row{i} {claim} (valid={valid})")
    print(f"{len(proofs)} rankings proved, {len(rejected)} repeatable transitions rejected")


if __name__ == "__main__":
    main()
