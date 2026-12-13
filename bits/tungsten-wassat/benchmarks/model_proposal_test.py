#!/usr/bin/env python3
"""Generate signed, permuted SAT proposals and check every answer by replay."""

from collections import Counter
from itertools import combinations, permutations, product
import os
from pathlib import Path
import random
import subprocess
import tempfile

from sc2026 import competition_output, lane_of, model_satisfies


class Formula:
    def __init__(self):
        self.nv = 0
        self.rows = []

    def var(self):
        self.nv += 1
        return self.nv

    def write(self, path, rng):
        mapping = [0] + [v * rng.choice([-1, 1]) for v in rng.sample(range(1, self.nv + 1), self.nv)]
        rng.shuffle(self.rows)
        with path.open("w") as out:
            print("p cnf", self.nv, len(self.rows), file=out)
            for row in self.rows:
                lits = [mapping[x] if x > 0 else -mapping[-x] for x in row]
                rng.shuffle(lits)
                print(*lits, 0, file=out)


def tensor(rng, shape, zero=False):
    f = Formula()
    a, b, c = shape
    # Every slice decomposes into at most min(b,c) outer products.
    terms = [[f.var() for _ in range(a + b + c)] for _ in range(a * min(b, c))]
    for i, j, k in product(range(a), range(b), range(c)):
        acc = None
        for term in terms:
            x, y, z = term[i], term[a + j], term[a + b + k]
            g = f.var()
            f.rows.extend([(-x, -y, -z, g), (-g, x), (-g, y), (-g, z)])
            if acc is None:
                acc = g
            else:
                t = f.var()
                f.rows.extend([(-acc, -g, -t), (-acc, g, t), (acc, -g, t), (acc, g, -t)])
                acc = t
        f.rows.append((-acc if zero else rng.choice([acc, -acc]),))

    for left, right in zip(terms, terms[1:]):
        x, y = left[0], right[0]
        s = f.var()
        f.rows.extend([(-x, y), (-x, s), (y, s), (x, -y, -s)])
        for x, y in zip(left[1:], right[1:]):
            t = f.var()
            f.rows.extend([(-s, -x, y), (-s, -x, t), (-s, y, t), (x, -y, -t), (-t, s)])
            s = t
    return f


def code(bits, value):
    return tuple(x if value & (1 << i) else -x for i, x in enumerate(bits))


def quasigroup(n):
    f = Formula()
    width = (n - 1).bit_length()
    table = {ij: [f.var() for _ in range(width)] for ij in permutations(range(n), 2)}
    for (i, j), word in table.items():
        for v in (i, j):
            flag = f.var()
            pattern = code(word, v)
            f.rows.append((-flag,))
            f.rows.extend((-flag, x) for x in pattern)
            f.rows.append((flag, *(-x for x in pattern)))
        for v in range(n, 1 << width):
            f.rows.append(tuple(-x for x in code(word, v)))
        # Address the cell (j*i, i*j) through a buffered selector bus.
        bus = []
        for x in table[j, i] + word:
            if x != word[-1]:
                t = f.var()
                f.rows.extend([(x, -t), (-x, t)])
                x = t
            s = f.var()
            f.rows.extend([(x, -s), (-x, s)])
            bus.append(s)
        for (u, v), output in table.items():
            guard = tuple(-x for x in code(bus, u + (v << width)))
            f.rows.extend((*guard, x) for x in code(output, i))
    return f


def golfers():
    f = Formula()
    players = range(9)
    previous = {}
    for w in range(3):
        seats = [[f.var() for _ in players] for _ in players]
        for row in seats + list(zip(*seats)):
            f.rows.append(row)
            f.rows.extend((-u, -v) for u, v in combinations(row, 2))
        if w < 2:
            for i in players:
                f.rows.append((seats[i][i if w == 0 else 3 * (i % 3) + i // 3],))
        for g in range(3):
            flags = [f.var() for _ in players]
            for p, flag in enumerate(flags):
                choices = [row[p] for row in seats[3*g:3*g+3]]
                f.rows.append((-flag, *choices))
                f.rows.extend((-x, flag) for x in choices)
            for i, j in combinations(players, 2):
                met = f.var()
                f.rows.append((-flags[i], -flags[j], met))
                if (i, j) in previous:
                    old = previous[i, j]
                    f.rows.extend([(-old, met), (-old, -flags[i], -flags[j])])
                previous[i, j] = met
    return f


def main():
    solver = os.getenv("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    rng = random.Random(int(os.getenv("SEED", "1")))
    cases = [("tensor_rank", tensor(rng, shape)) for shape in
             [(2, 2, 2), (2, 3, 4), (3, 4, 2), (4, 4, 4)]]
    cases.extend([("tensor_rank", tensor(rng, (2, 2, 3), zero=True)),
                  ("quasigroup", quasigroup(5)), ("social_golfer", golfers())])
    counts = Counter()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "case.cnf"
        for i, (lane, formula) in enumerate(cases):
            for trial in range(4):
                conflict = trial == 3
                if conflict:
                    # Preserve the recognizable circuit and add an inconsistent residual.
                    x, y = formula.var(), formula.var()
                    formula.rows.extend(product((x, -x), (y, -y)))
                formula.write(path, rng)
                run = subprocess.run([solver, path, "--fast"], capture_output=True, text=True, timeout=10)
                status, model, error = competition_output(run.stdout)
                actual = lane_of(run.stdout)
                expected = ("unsat", 20) if conflict else ("sat", 10)
                if error or (status, run.returncode) != expected or (not conflict and lane != actual):
                    raise SystemExit(f"case {i}/{trial} expected {lane} {expected}, got {actual} "
                                     f"{status} exit {run.returncode} {error}")
                if not conflict and not model_satisfies(path, model):
                    raise SystemExit(f"case {i}/{trial} invalid model")
                counts["unsat" if conflict else lane] += 1
    print(f"{sum(counts.values())} generated proposals passed, {dict(counts)}")


if __name__ == "__main__":
    main()
