#!/usr/bin/env python3
"""Check fresh grids or replay the SC2026 cases whose stored seeds were retired."""

import argparse
from itertools import combinations, product
from math import gcd
import os
from pathlib import Path
import random
import subprocess
import tempfile
import time

from sc2026 import DEFAULT_DIR, competition_output, lane_of, model_satisfies


def grid(path, n):
    """Choose 2n points with quarter-turn symmetry and no collinear triple."""
    rng = random.Random(n)
    cells = list(product(range(n), repeat=2))
    rng.shuffle(cells)
    orbit = {}
    for x, y in cells:
        if (x, y) not in orbit:
            variable = len(orbit) // 4 + 1
            for _ in range(4):
                orbit[x, y] = variable
                x, y = y, n - 1 - x

    # At least one point must remain after omitting any single cell.
    clauses = set()
    for x in range(n):
        row = [orbit[x, y] for y in range(n)]
        for v in set(row):
            if row.count(v) == 1:
                clauses.add(tuple(sorted(set(row) - {v})))

    # Walk each lattice line from its first cell in primitive steps.
    for (x, y), (u, v) in combinations(sorted(cells), 2):
        a, b = u - x, v - y
        if gcd(a, b) != 1 or (0 <= x-a < n and 0 <= y-b < n):
            continue
        line = []
        while 0 <= x < n and 0 <= y < n:
            line.append(-orbit[x, y])
            x += a
            y += b
        for triple in combinations(line, 3):
            clauses.add(tuple(sorted(set(triple))))
    rows = list(clauses)
    rng.shuffle(rows)
    with path.open("w", encoding="ascii") as stream:
        print("p cnf", n*n//4, len(rows), file=stream)
        for row in rows:
            print(*row, 0, file=stream)
    return orbit


def shuffle(source, dest, seed):
    """The no-three-in-line files have one DIMACS clause per line."""
    rng = random.Random(seed)
    rows = []
    with source.open(encoding="ascii") as stream:
        header = next(stream)
        nv, nc = map(int, header.split()[2:])
        mapping = [0] + rng.sample(range(1, nv + 1), nv)
        for line in stream:
            clause = list(map(int, line.split()))
            if clause.pop() != 0 or 0 in clause:
                raise ValueError(f"Expected one clause per line in {source}")
            row = [mapping[v] if v > 0 else -mapping[-v] for v in clause]
            rng.shuffle(row)
            rows.append(" ".join(map(str, row)) + " 0\n")
    if len(rows) != nc:
        raise ValueError(f"Wrong clause count in {source}")
    rng.shuffle(rows)
    with dest.open("w", encoding="ascii") as stream:
        stream.write(header)
        stream.writelines(rows)
    return mapping


def check(args, original, path, mapping):
    env = dict(os.environ, WASSAT_BACKDOOR_SEARCH="0",
               WASSAT_GROUPED_COVER="1")
    start = time.perf_counter()
    proc = subprocess.run([args.solver, path, "--fast"], env=env, text=True,
                          capture_output=True, timeout=args.timeout)
    elapsed = time.perf_counter() - start
    status, model, error = competition_output(proc.stdout)
    lane = lane_of(proc.stdout)
    if error or proc.returncode != 10 or status != "sat" or lane != "grouped_cover":
        raise RuntimeError(f"{path.name} failed ({proc.returncode}, {status}, {lane}, {error})")
    if mapping:
        model = {v: model[mapping[v]] for v in range(1, len(mapping))}
    if not model_satisfies(original, model):
        raise RuntimeError(f"{path.name} model failed replay against {original.name}")
    return elapsed, model


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dir", type=Path, default=DEFAULT_DIR)
    parser.add_argument("--generated", action="store_true", help="use fresh even grids without a corpus")
    parser.add_argument("--solver", type=Path, default=Path(__file__).resolve().parents[1] / "bin/wassat")
    parser.add_argument("--seeds", type=int, nargs="+", default=[17])
    parser.add_argument("--timeout", type=float, default=2)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as scratch:
        if args.generated:
            for n in range(6, 33, 2):
                path = Path(scratch) / f"grid-{n}.cnf"
                orbit = grid(path, n)
                seconds, model = check(args, path, path, None)
                points = [p for p, v in orbit.items() if model[v]]
                if len(points) != 2*n or any(
                    (u-x)*(b-y) == (a-x)*(v-y)
                    for (x, y), (u, v), (a, b) in combinations(points, 3)
                ):
                    raise RuntimeError(f"Invalid geometry on {path.name}")
                print(f"grid {n} verified {len(points)} points in {seconds:.3f}s")
            return
        for size in (33, 34, 35, 36, 37, 38, 39, 40, 42, 46):
            name = f"ntil-90d-{size}"
            matches = list(args.dir.glob(f"{name}--*.cnf"))
            if len(matches) != 1:
                parser.error(f"Expected one {name} input in {args.dir}, found {len(matches)}")
            original = matches[0]
            seconds, _ = check(args, original, original, None)
            print(f"{name} original {seconds:.3f}s", flush=True)
            for seed in args.seeds:
                path = Path(scratch) / f"permuted-{seed}.cnf"
                mapping = shuffle(original, path, seed)
                seconds, _ = check(args, original, path, mapping)
                print(f"{name} shuffle {seed} {seconds:.3f}s", flush=True)


if __name__ == "__main__":
    main()
