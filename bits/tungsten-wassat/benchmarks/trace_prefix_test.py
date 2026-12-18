#!/usr/bin/env python3
"""Compare signed word projections with all valuations of the original pins."""

import os
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory

from sc2026 import competition_output, model_satisfies


def circuit(rng, escape, partial):
    count = 12
    mask = (1 << (1 << count)) - 1
    values = {j: mask // ((1 << (1 << (j - 1))) + 1) for j in range(1, count + 1)}
    gates = []

    def value(x):
        return values[x] if x > 0 else mask ^ values[-x]

    def both(x, y):
        if rng.getrandbits(1):
            x, y = y, x
        gates.append((x, y))
        v = count + len(gates)
        values[v] = value(x) & value(y)
        return v

    def signed(x):
        return x if rng.getrandbits(1) else -x

    root = None
    env = both(1, 2)
    for j in range(10):
        if j == 5:
            env = both(env, 12)
        ctrl = signed(3)
        pins = rng.sample(range(4, 12), 8)
        data = rng.sample(pins, 8)
        left = []
        word = None
        for p, d in zip(pins, data):
            bit = both(ctrl, d)
            if j % 2:
                low = both(-1, signed(rng.choice(pins)))
                bit = both(-both(ctrl, -d), -both(-ctrl, -low))
            left.append(p)
            a = signed(p)
            b = bit if a > 0 else -bit
            equal = both(-both(a, -b), -both(-a, b))
            word = equal if word is None else both(word, equal)
        a = both(left[0], ctrl if j == escape else -ctrl)
        b = both(left[1], -ctrl)
        check = both(both(env, word), -both(-a, -b))
        root = -check if root is None else both(root, -check)

    # A positive use needs both implications, a negative use the converse.
    used = {-root}
    rows = [[-root]]
    for v in range(root, count, -1):
        x, y = gates[v - count - 1]
        if not partial or -v in used:
            rows.append([v, -x, -y])
            used.update((-x, -y))
        if not partial or v in used or -v not in used:
            rows.extend([[-v, x], [-v, y]])
            used.update((x, y))
    text = f"p cnf {root} {len(rows)}\n"
    text += "".join(" ".join(map(str, row)) + " 0\n" for row in reversed(rows))
    return text, value(-root) != 0


def check():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    env = {**os.environ, "WASSAT_LONG_SEARCH": "1"}
    rng = random.Random(9201)
    hits = [0, 0]
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "test.cnf"
        for i in range(120):
            partial = i % 2
            src, sat = circuit(rng, i % 10 if i % 4 < 2 else -1, partial)
            assert sat == (i % 4 < 2)
            path.write_text(src)
            run = subprocess.run([solver, path, "--fast", "--sequential"], env=env, timeout=15,
                                 capture_output=True, text=True)
            status, model, error = competition_output(run.stdout)
            assert run.returncode == (10 if sat else 20), (src, run)
            assert not error and status == ("sat" if sat else "unsat"), (src, run)
            if sat:
                assert model_satisfies(path, model), (src, run)
            elif "c lane: trace_prefix" in run.stdout:
                hits[partial] += 1
    assert all(hits), hits
    print(f"120 circuits checked, {hits[0]} full and {hits[1]} one-sided trace refutations")


if __name__ == "__main__":
    check()
