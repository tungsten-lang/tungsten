"""Check SC2025 ledgers and emit one sequential selection per input.

Reads recorded measurements. Models and certificates are replayed separately.
"""

import argparse
import csv
import json
import re
import sys
from collections import Counter
from pathlib import Path

BIT = Path(__file__).resolve().parents[1]
ARCHIVE = BIT.parents[1] / "archives" / "sat-results"
PASSES = ("coverage", "long", "third", "fourth", "fifth", "sixth")
FIELDS = (
    "instanceid",
    "name",
    "verdict",
    "stage",
    "run",
    "wall_s",
    "evidence",
    "evidence_sha256",
)
RETRY_LIMITS = {
    "seq15": 15,
    "serial7": 60,
    "serial7-long": 450,
    "serial7-overlap": 550,
    "serial7-walk": 360,
    "serial7-wide": 360,
}
SHA256 = re.compile("[0-9a-f]{64}")
NO_FILE = {
    "published",
    "report only",
    "clique check",
    "Ramsey theorem",
    "independent set",
    "gate projection",
}


def ledger(docs, stage, expected):
    pending = set(expected)
    with (docs / f"sc2025-{stage}.csv").open(newline="") as source:
        for row in csv.DictReader(source):
            key = row["instanceid"]
            if key not in pending:
                raise ValueError(f"{stage} has an unexpected or duplicate ID {key}")
            pending.remove(key)
            yield key, row
    if pending:
        raise ValueError(f"{stage} is missing {sorted(pending)}")


def selection(stage, row, published):
    name, verdict, run = row["name"], row["verdict"], row["selected"]
    evidence, digest = row["evidence"], row["evidence_sha256"]
    if verdict == "open":
        if run or row.get("wall_s") or digest or evidence != "open":
            raise ValueError(f"Open input has a selection in {stage} for {name}")
        return None
    if stage == "coverage":
        elapsed = row[run + "_s"]
        matches = row[run] == verdict
    elif stage == "sequential":
        elapsed = row["wall_s"]
        matches = float(elapsed) <= RETRY_LIMITS.get(run, 0)
    else:
        elapsed = row["wall_s"]
        matches = run != "wall_s" and float(row[run]) == float(elapsed)
    if not matches or not 0 < float(elapsed) < 5000:
        raise ValueError(f"Invalid selection in {stage} for {name}")
    if (verdict == "sat") != (evidence == "model") or evidence in ("", "open"):
        raise ValueError(f"Inconsistent evidence for {name}")
    if evidence == "published" and published != verdict:
        raise ValueError(f"No published verdict for {name}")
    if (digest or evidence not in NO_FILE) and not SHA256.fullmatch(digest):
        raise ValueError(f"Invalid evidence hash for {name}")
    return {
        "verdict": verdict,
        "stage": stage,
        "run": run,
        "wall_s": elapsed,
        "evidence": evidence,
        "evidence_sha256": digest,
    }


def collect(docs=BIT / "docs", archive=ARCHIVE):
    with (archive / "verdicts.csv").open(newline="") as source:
        track = {
            r["instance_id"]: r
            for r in csv.DictReader(source)
            if r["competition_year"] == "2025"
        }
    index = json.loads((archive / "satbench-2025-all/index.json").read_text())
    published = {v["hash"]: v["verdict"] for v in index.values()}
    if len(track) != 400 or len(index) != 400 or set(track) != set(published):
        raise ValueError("SC2025 archive ID mismatch")

    solved, parallel = {}, {}
    for stage in PASSES:
        for key, row in ledger(docs, stage, track.keys() - solved.keys()):
            prior = track[key]
            if row["name"] != prior["instance"] or row["published"] != published[key]:
                raise ValueError(f"Archive metadata mismatch for {key}")
            result = selection(stage, row, published[key])
            if not result:
                continue
            verdict = result["verdict"]
            known = (published[key], prior["verdict"].lower())
            if verdict not in ("sat", "unsat") or any(
                v not in ("unknown", verdict) for v in known
            ):
                raise ValueError(f"Conflicting decision for {key}")
            solved[key] = result
            if stage == "coverage" and result["run"] in ("fast2", "overlap120"):
                parallel[key] = row

    # Replace the early parallel timings without counting a second decision.
    for key, row in ledger(docs, "sequential", parallel):
        previous = parallel[key]
        if row["name"] != previous["name"] or row["verdict"] != previous["verdict"]:
            raise ValueError(f"Sequential result disagrees for {key}")
        if previous["seq15"] == row["verdict"]:
            if row["selected"] != "seq15" or float(row["wall_s"]) != float(
                previous["seq15_s"]
            ):
                raise ValueError(f"Incorrect sequential timing for {key}")
        elif row["selected"] == "seq15":
            raise ValueError(f"Missing sequential retry for {key}")
        solved[key] = selection("sequential", row, published[key])

    # A separate proof improves the evidence without changing the timed run.
    covers = {r["hash"] for r in index.values() if r["family"] == "set-covering"}
    for key, row in ledger(docs, "cover-proofs", covers):
        if (
            row["name"] != track[key]["instance"]
            or solved.get(key, {}).get("verdict") != "unsat"
        ):
            raise ValueError(f"Unexpected cover proof for {key}")
        build = float(row["generation_s"])
        replay = float(row["replay_s"])
        if not (0 < build < 5000 and 0 < replay < float("inf")):
            raise ValueError(f"Invalid proof timing for {key}")
        if int(row["proof_bytes"]) <= 0 or not all(
            SHA256.fullmatch(row[f]) for f in ("proof_sha256", "input_sha256")
        ):
            raise ValueError(f"Invalid proof record for {key}")
        solved[key].update(evidence="Wassat drat", evidence_sha256=row["proof_sha256"])

    return [
        {
            "instanceid": key,
            "name": track[key]["instance"],
            **solved.get(key, {"verdict": "open"}),
        }
        for key in sorted(track)
    ]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--csv", action="store_true", help="write the combined ledger to stdout"
    )
    args = parser.parse_args()
    rows = collect()
    if args.csv:
        writer = csv.DictWriter(sys.stdout, fieldnames=FIELDS, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
        return
    counts = Counter(r["verdict"] for r in rows)
    print(
        f"{counts['sat'] + counts['unsat']}/{len(rows)} decisions, "
        f"{counts['sat']} SAT, {counts['unsat']} UNSAT, {counts['open']} open"
    )
    slowest = max(rows, key=lambda r: float(r.get("wall_s", 0)))
    print(f"Longest decision {slowest['wall_s']} s on {slowest['name']}")
    for row in rows:
        if row["verdict"] == "open":
            print("Open", row["instanceid"], row["name"])


if __name__ == "__main__":
    main()
