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
EXTENSIONS = {
    "bin-drat", "cyclic-drat", "design-drat", "even-drat", "guard-drat", "rank-drat", "reach-drat",
    "roster-drat", "naked-drat", "latin-drat", "regular-drat",
    "branch-drat", "chain-drat", "cover-drat", "crossing-drat", "order-drat",
    "paired-drat", "quotient-drat", "rectangle-drat", "residue-drat", "resource-drat",
    "rotation-drat", "syndrome-drat", "timetable-drat", "transition-drat", "treewidth-drat", "tuple-drat",
}
PROJECTED = {"assertions", "comparisons", "aig", "byte-drat"} | EXTENSIONS
NATIVE_CPP = {"naked", "demands", "latin", "relations", "project"}
NATIVE_PY = {"regular", "roster"}
DRAT = {"drat", "cadical", "pair-drat", "split-0", "split-1", "split-2", "split-3"} | PROJECTED
TREE = {"hitting", "domain", "threshold"}
SINGLE = {"model", "veripb", "native-circuit", "drat"} | PROJECTED | NATIVE_CPP | NATIVE_PY


def checkers(kind):
    if kind == "aig":
        return {"check_aig", "drat-trim"}
    if kind == "branch-drat":
        return {"check_prefix", "check_extensions", "drat-trim", "dsr-trim"}
    if kind in EXTENSIONS or kind == "drat":
        return {"check_extensions", "drat-trim", "dsr-trim"}
    if kind in DRAT:
        return {"drat-trim", "dsr-trim"}
    if kind == "model":
        return {"model"}
    if kind == "native-circuit":
        return {"check_circuit"}
    if kind in NATIVE_CPP or kind in NATIVE_PY:
        return {"check_" + kind}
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
    elif kind == "aig" and checker == "check_aig":
        checked([args.tools / "check_aig", cnf, artifact], "s VERIFIED UNSAT")
    elif kind == "branch-drat" and checker == "check_prefix":
        checked([args.tools / "check_extensions", cnf, artifact, "--prefix"], "s VERIFIED UNSAT")
    elif (kind in EXTENSIONS or kind == "drat") and checker == "check_extensions":
        checked([args.tools / checker, cnf, artifact], "s VERIFIED UNSAT")
    elif kind in DRAT:
        if checker == "dsr-trim":
            checked([args.dsr_trim, cnf, artifact], "s VERIFIED UNSAT", exact=True)
        else:
            require(checker == "drat-trim", "incorrect DRAT checker")
            # The byte proof is pure RUP. Check every addition in order
            # without the much larger backward core search.
            options = ["-U", "-f", "-u"] if kind == "byte-drat" else []
            checked([args.drat_trim, cnf, artifact, *options], "s VERIFIED", exact=True)
    elif kind == "veripb":
        checked([args.veripb, "--cnf", cnf, artifact], "s VERIFIED UNSATISFIABLE", exact=True)
    elif kind == "native-circuit":
        checked([sys.executable, "-B", HERE.parent / "competition/check_circuit.py", "--native", cnf, artifact],
                "s VERIFIED UNSAT")
    elif kind in NATIVE_CPP:
        checked([args.tools / ("check_" + kind), cnf, artifact], "s VERIFIED UNSAT")
    elif kind in NATIVE_PY:
        checked([sys.executable, "-B", HERE.parent / f"competition/check_{kind}.py", cnf, artifact],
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


def read_trials(manifest):
    with manifest.open() as stream:
        reader = csv.DictReader(line for line in stream if not line.startswith("#"))
        require(reader.fieldnames == FIELDS, "unexpected manifest columns")
        return list(reader)


def replace_auxiliary(rows, replacements):
    """Replace exactly the historical auxiliary solver rows, preserving input bindings."""
    expected = {r["instanceid"]: r for r in rows if r["generator"] == "cadical"}
    new = {r["instanceid"]: r for r in replacements}
    require(expected.keys() == new.keys() and len(new) == len(replacements), "wrong replacement IDs")
    for key, r in new.items():
        old = expected[key]
        require(r["cnf_sha256"] == old["cnf_sha256"] and r["verdict"] == old["verdict"] == "unsat",
                f"changed replacement input {key}")
        require(r["generator"] in SINGLE and r["checker"] != "missing" and
                r["evidence_sha256"] != old["evidence_sha256"], f"missing fresh Wassat proof {key}")
    return [new.get(r["instanceid"], r) for r in rows]


def replace_helpers(rows, replacements):
    """Replace a subset of the separate proof runs with direct Wassat DRAT."""
    eligible = {r["instanceid"]: r for r in rows
                if r["generator"] not in SINGLE and r["generator"] != "cadical"}
    new = {}
    for r in replacements:
        key = r["instanceid"]
        require(key in eligible and key not in new, f"wrong direct proof ID {key}")
        old = eligible[key]
        require(r["cnf_sha256"] == old["cnf_sha256"] and r["verdict"] == old["verdict"] == "unsat",
                f"changed direct proof input {key}")
        require(r["generator"] in DRAT & SINGLE and r["checker"] in checkers(r["generator"]) and
                r["files"] == "1" and r["evidence_sha256"] != old["evidence_sha256"],
                f"missing fresh direct DRAT proof {key}")
        new[key] = r
    return [new.get(r["instanceid"], r) for r in rows]


def measurements(manifest, replacements=None, direct_drat=None):
    """Check the complete trial table even when replaying a subset."""
    with (DOCS / "sc2026-no-hints.csv").open() as stream:
        inputs = list(csv.DictReader(line for line in stream if not line.startswith("#")))
        reference = {r["instanceid"]: r["vresult"] for r in inputs}
    require(len(inputs) == len(reference) == 400, "expected 400 distinct reference IDs")
    rows = read_trials(manifest)
    if replacements is not None:
        audit(rows, reference)
        rows = replace_auxiliary(rows, read_trials(replacements))
    if direct_drat is not None:
        audit(rows, reference)
        rows = replace_helpers(rows, read_trials(direct_drat))
    return rows, audit(rows, reference)


def run(args):
    rows, scores = measurements(args.manifest, args.replacements, args.direct_drat)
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
    parser.add_argument("--replacements", type=Path, help="replace the auxiliary solver rows with Wassat trials")
    parser.add_argument("--direct-drat", type=Path, help="replace separate proof runs with direct Wassat DRAT")
    parser.add_argument("--only", action="append", help="full GBD identifier (repeatable)")
    parser.add_argument("--hashes-only", action="store_true", help="skip DIMACS and certificate replay")
    parser.add_argument("--tools", type=Path, default=Path("."), help="directory of compiled tree and interval checkers")
    parser.add_argument("--veripb", default="veripb")
    parser.add_argument("--dsr-trim", default="dsr-trim")
    parser.add_argument("--drat-trim", default="drat-trim")
    parser.add_argument("--jobs", type=int, default=2, choices=range(1, 65), metavar="N")
    parser.set_defaults(dsr_tools=None)
    sys.exit(0 if run(parser.parse_args()) else 1)
