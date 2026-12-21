"""Audit SC2025 direct DRAT measurements and optionally hash local proof archives."""

import argparse
import csv
import gzip
import hashlib
import json
import math
from collections import Counter
from pathlib import Path

from sc2025_coverage import BIT, SHA256

DOCS = BIT / "docs"
LEDGER = DOCS / "sc2025-direct-drat.csv"
OUTCOMES = ("generated", "unknown", "timeout", "write_limit", "resource_stop", "error")
EVIDENCE = ("mode", "env", "solver_sha256", "input_sha256", "wall_s", "proof_bytes",
            "proof_sha256", "checker", "checker_sha256", "check_s")
FIELDS = ("instanceid", "name", "status", "attempts", *OUTCOMES, *EVIDENCE)
CHECKERS = {"drat-trim", "dsr-trim", "check_extensions", "check_extensions --blocked",
            "check_extensions --guards", "check_extensions --guards=3", "check_extensions --large"}
MODES = {"drat", "comparisons", "aig", "assertions"} | {
    name + "-drat" for name in (
        "adder", "bdd", "block", "branch", "bva", "cases", "chart", "circuit", "closure", "cover", "fold", "hall",
        "independent", "latin", "matching", "mixed", "mux",
        "mycielski", "naked", "obligation", "order", "overlap", "path", "product", "teacher", "twins",
        "quota", "quotient", "ramsey", "rank", "residue", "resolution", "resource", "rotation", "slot", "sum",
        "synthesis", "tables", "threshold", "trace", "window"
    )
}
ENV = {
    "drat": {"WASSAT_LONG_SEARCH": {"1"}, "WASSAT_DRAT_ARM": {"scout", "light", "heavy"},
             "WASSAT_BVE_MARGIN": {"8"}},
    "closure-drat": {"WASSAT_BVE_MARGIN": {"8"}},
    "comparisons": {"WASSAT_SAVED_POS": {"0"}},
}


def originals():
    with (DOCS / "sc2025-standalone.csv").open(newline="") as f:
        rows = [r for r in csv.DictReader(f) if r["verdict"] == "unsat"]
    names = {r["instanceid"]: r["name"] for r in rows}
    if len(names) != 216 or len(rows) != len(names):
        raise ValueError("standalone ledger must contain 216 distinct UNSAT inputs")
    return names


def check_archive(row, directory):
    size = 0
    digest = hashlib.sha256()
    with gzip.open(directory / (row["instanceid"] + ".drat.gz"), "rb") as f:
        while part := f.read(1024 * 1024):
            digest.update(part)
            size += len(part)
    if size != int(row["proof_bytes"]) or digest.hexdigest() != row["proof_sha256"]:
        raise ValueError(f"proof mismatch for {row['instanceid']}")


def validate(row):
    attempts = int(row["attempts"])
    generated = int(row["generated"])
    counts = [int(row[k]) for k in OUTCOMES]
    if min(counts) < 0 or sum(counts) != attempts:
        raise ValueError("inconsistent attempt counts")
    if row["status"] != "verified":
        status = "unverified" if generated else ("no_proof" if attempts else "not_run")
        if status != row["status"] or any(row[k] for k in EVIDENCE):
            raise ValueError("inconsistent unresolved row")
        return
    if not generated or row["mode"] not in MODES or row["checker"] not in CHECKERS:
        raise ValueError("missing generation or invalid mode or checker")
    settings = json.loads(row["env"])
    allowed = ENV.get(row["mode"], {})
    if not isinstance(settings, dict) or any(
        k not in allowed or v not in allowed[k] for k, v in settings.items()
    ):
        raise ValueError("unexpected solver settings")
    for k in FIELDS:
        if k.endswith("_sha256") and not SHA256.fullmatch(row[k]):
            raise ValueError(f"invalid {k}")
    if not 0 < float(row["wall_s"]) < 5000 or int(row["proof_bytes"]) <= 0:
        raise ValueError("empty proof or generation outside the time limit")
    seconds = float(row["check_s"])
    if not math.isfinite(seconds) or seconds <= 0:
        raise ValueError("invalid checker timing")


def audit(path=LEDGER, proofs=None):
    missing = originals()
    with path.open(newline="") as f:
        reader = csv.DictReader(f)
        if tuple(reader.fieldnames or ()) != FIELDS:
            raise ValueError("unexpected ledger header")
        rows = list(reader)
    for row in rows:
        h = row["instanceid"]
        if None in row or None in row.values() or h not in missing or missing.pop(h) != row["name"]:
            raise ValueError(f"malformed, duplicate or unknown input {h}")
        try:
            validate(row)
        except (ValueError, TypeError) as error:
            raise ValueError(f"{h} {error}") from error
    if missing:
        raise ValueError(f"missing {len(missing)} UNSAT inputs")
    if proofs is not None:
        for row in rows:
            if row["status"] == "verified":
                check_archive(row, proofs)
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ledger", type=Path, default=LEDGER)
    parser.add_argument("--proofs", type=Path, help="directory of <instanceid>.drat.gz files")
    args = parser.parse_args()
    results = audit(args.ledger, args.proofs)
    winners = [r for r in results if r["status"] == "verified"]
    print(dict(Counter(r["status"] for r in results)))
    print(dict(Counter(r["mode"] for r in winners)))
    print("maximum generation seconds", max((float(r["wall_s"]) for r in winners), default=0))
    print("verified proof bytes", sum(int(r["proof_bytes"]) for r in winners))
