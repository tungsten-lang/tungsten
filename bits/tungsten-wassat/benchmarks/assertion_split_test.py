#!/usr/bin/env python3
"""Compare nested assertion splitting with full truth tables on signed DAGs."""

import os

from comparison_split_test import check_circuits


def circuit(rng, index):
    n = rng.randrange(3, 9)
    mask = (1 << (1 << n)) - 1
    values = [0] + [mask // ((1 << (1 << i)) + 1) for i in range(n)]
    clauses = []

    def value(x):
        return values[x] if x > 0 else mask ^ values[-x]

    def conjunction(args):
        out = rng.choice((-1, 1)) * len(values)
        col = mask
        for x in args:
            clauses.append([-out, x])
            col &= value(x)
        clauses.append([out] + [-x for x in args])
        values.append(col if out > 0 else mask ^ col)
        return out

    for _ in range(rng.randint(3, 25)):
        pair = rng.sample(range(1, len(values)), 2)
        conjunction([x * rng.choice((-1, 1)) for x in pair])

    failures = []
    for _ in range(rng.randint(5, 18)):
        a, b = rng.sample(range(1, len(values)), 2)
        alias = conjunction([-a])
        failures.append(conjunction([a, alias, b]))
    if index % 2:
        failures[rng.randrange(len(failures))] = conjunction([1, -2])

    # Distribute one assertion over nested ORs. The last four literals
    # must be negative, including when the underlying signal is positive.
    while len(failures) > 4:
        chunk = rng.randrange(2, min(5, len(failures) - 2))
        merged = -conjunction([-x for x in failures[:chunk]])
        failures = failures[chunk:] + [merged]
    row = []
    for x in failures:
        v = len(values)
        clauses.extend([[-v, -x], [v, x]])
        values.append(mask ^ value(x))
        row.append(-v)
    clauses.append(row)
    expected = "sat" if any(value(x) for x in row) else "unsat"
    rng.shuffle(clauses)
    for clause in clauses:
        rng.shuffle(clause)
    header = f"p cnf {len(values) - 1} {len(clauses)}\n"
    return header + "".join(" ".join(map(str, c)) + " 0\n" for c in clauses), expected


if __name__ == "__main__":
    os.environ["WASSAT_ASSERTION_SPLIT"] = "1"
    check_circuits(circuit, "assertion_split")
