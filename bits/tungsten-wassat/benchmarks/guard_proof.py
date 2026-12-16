#!/usr/bin/env python3
"""Generate or verify a guarded-circuit cover and its projected DRAT proofs."""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from sc2026_proofs import checked, require


def process(cnf, evidence, project, *, solver=None, checker=None):
    with TemporaryDirectory() as tmp:
        directory = Path(tmp) / "projections"
        subprocess.run([project, cnf, directory], check=True)
        cases = (directory / "cases").read_bytes()
        require(cases, "empty cover")
        if solver:
            evidence.mkdir()
            (evidence / "cases").write_bytes(cases)
        else:
            require((evidence / "cases").read_bytes() == cases, "changed cover")
        for i, assumptions in enumerate(cases.splitlines()):
            formula = directory / f"{i}.cnf"
            proof = evidence / f"{i}.drat"
            print("Branch", i, assumptions.decode(), flush=True)
            if solver:
                result = subprocess.run([solver, formula, "--drat", proof])
                require(result.returncode == 20 and proof.stat().st_size, "unrefuted branch")
            else:
                checked([checker, formula, proof], "s VERIFIED", exact=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("write", "replay"))
    parser.add_argument("cnf", type=Path)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--project", default="guard_projection")
    parser.add_argument("--solver", default="wassat")
    parser.add_argument("--checker", default="drat-trim")
    args = parser.parse_args()
    process(args.cnf, args.evidence, args.project,
            solver=args.solver if args.mode == "write" else None, checker=args.checker)
    if args.mode == "replay":
        print("s VERIFIED UNSAT")
