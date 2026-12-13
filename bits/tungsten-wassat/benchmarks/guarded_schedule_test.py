#!/usr/bin/env python3
"""Compare guarded timetable proposals with exhaustive course choices.

WASSAT=<binary> [CASES=96] [SEED=1] python3 guarded_schedule_test.py

Each course has two selectors and two rooms shared by all its lessons.
A lesson in the chosen room forces exactly one of four flags. The only
inter-course restrictions are pairs of incompatible flags and collisions
at the same time. There are more periods than lessons, so distinct periods
always suffice. Enumerating the flag choices is therefore an exact oracle.
"""

from collections import Counter
from itertools import combinations, product
import os
from pathlib import Path
import random
import subprocess
import tempfile

from sc2026 import competition_output, lane_of, model_satisfies


def timetable(rng):
    courses = rng.randint(2, 4)
    periods = rng.randint(9, 12)
    rows, lessons, flags = [], [], []
    nv = 0

    def variables(n):
        nonlocal nv
        nv += n
        return list(range(nv - n + 1, nv + 1))

    for _ in range(courses):
        a, b = variables(2)
        rooms = variables(2)
        flags.append(variables(4))
        rows.extend([[a, b], [-a, -b], [-rooms[0], -rooms[1]]])
        for _ in range(rng.randint(1, 2)):
            times = variables(periods)
            lessons.append(times)
            rows.append(times)
            for t in times:
                rows.append([-t, *rooms])
                for z, (r, selector) in zip(flags[-1], product(rooms, (a, b))):
                    rows.extend([[-t, -r, -selector, z], [-t, -r, selector, -z]])

    for column in zip(*lessons):
        rows.extend([-u, -v] for u, v in combinations(column, 2))

    density = rng.choice((0.25, 0.5, 0.75, 0.95))
    banned = {(u, v) for left, right in combinations(flags, 2)
              for u, v in product(left, right) if rng.random() < density}
    possible = any(not any(pair in banned for pair in combinations(choice, 2))
                   for choice in product(*flags))
    rows.extend([-u, -v] for u, v in sorted(banned))

    mapping = [0] + rng.sample(range(1, nv + 1), nv)
    rng.shuffle(rows)
    lines = [f"p cnf {nv} {len(rows)}"]
    for row in rows:
        rng.shuffle(row)
        values = (mapping[x] if x > 0 else -mapping[-x] for x in row)
        lines.append(" ".join(map(str, values)) + " 0")
    return "\n".join(lines) + "\n", possible


def main():
    solver = os.getenv("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    cases = int(os.getenv("CASES", "96"))
    rng = random.Random(int(os.getenv("SEED", "1")))
    counts = Counter()
    with tempfile.TemporaryDirectory() as tmp:
        cnf = Path(tmp) / "input.cnf"
        for i in range(cases):
            text, possible = timetable(rng)
            cnf.write_text(text)
            run = subprocess.run([solver, cnf, "--fast"], timeout=10, capture_output=True, text=True)
            status, model, error = competition_output(run.stdout)
            expected = "sat" if possible else "unsat"
            if error or status != expected or run.returncode != (10 if possible else 20):
                raise SystemExit(f"case {i} expected {expected}, got {status}, exit {run.returncode}, {error}")
            if possible and not model_satisfies(cnf, model):
                raise SystemExit(f"case {i} returned an invalid model")
            lane = lane_of(run.stdout)
            counts["proposal" if lane == "guarded_schedule" else status] += 1
    if cases >= 32 and (not counts["proposal"] or not counts["unsat"]):
        raise SystemExit(f"incomplete coverage {counts}")
    print(f"{cases} timetable cases passed, {dict(counts)}")


if __name__ == "__main__":
    main()
