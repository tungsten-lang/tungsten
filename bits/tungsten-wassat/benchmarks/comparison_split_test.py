#!/usr/bin/env python3
"""Check the fast comparison search against exhaustive circuit evaluation.

Run with WASSAT=/path/to/wassat python3 comparison_split_test.py.
"""

from collections import Counter
from pathlib import Path
import os
import random
import subprocess
import tempfile

from sc2026 import competition_output, lane_of, model_satisfies


def circuit(rng, index, *, nested=False):
    # One bit per assignment to the primary inputs. Each gate defines its
    # output uniquely, so evaluating these columns covers every model.
    inputs = rng.randrange(4, 9)
    mask = (1 << (1 << inputs)) - 1
    values = [0] + [mask // ((1 << (1 << j)) + 1) for j in range(inputs)]
    rows = []

    def value(x):
        return values[x] if x > 0 else mask ^ values[-x]

    def literal():
        return rng.choice([-1, 1]) * rng.randint(1, len(values) - 1)

    def gate(kind, *args):
        out = len(values)
        if kind == 0:
            a, b = args
            values.append(value(a) ^ value(b))
            clauses = [[-a, -b, -out], [a, b, -out], [a, -b, out], [-a, b, out]]
            rng.shuffle(clauses)
        else:
            bits = mask if kind == 1 else 0
            for arg in args:
                bits = bits & value(arg) if kind == 1 else bits | value(arg)
            values.append(bits)
            clauses = [[x * kind, -kind * out] for x in args]
            rng.shuffle(clauses)
            clauses.append([-x * kind for x in args] + [out * kind])
        rows.extend(clauses)
        return out

    for _ in range(rng.randrange(2, 30)):
        a, b = rng.sample(range(1, len(values)), 2)
        gate(rng.choice([-1, 0, 1]), rng.choice([-1, 1]) * a, b)

    # Vary both the comparison and a separate output. True operands
    # exercise the normal wide-gate admission rule with few free inputs.
    a, b, c = rng.sample(range(2, len(values)), 3)
    ab = gate(1, a, b)
    bc = gate(1, b, c)
    common = []
    for _ in range(126):
        x = literal()
        common.append(gate(-1, x, -x))
    left = gate(1, ab, c, *common)
    right = gate(1, a if index % 4 == 0 else literal(), bc, *reversed(common))
    if nested:
        # The two gates can agree only when enabled and left != right.
        # Shuffle both sets of operands together, including the guard.
        terms = [left, -right]
        rng.shuffle(terms)
        guard = rng.choice([-1, 1])
        pos = rng.randrange(3)
        terms.insert(pos, guard)
        both = gate(1, *terms)
        terms[pos] = -guard
        either = gate(-1, *terms)
        guarded = -gate(0, *rng.sample([both, either], 2))
    else:
        compare = gate(0, left, right)
        guarded = gate(1, rng.choice([-1, 1]), compare)
    other = gate(1, literal() if index % 4 == 1 else -a, a)
    extra = gate(0, gate(1, a, b), -gate(-1, -a, -b))
    if nested:
        guarded = gate(-1, guarded, other)
        out = gate(-1, guarded, extra)
    else:
        out = gate(-1, guarded, other, extra)
    for row in rows:
        bits = 0
        for x in row:
            bits |= value(x)
        assert bits == mask
    rows.append([out])
    text = f"p cnf {out} {len(rows)}\n" + "".join(" ".join(map(str, row)) + " 0\n" for row in rows)
    return text, "sat" if values[out] else "unsat"


def nested_circuit(rng, index):
    return circuit(rng, index, nested=True)


def check_circuits(generate, lane):
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    rng = random.Random(int(os.environ.get("SEED", "1")))
    counts = Counter()
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "comparison.cnf"
        for index in range(int(os.environ.get("CASES", "210"))):
            text, expected = generate(rng, index)
            path.write_text(text)
            run = subprocess.run([solver, path, "--fast"], capture_output=True, text=True, timeout=10)
            status, model, error = competition_output(run.stdout)
            if error or status != expected or run.returncode != (10 if expected == "sat" else 20):
                raise SystemExit(f"case {index} expected {expected}, got {status}, exit {run.returncode}, {error}")
            if status == "sat" and not model_satisfies(path, model):
                raise SystemExit(f"case {index} failed model replay")
            if status == "unsat" and lane_of(run.stdout) != lane:
                raise SystemExit(f"case {index} missed {lane}")
            counts[status] += 1
    print(f"Exhaustive {lane} checks passed for {dict(counts)}")


if __name__ == "__main__":
    check_circuits(circuit, "comparison_split")
    check_circuits(nested_circuit, "comparison_split")
