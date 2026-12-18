#!/usr/bin/env python3
"""Sequential Wassat with an optional, checked affine comparison.

Invoke with one DIMACS path. The benchmark clocks this whole process,
including recognition, helper startup, verification and any fallback.
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path


def product_candidate(path):
    # A reverse topological conjunction tree is the front end of the
    # supported STP encoding. Check two linked gates and their implications.
    # This is only a cost filter. The comparison must prove the whole input.
    with path.open("rb") as stream:
        rows = iter(stream.read(8192).splitlines())
    previous = None
    try:
        for _ in range(2):
            row = next(line for line in rows if line and line[:1] not in (b"p", b"c"))
            gate, *args, end = map(int, row.split())
            if gate <= 0 or end or not 2 <= len(args) <= 4:
                return False
            if previous is not None and -gate not in previous:
                return False
            expected = {(-gate, -arg, 0) for arg in args}
            if len(expected) != len(args) or any(arg >= -gate for arg in args):
                return False
            for _ in args:
                expected.remove(tuple(map(int, next(rows).split())))
            previous = args
    except (KeyError, ValueError, StopIteration):
        return False
    return True


def compare(path, solver):
    driver = Path(__file__).resolve().with_name("affine_miter") / "run.py"
    with tempfile.TemporaryDirectory() as scratch:
        command = [
            sys.executable, str(driver), str(path.resolve()),
            "--wassat", solver, "--work", str(Path(scratch) / "work"),
            "--circuit", os.environ["AFFINE_CIRCUIT"],
            "--exporter", os.environ["AFFINE_EXPORTER"],
            "--checker", os.environ["AFFINE_CHECKER"],
        ]
        # The driver's bounded proof and coefficient probes have their
        # own contract. Do not pass long-search options to those subqueries.
        env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
        result = subprocess.run(command, env=env, stdout=subprocess.PIPE)
        sys.stderr.buffer.write(result.stdout)
        sys.stderr.flush()
        lines = result.stdout.splitlines()
        return result.returncode == 0 and lines and lines[-1].startswith(b"Affine miter UNSAT in ")


def main():
    path = Path(sys.argv[1])
    solver = os.environ["WASSAT"]
    if os.environ.get("AFFINE_CIRCUIT") and product_candidate(path) and compare(path, solver):
        print("s UNSATISFIABLE")
        print("c lane: affine_miter")
        return 20
    os.execv(solver, [solver, str(path), "--fast", "--sequential"])


if __name__ == "__main__":
    sys.exit(main())
