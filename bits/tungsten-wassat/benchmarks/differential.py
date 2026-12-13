#!/usr/bin/env python3
"""Deterministic randomized differential and certificate test for Wassat."""

from __future__ import annotations

from itertools import combinations, product
import os
from pathlib import Path
import random
import shutil
import subprocess
import tempfile

from sc2026 import competition_output, model_satisfies


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
WASSAT = os.environ.get("WASSAT", str(ROOT / "bin" / "wassat"))
WRAT = os.environ.get("WRAT", str(REPO / "bits" / "tungsten-wrat" / "bin" / "wrat"))
CADICAL = os.environ.get("CADICAL", shutil.which("cadical") or "")
CASES = int(os.environ.get("CASES", "200"))
SMALL_CASES = int(os.environ.get("SMALL_CASES", "64"))
SEED = int(os.environ.get("SEED", "20260721"))
TIMEOUT = float(os.environ.get("TIMEOUT", "20"))


def exhaustive_verdict(nvars, clauses):
    for bits in product((False, True), repeat=nvars):
        if all(any(bits[abs(v) - 1] == (v > 0) for v in row) for row in clauses):
            return "sat"
    return "unsat"


def small_cases():
    # Minimized false UNSATs from applying original pruning clauses to
    # variables eliminated by the portfolio's shared preprocessor.
    for n, rows in [
        (3, [[-2, 3], [2, 1], [-1, -2]]),
        (6, [[1, -2], [-3, -4], [3, -2], [5, 6], [-2, -6]]),
    ]:
        yield f"pruning-{n}", n, rows, exhaustive_verdict(n, rows)

    # Five rows need four columns. Column zero uses guarded room resources
    # instead of direct exclusions. Removing the last resource conflict lets
    # two rows share that column and leaves three columns for the others.
    rows = [list(range(4 * i + 1, 4 * i + 5)) for i in range(5)]
    clauses = rows + [[41]]
    rooms = [[21 + 2 * i, 22 + 2 * i] for i in range(5)]
    for row, pair in zip(rows, rooms):
        clauses.append([-row[0], *pair])
        clauses.extend([-row[0], -r, -41, r + 10] for r in pair)
    for i, j in combinations(range(5), 2):
        clauses.extend([-rows[i][k], -rows[j][k]] for k in range(1, 4))
        clauses.extend([-(r + 10), -(s + 10)] for r, s in product(rooms[i], rooms[j]))
    yield "guarded-capacity", 41, clauses, "unsat"
    yield "guarded-capacity-open", 41, clauses[:-1], "sat"

    # Sample with replacement to include duplicate literals and tautologies.
    # Keep a separate RNG so changing SMALL_CASES never shifts the CaDiCaL set.
    rng = random.Random(SEED)
    for i in range(SMALL_CASES):
        n = rng.randint(1, 9)
        rows = [[rng.choice((-1, 1)) * rng.randint(1, n) for _ in range(rng.randint(2, 5))]
                for _ in range(rng.randint(2 * n, 6 * n))]
        if i % 4 == 0:
            a, b = rng.randint(1, n), rng.randint(1, n)
            rows.extend([[x, y] for x in (a, -a) for y in (b, -b)])
            rng.shuffle(rows)
        yield f"small-{i:04d}", n, rows, exhaustive_verdict(n, rows)


def transformed_cases():
    """Exhaustive small oracles, including the OR and XOR projection failures."""
    bases = [
        [[-1, -2], [1], [3], [4], [2, 3]],
        [[-1, -2], [-3, -4], [1, 2], [3, 4]],
        [[1, 2], [1, -2], [-1, 2], [-1, -2], [3, 4]],
    ]
    for i, base in enumerate(bases):
        expected = exhaustive_verdict(4, base)
        for name, clauses in [
            ("original", base),
            ("reordered", [row[::-1] for row in reversed(base)]),
            ("renumbered", [[(5 - abs(v)) * (1 if v > 0 else -1) for v in row] for row in base]),
            ("inverted", [[-v for v in row] for row in base]),
        ]:
            yield f"base-{i}-{name}", 4, clauses, expected
        for gate in ("or", "xor"):
            # Both substitutions map onto both truth values. Distribute
            # each disjunction over the CNFs encoding its signed literals.
            def expand(v):
                a, b = 2 * abs(v) - 1, 2 * abs(v)
                if gate == "or":
                    return [[a, b]] if v > 0 else [[-a], [-b]]
                return [[a, b], [-a, -b]] if v > 0 else [[-a, b], [a, -b]]

            expanded = [sum(parts, []) for row in base
                        for parts in product(*(expand(v) for v in row))]
            yield f"base-{i}-{gate}", 8, expanded, expected


def check_run(cnf, expected, args, proofs=()):
    run = subprocess.run([WASSAT, *args], capture_output=True, text=True, timeout=TIMEOUT)
    status, assignment, error = competition_output(run.stdout)
    if error or status != expected or run.returncode != {"sat": 10, "unsat": 20}[expected]:
        raise SystemExit(f"{run.args}: expected {expected}, got {run.returncode} "
                         f"{error or run.stdout} {run.stderr}")
    if status == "sat":
        if not model_satisfies(cnf, assignment):
            raise SystemExit(f"invalid Wassat model: {run.args}")
        if any(proof.exists() for proof in proofs):
            raise SystemExit(f"SAT run left a certificate: {run.args}")
        return
    for proof in proofs:
        checked = subprocess.run([WRAT, cnf, proof], capture_output=True, text=True, timeout=TIMEOUT)
        if checked.returncode != 0 or "s VERIFIED" not in checked.stdout.splitlines():
            raise SystemExit(f"proof failed independent checking: {proof} {checked.stdout} {checked.stderr}")


def check_case(root, name, nvars, clauses, expected=None):
    cnf = root / f"{name}.cnf"
    cnf.write_text(
        f"p cnf {nvars} {len(clauses)}\n"
        + "".join(" ".join(map(str, clause)) + " 0\n" for clause in clauses)
    )
    small = expected is not None
    if not small:
        reference = subprocess.run([CADICAL, cnf], capture_output=True, text=True, timeout=TIMEOUT)
        expected = {10: "sat", 20: "unsat"}.get(reference.returncode)
        if not expected:
            raise SystemExit(f"CaDiCaL did not decide {cnf}: {reference.stderr}")
    check_run(cnf, expected, [cnf, "--fast"])
    drat = cnf.with_suffix(".drat")
    if small or expected == "unsat":
        check_run(cnf, expected, [cnf, "--drat", drat], [drat])
    if small:
        hinted = cnf.with_suffix(".wrat")
        check_run(cnf, expected, ["portfolio", cnf, "--fast", "--threads", "2"])
        check_run(cnf, expected, ["portfolio", cnf, "--proof", hinted], [hinted])
    return expected


if not Path(WASSAT).is_file():
    raise SystemExit(f"Wassat binary not found: {WASSAT}")
if not Path(WRAT).is_file():
    raise SystemExit(
        f"tungsten-wrat binary not found: {WRAT}; certificate checking is mandatory"
    )
if CASES and not CADICAL:
    raise SystemExit("CaDiCaL not found; set CADICAL to run the differential test")

rng = random.Random(SEED)
counts = {"sat": 0, "unsat": 0}

with tempfile.TemporaryDirectory(prefix="wassat-differential-") as directory:
    root = Path(directory)
    # CASES=0 runs only the self-contained checks.
    for fixture in small_cases():
        counts[check_case(root, *fixture)] += 1
    for fixture in transformed_cases():
        counts[check_case(root, *fixture)] += 1
    for case in range(CASES):
        clauses: list[list[int]] = []
        if case % 3 == 0:
            # Planted SAT, so model validation gets substantial coverage.
            nvars = rng.randint(5, 40)
            planted = {v: bool(rng.getrandbits(1)) for v in range(1, nvars + 1)}
            for _ in range(rng.randint(3 * nvars, 6 * nvars)):
                clause = []
                for _ in range(rng.randint(2, min(5, nvars))):
                    variable = rng.randint(1, nvars)
                    clause.append(variable if rng.getrandbits(1) else -variable)
                if not any((literal > 0) == planted[abs(literal)] for literal in clause):
                    clause[0] = 0 - clause[0]
                clauses.append(clause)
        elif case % 3 == 1:
            # Random 3-SAT straddling the phase transition.
            nvars = rng.randint(8, 40)
            for _ in range(rng.randint(3 * nvars, 6 * nvars)):
                variables = rng.sample(range(1, nvars + 1), 3)
                clauses.append([v if rng.getrandbits(1) else -v for v in variables])
        else:
            # A nontrivial guaranteed-UNSAT pigeonhole core, with its
            # variables randomly permuted to avoid one lucky fixed ordering.
            holes = rng.randint(2, 6)
            pigeons = holes + 1
            nvars = pigeons * holes
            permutation = list(range(1, nvars + 1))
            rng.shuffle(permutation)

            def variable(pigeon: int, hole: int) -> int:
                return permutation[pigeon * holes + hole]

            for pigeon in range(pigeons):
                clauses.append([variable(pigeon, hole) for hole in range(holes)])
            for hole in range(holes):
                for left in range(pigeons):
                    for right in range(left + 1, pigeons):
                        clauses.append([-variable(left, hole), -variable(right, hole)])

        # Exercise legal but awkward clause bodies without deciding the case:
        # duplicates and tautologies must not perturb the verdict.
        if clauses:
            source = rng.choice(clauses)
            clauses.append(source + [source[0]])
            tautology = rng.randint(1, nvars)
            clauses.append([tautology, -tautology])

        counts[check_case(root, f"case-{case:04d}", nvars, clauses)] += 1

print(f"OK: {sum(counts.values())} deterministic cases, {counts['sat']} SAT, "
      f"{counts['unsat']} UNSAT, all models and certificates checked")
