"""Check a candidate bounded affine contradiction derived from DIMACS."""

import argparse
import os
import subprocess
import sys
import time
from pathlib import Path

import arithmetic
from compare import Graph, digest, prove_local, prove_primary, require
from recover import Recovery, pair


def main():
    start = time.monotonic()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    for flag in ("exporter", "circuit", "wassat", "checker", "work"):
        parser.add_argument("--" + flag, type=Path, required=True)
    args = parser.parse_args()
    paths = {key: p.resolve() for key, p in vars(args).items()}
    paths["work"].mkdir()
    os.chdir(paths["work"])
    for key, path in paths.items():
        if key != "work":
            print(key, digest(path), flush=True)
    subprocess.run([paths["circuit"], paths["input"]], check=True, timeout=180)
    recovery = Recovery()
    candidate = list(recovery.recover(paths["wassat"]))
    ports = recovery.ports
    arithmetic.synthesize("source.smt2", recovery.n, candidate)
    print("Generated", digest("source.smt2"), flush=True)
    del recovery
    subprocess.run(
        [sys.executable, Path(__file__).with_name("arithmetic.py")],
        check=True,
        timeout=120,
    )
    # The exporter must stop after producing its CNF. Do not accept
    # cached DIMACS or a separate result supplied by another solver.
    exported = subprocess.run(
        [paths["exporter"], "source.smt2"],
        check=True,
        timeout=180,
        text=True,
        capture_output=True,
    )
    pair(ports, exported.stderr)
    print("Export", digest("output_0.cnf"), flush=True)
    subprocess.run(
        [paths["circuit"], paths["input"], "output_0.cnf"], check=True, timeout=4500
    )
    before = Graph("before.dag")
    proved = prove_primary(before, paths["checker"])
    after = Graph("after.dag")
    require(before.primary == after.primary)
    del before
    prove_local(after, paths["wassat"], paths["checker"], proved)
    elapsed = time.monotonic() - start
    require(elapsed < 5000, "time limit exceeded")
    print(f"Affine miter UNSAT in {elapsed:.6f} seconds")


if __name__ == "__main__":
    main()
