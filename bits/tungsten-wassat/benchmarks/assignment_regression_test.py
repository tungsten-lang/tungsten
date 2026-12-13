#!/usr/bin/env python3
"""Perturb structured SAT cases and replay answers on the originals."""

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
    "cabp-P-can__445.mtx.rnd-k96": "cyclic_proposal",
    "cabp-V-nos6.mtx.rnd-k274": "cyclic_proposal",
    "cabp-X-can__715.mtx.rnd-k118": "cyclic_proposal",
    "QuasiGroup-4-12_c18": "quasigroup",
    "sgp_7-4-6.shuffled-as.sat05-2671": "social_golfer",
    "size_5_5_5_i116_r12": "tensor_rank",
    "jkkk-one-one-11-38-sat": "union_circuit",
    "qwh.60.1728.shuffled-as.sat03-1659": "triple_cover",
    "ntil-90d-44": "grouped_cover",
    "SC21_Timetable_C_527_E_71_Cl_35_S_35": "course_blocks",
    "as-p31-l12-o9-56": "windmill_order",
    "as-p41-l15-o10-567": "windmill_order",
    "as-p43-l16-o9-567": "windmill_order",
    "as-p51-l19-o8-II-568": "windmill_order",
    "as-p61-l22-o8-II-568": "windmill_order",
    "bp5_CSO.normalised": "layered_triples",
    "as-p75-l27-o6-rot-4568": "windmill_order",
    "as-p87-l30-o6-rot-II-5678-i": "windmill_order",
    "as-p93-l27-o6-rot-rfl-5682-i": "windmill_order",
    "41-119494": "verified sparse-domain model",
    "51-136961": "verified sparse-domain model",
    "56-126575": "verified sparse-domain model",
    "x9-10032.sat": "raw cdcl race",
    "schooltt-5-7-11-2-4-1.4-2.6-0.8-0.9-seed2": "guarded_schedule",
    "schooltt-5-7-12-2-4-1.4-2.6-0.2-0.9-seed2": "guarded_schedule",
    "schooltt-5-7-12-2-4-1.4-2.6-0.8-0.9-seed2": "guarded_schedule",
}

# These encodings number gates, time slices or channels consecutively. Exercise
# clause and literal order independently, keeping that numbering intact.
ORDERED = {
    "001": "word_columns",
    "ACG-20-10p1": "fault_schedule",
    "Circuit_multiplier36": "split_product",
    "toughsat_22bits_0": "split_product",
    "bench_1277.smt2": "word_sum",
    "54-138766": "channel_cover",
    "55-140792": "channel_cover",
    "59-134241": "channel_cover",
    "60-135969": "channel_cover",
}

CASES = {
    **DEFAULT_CASES,
    **ORDERED,
    # Larger exchange walks need an explicit WASSAT_GROUPED_MS budget.
    **{f"ntil-90d-{size}": "grouped_cover" for size in (41, 43, 45, 47, 48)},
    "cabp-X-can__715.mtx.rnd-k102": "cyclic_proposal",
    "cabp-X-can__715.mtx.rnd-k108": "cyclic_proposal",
    "cabp-X-can__715.mtx.rnd-k116": "cyclic_proposal",
    "as-p81-l27-o6-rot-568": "windmill_order",
    "as-p99-l33-o6-rot-rfl-568-i": "windmill_order",
    "as-p111-l36-o3-rot-II-5680-i": "windmill_order",
    "as-p123-l39-o0-rot-II-4680-i": "windmill_order",
    "as-p123-l39-o0-rot-II-4682-i": "windmill_order",
    "as-p141-l39-o0-rot-rfl-680-i": "windmill_order",
    "as-p147-l51-o0-rot-rfl-68-i": "windmill_order",
    "as-p153-l57-o0-rot-rfl-II-68-i": "windmill_order",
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


def reorder(source, dest, seed):
    rng = random.Random(seed)
    with source.open(encoding="ascii") as stream:
        header = next(stream)
        rows = list(stream)
    if len(rows) != int(header.split()[3]):
        raise ValueError(f"Wrong clause count in {source}")
    rng.shuffle(rows)
    with dest.open("w", encoding="ascii") as out:
        out.write(header)
        for row in rows:
            lits = row.split()
            if lits.pop() != "0" or "0" in lits:
                raise ValueError(f"Expected one clause per line in {source}")
            rng.shuffle(lits)
            print(*lits, 0, file=out)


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
            shuffle = lane in ("affine_circuit", "course_blocks", "grouped_cover", "guarded_schedule", "quasigroup",
                               "social_golfer", "tensor_rank", "triple_cover", "union_circuit",
                               "layered_triples", "windmill_order")
            if name in ORDERED:
                reorder(original, path, args.seed)
                mapping = None
            else:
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
                raise RuntimeError(f"{name} failed perturbed CNF replay")
            restored = model if mapping is None else {v: model[mapping[v]] for v in range(1, len(mapping))}
            if not model_satisfies(original, restored):
                raise RuntimeError(f"{name} failed original CNF replay")
            change = "reordered" if mapping is None else "renamed"
            print(f"{name} {change}, checked {lane} in {elapsed:.3f}s", flush=True)
    if failures:
        raise SystemExit("\n".join(failures))


if __name__ == "__main__":
    main()
