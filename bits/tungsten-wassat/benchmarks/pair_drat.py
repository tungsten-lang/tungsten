#!/usr/bin/env python3
"""Lift an XOR-pair quotient refutation to one DRAT proof on the input CNF."""

import argparse
from itertools import product
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "competition"))
from check_output import parse_cnf


def extend(n, clauses, out):
    def emit(*xs):
        print(*xs, 0, file=out)

    if n % 2:
        raise ValueError("expected pairs")
    for x in range(1, n, 2):
        y, q = x+1, n+(x+1)//2
        # Introduce q iff x XOR y. Place the fresh RAT pivot first.
        emit(q, x, -y)
        emit(q, -x, y)
        emit(-q, x, y)
        emit(-q, -x, -y)

    i = 0
    while i < len(clauses):
        row = clauses[i]
        if not row or len(row) % 2 or len(row) > 16:
            raise ValueError("unsupported block width")
        pairs, projected = [], []
        for a, b in zip(row[::2], row[1::2]):
            if not abs(a) % 2 or abs(b) != abs(a)+1:
                raise ValueError("invalid pair")
            sign = 1 if a*b > 0 else -1
            pairs.append((abs(a), sign*abs(b)))
            projected.append(sign*((abs(a)+1)//2))
        if len(set(map(abs, projected))) != len(pairs):
            raise ValueError("repeated pair")
        k = 1 << len(pairs)
        signed = [tuple(x*s for pair, s in zip(pairs, signs) for x in pair)
                  for signs in product((1, -1), repeat=len(pairs))]
        if set(map(tuple, clauses[i:i+k])) != set(signed):
            raise ValueError("incomplete block")
        i += k
        # Each two rows A v a v b, A v ~a v ~b imply A v q.
        # The intermediate A v q v a makes the second step RUP.
        tail = []
        for j in reversed(range(len(pairs))):
            q = projected[j]
            tail.append(n+q if q > 0 else q-n)
            for prefix in signed[::1 << (len(pairs)-j)]:
                emit(*prefix[:2*j], *tail, pairs[j][0])
                emit(*prefix[:2*j], *tail)
        yield projected


def generate(formula, solver, proof):
    n, clauses = parse_cnf(formula)
    with tempfile.TemporaryDirectory() as temp, proof.open("x") as out:
        reduced = Path(temp) / "quotient.cnf"
        suffix = Path(temp) / "suffix.drat"
        rows = list(extend(n, clauses, out))
        with reduced.open("w") as stream:
            print("p cnf", n//2, len(rows), file=stream)
            for row in rows:
                print(*row, 0, file=stream)
        result = subprocess.run([solver, reduced, "--drat", suffix])
        if result.returncode != 20:
            raise ValueError("quotient not refuted")
        with suffix.open() as stream:
            for line in stream:
                fields = line.split()
                if fields[0] == "d":
                    fields.pop(0)
                    out.write("d ")
                *xs, end = map(int, fields)
                if end or any(not x for x in xs):
                    raise ValueError("invalid DRAT step")
                print(*(n+x if x > 0 else x-n for x in xs), 0, file=out)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("formula", type=Path)
    parser.add_argument("solver", type=Path)
    parser.add_argument("proof", type=Path)
    args = parser.parse_args()
    generate(args.formula, args.solver, args.proof)
