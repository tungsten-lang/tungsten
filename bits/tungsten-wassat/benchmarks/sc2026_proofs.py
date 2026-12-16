#!/usr/bin/env python3
"""Replay fresh evidence for exactly the unverified UNSAT rows of the DIMACS-only run."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import csv
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

import sc2026
import structural_proof
import verify_sorting_bound as sorting

HERE = Path(__file__).resolve().parent
DOCS = HERE.parent / "docs"
FIELDS = "instanceid kind cnf_sha256 files bytes proof_sha256".split()


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def inventory(directory):
    """Bind relative names, lengths, and individual file hashes in sorted order."""
    require(directory.is_dir() and not directory.is_symlink(), f"missing proof: {directory}")
    count = size = 0
    digest = hashlib.sha256()
    for file in sorted(directory.rglob("*")):
        require(not file.is_symlink(), f"unexpected link: {file}")
        if file.is_dir():
            continue
        require(file.is_file() and file.stat().st_size, f"invalid artifact: {file}")
        length = file.stat().st_size
        count += 1
        size += length
        entry = [file.relative_to(directory).as_posix(), length, sha256(file)]
        digest.update((json.dumps(entry, separators=(",", ":")) + "\n").encode("ascii"))
    require(count, f"empty proof: {directory}")
    return str(count), str(size), digest.hexdigest()


def cohort(results, manifest):
    with results.open() as stream:
        runs = list(csv.DictReader(line for line in stream if not line.startswith("#")))
    ids = {r["instanceid"] for r in runs}
    require(len(ids) == len(runs) == 400 and all(re.fullmatch("[0-9a-f]{32}", i) for i in ids),
            "expected 400 distinct run IDs")
    pending = {r["instanceid"] for r in runs if r["status"] == "unsat-unverified"}
    with manifest.open() as stream:
        reader = csv.DictReader(stream)
        require(reader.fieldnames == FIELDS, "invalid proof manifest columns")
        rows = list(reader)
    require(len(pending) == len(rows) == 30 and pending == {r["instanceid"] for r in rows},
            "proof manifest must cover the exact 30 unverified IDs once")
    return rows


def checked(command, marker, *, exact=False):
    result = subprocess.run(command, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    require(result.returncode == 0 and any(line == marker or (not exact and line.startswith(marker + " "))
                                           for line in result.stdout.splitlines()),
            f"{command[0]} rejected proof ({result.returncode}): {result.stdout[-800:]}")


def check_sort(cnf, evidence, args):
    layers, labels, width, offset, tests, cases = sorting.partition(evidence / "partition.txt")
    sorting.check_projection(cnf, layers, labels, width, offset, tests)
    sorting.check_cover(width, tests, cases)

    def suffix(i):
        with TemporaryDirectory() as tmp:
            formula = Path(tmp) / "suffix.cnf"
            formula.write_text(sorting.suffix_cnf(cases[i], width, len(layers) - 1))
            checked([args.drat_trim, formula, evidence / f"case-{i}.drat"], "s VERIFIED", exact=True)

    with ThreadPoolExecutor(args.jobs) as workers:
        for i, _ in enumerate(workers.map(suffix, range(len(cases))), 1):
            print(f"Verified suffix {i}/{len(cases)}", flush=True)


def replay(kind, cnf, evidence, args):
    python = [sys.executable, "-B"]
    if kind.startswith("veripb-"):
        checked([args.veripb, "--cnf", cnf, evidence / "proof.pbp"], "s VERIFIED UNSATISFIABLE", exact=True)
        if kind == "veripb-pigeonhole" and args.dsr_tools:
            with TemporaryDirectory() as tmp:
                lsr = Path(tmp) / "core.lsr"
                checked([args.dsr_tools / "dsr-trim", cnf, evidence / "proof.drat", lsr],
                        "s VERIFIED UNSAT", exact=True)
                checked([args.dsr_tools / "lsr-check", cnf, lsr], "s VERIFIED UNSAT", exact=True)
    elif kind == "balance":
        checked([*python, HERE / "verify_product_balance.py", cnf, evidence / "proof.cert"],
                "Verified UNSAT with")
    elif kind == "circuit":
        checked([*python, HERE.parent / "competition/check_circuit.py", cnf, evidence / "proof.cert"],
                "s VERIFIED UNSAT")
    elif kind == "schedule":
        checked([*python, HERE / "j3037/verified58/regenerate.py", cnf, evidence],
                "VERIFIED UNSAT at horizon 58")
    elif kind == "tuples":
        checked([*python, HERE / "tuple_proof.py", "replay", cnf, evidence / "proof.tree"],
                "VERIFIED UNSAT, splits")
    elif kind == "interval":
        checked([args.vdw_replay, cnf, "147", "8", str(args.jobs), evidence], "s VERIFIED UNSAT")
    elif kind == "sorting":
        check_sort(cnf, evidence, args)
    elif kind in structural_proof.FAMILIES:
        checked([*python, HERE / "structural_proof.py", "replay", kind, cnf, evidence / "proof.json"],
                "VERIFIED UNSAT")
    else:
        raise ValueError(f"unsupported proof kind {kind}")


def run(args):
    rows = cohort(args.results, args.manifest)
    index = json.loads((args.corpus / "index.json").read_text())
    paths = {entry["hash"]: args.corpus / f"{stem}.cnf" for stem, entry in index.items()}
    if args.only:
        rows = [row for row in rows if row["instanceid"] in args.only]
        require(len(rows) == len(args.only), "unknown or repeated ID")
    for row in rows:
        key, kind = row["instanceid"], row["kind"]
        cnf = paths[key]
        proof = args.bundle / key
        require(sha256(cnf) == row["cnf_sha256"], f"changed CNF for {key}")
        require(inventory(proof) == (row["files"], row["bytes"], row["proof_sha256"]),
                f"changed evidence for {key}")
        if not args.hashes_only:
            error = sc2026.dimacs_integrity(cnf, key)
            require(error is None, f"{key}: {error}")
            replay(kind, cnf, proof, args)
        print("Matched" if args.hashes_only else "Verified", key, kind, flush=True)
    print(f"{len(rows)} proof bundles matched" if args.hashes_only else f"{len(rows)} UNSAT proofs replayed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", type=Path, help="SC2026 main directory with index.json")
    parser.add_argument("bundle", type=Path, help="artifact directories named by full GBD ID")
    parser.add_argument("--results", type=Path, default=DOCS / "sc2026-no-hints.csv")
    parser.add_argument("--manifest", type=Path, default=DOCS / "sc2026-proofs.csv")
    parser.add_argument("--only", action="append", help="replay just this full GBD ID (repeatable)")
    parser.add_argument("--hashes-only", action="store_true", help="check identity without checking proofs")
    parser.add_argument("--drat-trim", default="drat-trim")
    parser.add_argument("--dsr-tools", type=Path, help="also verify four DRAT proofs using dsr-trim and lsr-check")
    parser.add_argument("--veripb", default="veripb")
    parser.add_argument("--vdw-replay", default="replay_vdw")
    parser.add_argument("--jobs", type=int, default=4, choices=range(1, 65), metavar="N")
    run(parser.parse_args())
