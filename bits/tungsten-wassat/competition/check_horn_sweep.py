#!/usr/bin/env python3
"""Verify Wassat's activation exclusions using the independent check_extensions binary."""

import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile


def condition(source, target, log):
    with log.open("rb") as events:
        claims = [line.split()[2:] for line in events if line.startswith(b"c blocked ")]
    if len(claims) != 1 or len(claims[0]) < 2 or claims[0][-1] != b"0":
        raise ValueError("expected one nonempty, zero-terminated list of blocked gates")
    gates = list(map(int, claims[0][:-1]))
    with source.open("rb") as cnf, target.open("wb") as output:
        header = next(line for line in cnf if line.strip() and not line.lstrip().startswith(b"c"))
        p, kind, nv, nc = header.split()
        if (p, kind) != (b"p", b"cnf") or int(nc) < 0:
            raise ValueError("invalid DIMACS header")
        if len(set(gates)) != len(gates) or not 1 <= min(gates) <= max(gates) <= int(nv):
            raise ValueError("invalid or repeated gate")
        output.write(f"p cnf {int(nv)} {int(nc)+1}\n".encode())
        shutil.copyfileobj(cnf, output, 1 << 20)
        output.write(("\n" + " ".join(map(str, gates)) + " 0\n").encode())
    return len(gates)


def additions(prefix, target):
    # Keep deleted clauses. This preserves RUP conflicts. The checker
    # also validates any fresh definitions against the retained clauses.
    # The extra disjunction should now conflict by unit propagation.
    with prefix.open("rb") as src, target.open("wb") as dst:
        for line in src:
            if line.startswith(b"d "):
                continue
            if not line.endswith(b" 0\n") or line.startswith(b"c"):
                raise ValueError("expected a sequence of nonempty ASCII additions")
            dst.write(line)
        dst.write(b"0\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sharing", action="store_true",
                        help="allow the checker's fresh-variable RAT steps for prefix mode")
    for name in ("checker", "formula", "log", "prefix"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        formula = Path(tmp) / "conditioned.cnf"
        proof = Path(tmp) / "conditioned.drat"
        count = condition(args.formula, formula, args.log)
        additions(args.prefix, proof)
        result = subprocess.run([args.checker.resolve(), formula, proof], check=True, stdout=subprocess.PIPE)
        if not result.stdout.startswith(b"s VERIFIED UNSAT ("):
            raise ValueError("expected a refutation under the additional clause")
        if not args.sharing and not result.stdout.rstrip().endswith(b", 0 RAT)"):
            raise ValueError("unexpected RAT steps in a sweep proof")
    print(f"verified exclusion of {count} gates under the original formula")


if __name__ == "__main__":
    main()
