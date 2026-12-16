#!/usr/bin/env python3
"""Audit timed SC2026 trials and replay the evidence against the original CNFs."""

import argparse
from collections import Counter
import csv
from decimal import Decimal
import json
from pathlib import Path
import re
import sys

import sc2026
from sc2026_proofs import DOCS, HERE, checked, inventory, replay, require, sha256, structural_proof
import counting_proof

FIELDS = ("instanceid verdict generator checker solve_s proof_s total_s check_s "
          "cnf_sha256 files bytes evidence_sha256").split()
DRAT = {"drat", "cadical", "pair-drat", "split-0", "split-1", "split-2", "split-3"}
TREE = {"hitting", "domain", "threshold"}
SINGLE = {"model", "veripb", "native-circuit", "drat"}


def checkers(kind):
    if kind in DRAT:
        return {"drat-trim", "dsr-trim"}
    if kind == "model":
        return {"model"}
    if kind == "native-circuit":
        return {"check_circuit"}
    if kind in {"veripb", "veripb-pigeonhole"} or (
            kind.startswith("veripb-") and kind[7:] in counting_proof.FAMILIES):
        return {"veripb"}
    if (kind in TREE or kind in structural_proof.FAMILIES or
            kind in {"balance", "sorting", "schedule", "guard", "tuples"} or
            re.fullmatch(r"interval-[34]-[1-9]\d*-[1-9]\d*", kind)):
        return {"replay"}
    raise ValueError(f"unknown generator {kind}")


def number(value):
    require(re.fullmatch(r"\d+(?:\.\d{1,9})?", value), "invalid duration")
    return Decimal(value)


def audit(rows, reference):
    """Account for the search once, including any separate certificate build."""
    found = set()
    scores = Counter()
    for r in rows:
        key, verdict = r["instanceid"], r["verdict"]
        require(key in reference and key not in found and re.fullmatch("[0-9a-f]{32}", key),
                f"unknown or repeated ID {key}")
        found.add(key)
        require(reference[key] == verdict and verdict in ("sat", "unsat"), f"changed verdict {key}")
        solve, proof, total, check = map(number, (r["solve_s"], r["proof_s"], r["total_s"], r["check_s"]))
        require(solve+proof == total and total > 0, f"incorrect total {key}")
        require(re.fullmatch("[0-9a-f]{64}", r["cnf_sha256"]), f"invalid CNF hash {key}")
        if r["checker"] == "missing":
            require(not r["evidence_sha256"] and not check and r["files"] == r["bytes"] == "0",
                    f"invalid missing evidence row {key}")
            scores["missing"] += 1
            continue
        require(check > 0 and int(r["files"]) > 0 and int(r["bytes"]) > 0 and
                re.fullmatch("[0-9a-f]{64}", r["evidence_sha256"]), f"invalid evidence {key}")
        require((verdict == "sat") == (r["generator"] == "model") == (r["checker"] == "model"),
                f"mismatched evidence type {key}")
        require(r["checker"] in checkers(r["generator"]), f"incorrect checker {key}")
        require(solve > 0 and (proof == 0) == (r["generator"] in SINGLE),
                f"missing or unexpected separate timer {key}")
        scores[verdict if total <= 5000 else "over"] += 1
    require(found == set(reference), "missing input IDs")
    return scores


def verify(row, cnf, directory, args):
    kind = row["generator"]
    checker = row["checker"]
    artifact = directory / "proof"
    if kind == "model":
        verdict, assignment, error = sc2026.competition_output((directory / "output").read_text())
        require(error is None and verdict == "sat" and sc2026.model_satisfies(cnf, assignment),
                "invalid SAT model")
    elif kind in DRAT:
        if checker == "dsr-trim":
            checked([args.dsr_trim, cnf, artifact], "s VERIFIED UNSAT", exact=True)
        else:
            require(checker == "drat-trim", "incorrect DRAT checker")
            checked([args.drat_trim, cnf, artifact], "s VERIFIED", exact=True)
    elif kind == "veripb":
        checked([args.veripb, "--cnf", cnf, artifact], "s VERIFIED UNSATISFIABLE", exact=True)
    elif kind == "native-circuit":
        checked([sys.executable, "-B", HERE.parent / "competition/check_circuit.py", "--native", cnf, artifact],
                "s VERIFIED UNSAT")
    elif kind == "guard":
        from guard_proof import process
        process(cnf, directory, args.tools / "guard_projection", checker=args.drat_trim)
    elif kind in TREE:
        tool = args.tools / f"{kind}_tree"
        cmd = [tool, "replay", cnf, artifact]
        if kind == "threshold":
            cmd = [sys.executable, "-B", HERE / "threshold_proof.py", "replay", cnf, artifact, tool]
        checked(cmd, "s VERIFIED UNSAT")
    elif kind.startswith("interval-"):
        _, red, blue, n = kind.split("-")
        require(red in ("3", "4") and blue.isdecimal() and n.isdecimal(), "bad interval parameters")
        checked([args.tools / "replay_vdw", cnf, n, blue, str(args.jobs), directory, red], "s VERIFIED UNSAT")
    else:
        replay(kind, cnf, directory, args)


def measurements(manifest):
    """Check the complete trial table even when replaying a subset."""
    with (DOCS / "sc2026-no-hints.csv").open() as stream:
        inputs = list(csv.DictReader(line for line in stream if not line.startswith("#")))
        reference = {r["instanceid"]: r["vresult"] for r in inputs}
    require(len(inputs) == len(reference) == 400, "expected 400 distinct reference IDs")
    with manifest.open() as stream:
        reader = csv.DictReader(line for line in stream if not line.startswith("#"))
        require(reader.fieldnames == FIELDS, "unexpected manifest columns")
        rows = list(reader)
    return rows, audit(rows, reference)


def run(args):
    rows, scores = measurements(args.manifest)
    if args.only:
        rows = [r for r in rows if r["instanceid"] in args.only]
        require(len(args.only) == len(rows), "unknown or repeated filter")
    index = json.loads((args.corpus / "index.json").read_text())
    paths = {entry["hash"]: args.corpus / f"{stem}.cnf" for stem, entry in index.items()}
    matched = 0
    for r in rows:
        key = r["instanceid"]
        cnf = paths[key]
        require(sha256(cnf) == r["cnf_sha256"], f"changed CNF {key}")
        if r["checker"] == "missing":
            print("Missing", key)
            continue
        directory = args.evidence / key
        require(inventory(directory) == (r["files"], r["bytes"], r["evidence_sha256"]),
                f"changed evidence {key}")
        if not args.hashes_only:
            require(sc2026.dimacs_integrity(cnf, key) is None, f"bad input {key}")
            verify(r, cnf, directory, args)
        matched += 1
        print("Matched" if args.hashes_only else "Verified", key, r["generator"], flush=True)
    print(f"{matched} evidence bundles {'matched' if args.hashes_only else 'replayed'}")
    print(f"Manifest within 5000s: {scores['sat']} SAT + {scores['unsat']} UNSAT, "
          f"{scores['over']} over, {scores['missing']} missing")
    return matched == len(rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("corpus", type=Path)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--manifest", type=Path, default=DOCS / "sc2026-certified.csv")
    parser.add_argument("--only", action="append", help="full GBD identifier (repeatable)")
    parser.add_argument("--hashes-only", action="store_true", help="skip DIMACS and certificate replay")
    parser.add_argument("--tools", type=Path, default=Path("."), help="directory of compiled tree and interval checkers")
    parser.add_argument("--veripb", default="veripb")
    parser.add_argument("--dsr-trim", default="dsr-trim")
    parser.add_argument("--drat-trim", default="drat-trim")
    parser.add_argument("--jobs", type=int, default=2, choices=range(1, 65), metavar="N")
    parser.set_defaults(dsr_tools=None)
    sys.exit(0 if run(parser.parse_args()) else 1)
