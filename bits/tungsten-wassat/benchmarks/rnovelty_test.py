#!/usr/bin/env python3
"""Check R-Novelty+ traces against a direct clause recount on small CNFs."""

from itertools import product
import os
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory

from sc2026 import competition_output, lane_of, model_satisfies


def mt(seed):
    # Python uses a different seeding procedure. Supply the single-word
    # initialization, then use Python's own twister to generate the draws.
    words = [seed]
    for i in range(1, 624):
        x = words[-1]
        words.append((1812433253 * (x ^ (x >> 30)) + i) & 0xffffffff)
    rng = random.Random(0)
    rng.setstate((3, tuple(words + [624]), None))
    return lambda: rng.getrandbits(32)


def reference(n, clauses, seed, maxima, offset):
    if maxima:
        def label(v):
            return str(v + offset if v > 0 else v - offset)

        clauses = [sorted(c, key=label) for c in sorted(map(sorted, clauses))]
    literals = list(map(set, clauses))
    draw = mt(seed)
    for _ in range(offset):
        draw()
    true = {v if draw() & 1 else -v for v in range(1, n + 1)}
    age = [0] * (n + 1)

    def missing(values):
        return [i for i, row in enumerate(literals) if row.isdisjoint(values)]

    def score(v):
        return len(missing(true ^ {v, -v})), age[v]

    missed = missing(true)
    for step in range(1, 10001):
        if not missed:
            return step, {abs(v): v > 0 for v in true}
        roam = draw() <= 42949672
        row = list(map(abs, clauses[missed[draw() % len(missed)]]))
        if roam:
            v = row[draw() % len(row)]
        else:
            best, other = sorted(row, key=score)[:2]
            recent = max(row, key=age.__getitem__)
            v = other if best == recent and score(other)[0] - score(best)[0] == 1 else best
        age[v] = step + 1
        true ^= {v, -v}
        after = missing(true)
        missed.extend(c for c in after if c not in missed)
        for c in sorted(set(missed) - set(after)):
            i = missed.index(c)
            missed[i] = missed[-1]
            missed.pop()
    return None


def sample(rng):
    n = rng.randint(10, 22)
    target = {v * rng.choice((-1, 1)) for v in range(1, n + 1)}
    clauses = []
    while len(clauses) < 5 * n:
        row = rng.sample(range(1, n + 1), rng.choice((3, 3, 3, 4, 5)))
        row = [v * rng.choice((-1, 1)) for v in row]
        if not target.isdisjoint(row):
            clauses.append(row)
    return n, clauses


def check():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    base = {**os.environ, "WASSAT_SEQUENTIAL": "1", "WASSAT_RNOVELTY_MS": "1000", "WASSAT_FLAT_64": "1"}
    rng = random.Random(17)
    cases = int(os.environ.get("CASES", "100"))
    traces = flips = 0
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "walk.cnf"
        for i in range(cases):
            n, clauses = sample(rng)
            seed, offset = (i * 0xffffffff, i * 65535) if i < 2 else (rng.getrandbits(32), rng.randrange(100))
            path.write_text(f"p cnf {n} {len(clauses)}\n" +
                            "".join(" ".join(map(str, c)) + " 0\n" for c in clauses))
            for order in ("input", "maxima"):
                expected = reference(n, clauses, seed, order == "maxima", offset)
                if expected is None:
                    continue
                steps, assignment = expected
                env = {**base, "WASSAT_RNOVELTY_SEED": str(seed), "WASSAT_RNOVELTY_ORDER": order,
                       "WASSAT_RNOVELTY_OFFSET": str(offset)}
                run = subprocess.run([solver, path, "--fast"], env=env, capture_output=True, text=True, timeout=10)
                status, model, error = competition_output(run.stdout)
                assert not error and status == "sat" and run.returncode == 10, (i, order, error, run.stdout)
                assert model_satisfies(path, model), (i, order)
                assert lane_of(run.stdout) == "rnovelty", (i, order, run.stdout)
                assert model == assignment, (i, order, steps, run.stdout)
                assert f"c rnovelty steps={steps}" in run.stdout.splitlines(), (i, order, steps, run.stdout)
                traces += 1
                flips += steps - 1
        assert traces >= cases and flips > 0
        for args in (["--fast", "--conflicts", "1"], ["--drat", Path(tmp) / "trace.drat"]):
            run = subprocess.run([solver, path, *args], env=base, capture_output=True, text=True, timeout=10)
            assert run.returncode in (0, 10, 20) and lane_of(run.stdout) != "rnovelty"
        for key, value in (("ORDER", "bad"), ("SEED", "4294967296"), ("OFFSET", "-1"), ("MS", "3600001")):
            name = "WASSAT_RNOVELTY_" + key
            run = subprocess.run([solver, path, "--fast"], env={**base, name: value},
                                 capture_output=True, text=True, timeout=10)
            assert run.returncode == 1 and name in run.stdout + run.stderr
        # Exactly one clause fails at every step. The search must give the
        # formula back to the portfolio when it runs out of time.
        with path.open("w") as stream:
            print("p cnf 3 8", file=stream)
            for a, b, c in product((-1, 1), repeat=3):
                print(a, 2 * b, 3 * c, 0, file=stream)
        env = {**base, "WASSAT_RNOVELTY_MS": "20", "WASSAT_PROFILE": "1"}
        run = subprocess.run([solver, path, "--fast"], env=env, capture_output=True, text=True, timeout=10)
        assert run.returncode == 20 and lane_of(run.stdout) != "rnovelty"
        assert "cli.rnovelty " in run.stderr
    print(f"Matched {traces} models and step counts over {flips} flips")


if __name__ == "__main__":
    check()
