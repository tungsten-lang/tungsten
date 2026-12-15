#!/usr/bin/env python3
"""Check small suffixes by enumeration, then exercise the original-CNF projection."""

from functools import lru_cache
from itertools import combinations, product
import os
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory

from sc2026 import competition_output, lane_of, model_satisfies
from verify_sorting_bound import check_cover, check_projection, check_ranks, ordered, suffix_cnf


def matchings(wires):
    if not wires:
        yield ()
        return
    i, *rest = wires
    yield from matchings(rest)
    for j in rest:
        for tail in matchings([v for v in rest if v != j]):
            yield ((i, j), *tail)


def apply(x, layer):
    for i, j in layer:
        if x >> i & 1 and not x >> j & 1:
            x ^= (1 << i) | (1 << j)
    return x


@lru_cache(None)
def sortable(n, depth):
    # No normal-form restrictions, permutations or matching reductions.
    layers = [tuple(apply(x, layer) for x in range(1 << n)) for layer in matchings(range(n))]
    valid = ordered(n)
    answers = set()
    for network in product(layers, repeat=depth):
        rows = range(1 << n)
        for layer in network:
            rows = [layer[x] for x in rows]
        answers.add(frozenset(i for i, x in enumerate(rows) if x in valid))
    return answers


def fixture(tests, n=8, depth=3):
    """Full matching and signal clauses, with constant inputs and outputs."""
    clauses = []
    labels = [0]
    layers = []

    def fresh(x=0):
        labels.append(x)
        return len(labels) - 1

    for t in range(depth):
        layer = [[0] * n for _ in range(n)]
        for i, j in combinations(range(n), 2):
            layer[i][j] = layer[j][i] = fresh()
        layers.append(layer)
        for row in layer:
            clauses.extend([[-a, -b] for a, b in combinations(filter(bool, row), 2)])
    flags = []
    for layer in layers:
        flags.append([fresh() for _ in range(n)])
        for row, flag in zip(layer, flags[-1]):
            edges = list(filter(bool, row))
            clauses.append([-flag, *edges])
            clauses.extend([[-v, flag] for v in edges])

    def add(*row):
        # Use identity to keep DIMACS variable 1 distinct from True.
        if all(v is not True for v in row):
            clauses.append([v for v in row if v is not False])

    def lit(signal, sign):
        if isinstance(signal, bool):
            return sign == signal
        return signal if sign else -signal

    for x in sorted(tests):
        old = [bool(x >> i & 1) for i in range(n)]
        lo = (x & -x).bit_length() - 1
        hi = ((1 << n) - 1 - x).bit_length()
        for t, layer in enumerate(layers):
            new = [fresh(x) if lo <= i < hi and t + 1 < depth else i >= n - x.bit_count()
                   for i in range(n)]
            for i, flag in enumerate(flags[t]):
                for sign in (False, True):
                    add(flag, lit(old[i], sign), lit(new[i], not sign))
            for i, j in combinations(range(n), 2):
                for a, b in product((False, True), repeat=2):
                    guard = [-layer[i][j], lit(old[i], not a), lit(old[j], not b)]
                    add(*guard, lit(new[i], a and b))
                    add(*guard, lit(new[j], a or b))
            old = new
    return layers, labels, clauses


def rejects(callback, *args):
    try:
        callback(*args)
    except ValueError:
        return
    raise AssertionError("invalid projection was accepted")


def check():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    rng = random.Random(1)
    count = int(os.environ.get("CASES", "80"))
    env = {**os.environ, "WASSAT_SEQUENTIAL": "1", "WASSAT_FLAT_64": "1", "WASSAT_SORTING_BOUND_MS": "15000"}
    with TemporaryDirectory() as directory:
        path = Path(directory) / "test.cnf"

        def solve(*args, workers=1):
            settings = {**env, "WASSAT_SEQUENTIAL": str(int(workers == 1)), "WASSAT_SORTING_WORKERS": str(workers)}
            run = subprocess.run([solver, path, *args], text=True, capture_output=True, env=settings, timeout=25)
            status, model, error = competition_output(run.stdout)
            assert not error and run.returncode == {"sat": 10, "unsat": 20, "unknown": 0}[status], run
            if status == "sat":
                assert model_satisfies(path, model)
            return status, lane_of(run.stdout)

        for i in range(count):
            n, depth = 3 + (i % 3), 2 + (i // 3 % 2)
            words = ordered(n)
            chain = list(range(n))
            for _ in range(rng.randrange(1, 12 * n)):
                k = rng.randrange(n - 1)
                chain[k], chain[k + 1] = chain[k + 1], chain[k]
                words.add(sum(1 << j for j in chain[k + 1:]))
            expected = "sat" if any(words <= good for good in sortable(n, depth)) else "unsat"
            path.write_text(suffix_cnf(words, n, depth))
            assert solve("--fast")[0] == expected, (n, depth, words)

        rejects(check_ranks, ordered(3) | {1}, 3)
        rejects(check_cover, 4, set(range(16)), [set(range(16))])
        tests = set(range(256)) - ordered(8)
        layers, labels, clauses = fixture(tests)

        def write(rows):
            with path.open("w") as f:
                print("p cnf", len(labels) - 1, len(rows), file=f)
                for row in rows:
                    print(*row, 0, file=f)

        write(clauses)
        check_projection(path, layers, labels, 8, 0, tests)
        assert solve("--fast") == ("unsat", "sorting_bound")
        assert solve("--fast", "--conflicts", "1")[1] != "sorting_bound"
        assert solve("--drat", Path(directory) / "test.drat", "--conflicts", "1")[1] != "sorting_bound"
        write(clauses[1:])
        rejects(check_projection, path, layers, labels, 8, 0, tests)

        # Disconnect all signal clauses of one test. The matching clauses
        # alone cannot imply the behavior of every network on that input.
        write([row for row in clauses if all(labels[abs(v)] != 1 for v in row)])
        rejects(check_projection, path, layers, labels, 8, 0, tests)

        # These images need multiple representatives, including a last
        # batch smaller than the configured worker count.
        for layer in [((0, 2), (3, 5)), ((0, 1), (2, 3), (4, 5))]:
            tests = {apply(x, layer) for x in range(256)} - ordered(8)
            layers, labels, clauses = fixture(tests)
            write(clauses)
            assert solve("--fast", workers=3) == ("unsat", "sorting_bound")
        tests = {1 << 6, (1 << 6) | (1 << 5), 3 << 4}
        layers, labels, clauses = fixture(tests)
        write(clauses)
        assert solve("--fast")[0] == "sat"
    print(f"Passed {count} enumerated suffixes and projection checks")


if __name__ == "__main__":
    check()
