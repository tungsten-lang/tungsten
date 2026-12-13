#!/usr/bin/env python3
"""Rename variables on structured SAT cases and replay answers on the originals."""

import argparse
from pathlib import Path
import random
import subprocess
import tempfile
import time

from sc2026 import DEFAULT_DIR, competition_output, lane_of, model_satisfies

# Keep literal order where it describes a matrix column or paired scope.
# Circuit, quasigroup and schedule decoding also allow shuffled literals.
DEFAULT_CASES = {
    "1x1x13_1x3x6_pair_4_2_0_2_0_0": "verified common-net model",
    "1x1x14_1x2x9_pair_2_4_0_3_1_0": "verified common-net model",
    "1x1x14_1x2x9_pair_2_2_0_3_2_1": "verified common-net model",
    "p160_1": "paired_walk",
    "st_540_25_12_12_9.af": "cover_walk",
    "01-integer-programming-20-30-40": "affine_circuit",
    "cabp-V-nos6.mtx.rnd-k274": "cyclic_proposal",
    "cabp-X-can__715.mtx.rnd-k116": "cyclic_proposal",
    "QuasiGroup-4-12_c18": "quasigroup",
    "sgp_7-4-6.shuffled-as.sat05-2671": "social_golfer",
    "size_5_5_5_i116_r12": "tensor_rank",
    "41-119494": "verified sparse-domain model",
    "51-136961": "verified sparse-domain model",
    "56-126575": "verified sparse-domain model",
    "x9-10032.sat": "raw cdcl race",
    "schooltt-5-7-11-2-4-1.4-2.6-0.8-0.9-seed2": "guarded_schedule",
    "schooltt-5-7-12-2-4-1.4-2.6-0.2-0.9-seed2": "guarded_schedule",
    "schooltt-5-7-12-2-4-1.4-2.6-0.8-0.9-seed2": "guarded_schedule",
}

# By default stream just the tightest solved separation for this graph.
CASES = {
    **DEFAULT_CASES,
    "cabp-X-can__715.mtx.rnd-k102": "cyclic_proposal",
    "cabp-X-can__715.mtx.rnd-k108": "cyclic_proposal",
}


def rename(source, dest, seed, shuffle_literals):
    """Stream the one-clause-per-line SC files, including the compact input."""
    rng = random.Random(seed)
    with source.open(encoding="ascii") as stream, dest.open("w", encoding="ascii") as out:
        header = next(stream)
        nv, nc = map(int, header.split()[2:])
        mapping = [0] + rng.sample(range(1, nv + 1), nv)
        out.write(header)
        count = 0
        for line in stream:
            row = list(map(int, line.split()))
            if row.pop() != 0 or 0 in row:
                raise ValueError(f"Expected one clause per line in {source}")
            if shuffle_literals:
                rng.shuffle(row)
            out.write(" ".join(str(mapping[x] if x > 0 else -mapping[-x]) for x in row) + " 0\n")
            count += 1
        if count != nc:
            raise ValueError(f"Wrong clause count in {source}")
    return mapping


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dir", type=Path, default=DEFAULT_DIR)
    parser.add_argument("--solver", type=Path, default=Path(__file__).resolve().parents[1] / "bin/wassat")
    parser.add_argument("--seed", type=int, default=19)
    parser.add_argument("--timeout", type=float, default=10)
    parser.add_argument("--cases", choices=CASES, nargs="+", default=list(DEFAULT_CASES))
    args = parser.parse_args()
    failures = []
    with tempfile.TemporaryDirectory() as scratch:
        path = Path(scratch) / "renamed.cnf"
        for name in args.cases:
            original, = args.dir.glob(f"{name}--*.cnf")
            lane = CASES[name]
            shuffle = lane in ("affine_circuit", "guarded_schedule", "quasigroup", "social_golfer", "tensor_rank")
            mapping = rename(original, path, args.seed, shuffle)
            start = time.perf_counter()
            try:
                p = subprocess.run([args.solver, path, "--fast"], text=True,
                                   capture_output=True, timeout=args.timeout)
            except subprocess.TimeoutExpired:
                failures.append(f"{name} timed out")
                continue
            elapsed = time.perf_counter() - start
            status, model, error = competition_output(p.stdout)
            actual = lane_of(p.stdout)
            if error or p.returncode != 10 or status != "sat" or lane not in actual:
                failures.append(f"{name} failed ({p.returncode}, {status}, {actual}, {error})")
                continue
            if not model_satisfies(path, model):
                raise RuntimeError(f"{name} failed renamed CNF replay")
            restored = {v: model[mapping[v]] for v in range(1, len(mapping))}
            if not model_satisfies(original, restored):
                raise RuntimeError(f"{name} failed original CNF replay")
            print(f"{name} renamed, checked {lane} in {elapsed:.3f}s", flush=True)
    if failures:
        raise SystemExit("\n".join(failures))


if __name__ == "__main__":
    main()
