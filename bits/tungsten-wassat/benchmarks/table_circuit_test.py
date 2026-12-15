#!/usr/bin/env python3
"""Compare shuffled, first-literal circuit definitions to exhaustive truth tables."""

from itertools import product
import os
from pathlib import Path
import random
import subprocess
from tempfile import TemporaryDirectory

from sc2026 import competition_output, lane_of, model_satisfies


def circuit(rng, alter):
    n = rng.randrange(5, 11)
    values = [list(bits) for bits in product((0, 1), repeat=n)]
    rows = []
    for _ in range(rng.randrange(10, 25)):
        output = len(values[0]) + 1
        inputs = rng.sample(range(1, output), rng.randint(1, 4))
        table = rng.getrandbits(1 << len(inputs))
        for i in range(1 << len(inputs)):
            args = [(-u if i >> j & 1 else u) for j, u in enumerate(inputs)]
            rng.shuffle(args)
            rows.append([output if table >> i & 1 else -output, *args])
        for bits in values:
            i = sum(bits[u - 1] << j for j, u in enumerate(inputs))
            bits.append(table >> i & 1)
    target = rng.choice(values)
    for k in range(n + 1, len(target) + 1):
        if k == len(target) or rng.randrange(3) == 0:
            bit = target[k - 1] ^ (alter and k == len(target))
            rows.append([k if bit else -k])
            values = [bits for bits in values if bits[k - 1] == bit]
    perm = [0] + [x * rng.choice((-1, 1)) for x in rng.sample(range(1, output + 1), output)]
    rng.shuffle(rows)
    lines = [f"p cnf {output} {len(rows)}"]
    for row in rows:
        lines.append(" ".join(str(perm[abs(v)] * (1 if v > 0 else -1)) for v in row) + " 0")
    return "\n".join(lines) + "\n", "sat" if values else "unsat"


def check():
    solver = os.environ.get("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    env = {**os.environ, "WASSAT_SEQUENTIAL": "1", "WASSAT_TABLE_CIRCUIT_MS": "1000", "WASSAT_FLAT_64": "1"}
    count = int(os.environ.get("CASES", "100"))
    rng = random.Random(1)
    hits = 0
    covered = None
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "table.cnf"
        for i in range(count):
            text, expected = circuit(rng, bool(i % 2))
            path.write_text(text)
            run = subprocess.run([solver, path, "--fast"], env=env, capture_output=True, text=True, timeout=10)
            status, model, error = competition_output(run.stdout)
            assert not error and status == expected, (i, status, expected, error)
            if expected == "sat":
                assert run.returncode == 10 and model_satisfies(path, model), i
                if lane_of(run.stdout) == "table_circuit":
                    hits += 1
                    covered = text
            else:
                assert run.returncode == 20 and lane_of(run.stdout) != "table_circuit", i
        assert covered is not None, "no proposals exercised"
        path.write_text(covered)
        for mode in (["--fast", "--conflicts", "1"], ["--drat", Path(tmp) / "trace.drat"]):
            run = subprocess.run([solver, path, *mode], env=env, capture_output=True, text=True, timeout=10)
            assert run.returncode in (0, 10, 20) and lane_of(run.stdout) != "table_circuit"
    print(f"Passed {count} shuffled circuits, including {hits} truth table models")


if __name__ == "__main__":
    check()
