#!/usr/bin/env python3
"""Check aggregate conflict budgets and portfolio wall-clock deadlines."""
import argparse
from itertools import combinations, product
import os
from pathlib import Path
import re
import subprocess
import tempfile


def check_portfolio_deadlines(binary, directory, env):
    # A short preprocessing pass and a hard search force a timeout while
    # workers are live. A separate watchdog catches a stuck polling loop.
    holes = 11
    pigeons = range(holes + 1)
    rows = [[p * holes + j + 1 for j in range(holes)] for p in pigeons]
    rows += [[-(p * holes + j + 1), -(q * holes + j + 1)]
             for p, q in combinations(pigeons, 2) for j in range(holes)]
    path = directory / "php1211.cnf"
    path.write_text(f"p cnf {len(pigeons) * holes} {len(rows)}\n"
                    + "".join(" ".join(map(str, row)) + " 0\n" for row in rows))
    proof = directory / "answer.wrat"
    jobs = directory / "workers"
    for mode in (["--proof", proof, "--dir", jobs], ["--fast", "--threads", "2"]):
        result = subprocess.run(
            [binary, "portfolio", path, *mode, "--timeout-ms", "50"],
            env=env, text=True, capture_output=True, timeout=5,
        )
        assert result.returncode == 0, (result.stdout, result.stderr)
        assert "s UNKNOWN" in result.stdout and "winner: deadline" in result.stdout, result.stdout
        assert not list(directory.glob("answer.wrat*")) and not list(jobs.iterdir())
    print("PASS: proof and fast portfolio timeouts, worker cleanup")


def check_bva_budget(binary, directory, env):
    # This dense product factors to 160 clauses. The disjoint seven-variable
    # cube then needs search, so an exhausted BVA slice must leave no scout
    # or final-solver allowance.
    rows = list(product(range(1, 81), range(81, 161)))
    rows.extend(product(*[(v, -v) for v in range(161, 168)]))
    path = directory / "bva-budget.cnf"
    path.write_text(f"p cnf 167 {len(rows)}\n"
                    + "".join(" ".join(map(str, row)) + " 0\n" for row in rows))
    result = subprocess.run(
        [binary, path, "--fast", "--conflicts", "1"], env=env,
        text=True, capture_output=True, timeout=10,
    )
    assert "bva solve status=0 conflicts=1 " in result.stderr, result.stderr
    assert result.returncode == 0 and "s UNKNOWN" in result.stdout, result.stdout
    assert "c conflicts: 1," in result.stdout and "cli.scout.search" not in result.stderr
    print("PASS: bounded variable addition charges the aggregate budget")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, required=True)
    args = parser.parse_args()
    # Block every assignment. The bounded searches must remain UNKNOWN;
    # this exercises continuation without relying on a stored SAT witness.
    nv = 8
    cnf = f"p cnf {nv} {1 << nv}\n" + "".join(
        " ".join(str(v if mask & (1 << (v - 1)) else -v)
                 for v in range(1, nv + 1)) + " 0\n"
        for mask in range(1 << nv)
    )
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("WASSAT_", "STUDY_"))}
    env.update(WASSAT_BACKDOOR_TABLES="0", WASSAT_PROFILE="1",
               WASSAT_ARMS="1", WASSAT_PRE_ARMS="0", WASSAT_SLS_FLIPS="0",
               WASSAT_RAW_AT="0", WASSAT_PROBE_CONFLICTS="2", WASSAT_OTFS="0",
               TUNGSTEN_ALLOC_PROFILE="0")
    with tempfile.TemporaryDirectory(prefix="wassat-budget-") as temp:
        check_portfolio_deadlines(args.binary.resolve(), Path(temp), env)
        check_bva_budget(args.binary.resolve(), Path(temp), env)
        path = Path(temp) / "cube.cnf"
        path.write_text(cnf)
        for budget in (1, 2, 10):
            result = subprocess.run(
                [str(args.binary.resolve()), str(path), "--fast",
                 "--conflicts", str(budget)], env=env, text=True,
                capture_output=True, timeout=30,
            )
            assert result.returncode == 0, result.stderr
            assert "s UNKNOWN" in result.stdout, result.stdout
            count = re.search(r"^c conflicts: (\d+)", result.stdout, re.M)
            assert count and int(count[1]) == budget, result.stdout
            scout = re.search(r"cli.scout.search conflicts=(\d+)", result.stderr)
            assert scout and int(scout[1]) == min(budget, 2), result.stderr
    print("PASS: aggregate budgets 1, 2, and 10, including scout continuation")


if __name__ == "__main__":
    main()
