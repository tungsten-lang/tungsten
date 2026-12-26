"""Audit SC2024 measurements. Optionally check the stored model and proof hashes."""

import argparse
import csv
import gzip
import hashlib
import math
import re
from collections import Counter
from pathlib import Path


LEDGER = Path(__file__).resolve().parents[1] / "docs/sc2024-coverage.csv"
# Sorted GBD identities, names, families and main-track vresult values.
CORPUS = "f4bba32c81cd9e7f773974977ee0b49c8a0ede4764366389f1dfaba954cd08da"
EXCLUDED = "6ffbd4ce8d0467fe1be914cba5a293a37b0cf093564fbde316e585df3a2b2668"
LIMITS = {"seq15": 15, "miter30": 30, "seq60": 60}
GENERATORS = {"heavy", "obligation-drat", "independent-drat", "residue-drat", "chain-drat",
              "threshold-drat", "matching-drat", "cover-drat", "bva-drat", "block-drat", "bdd-drat",
              "resource-drat"}
CHECKERS = {"check_extensions", "drat-trim"}
MEASUREMENTS = ("variables", "clauses", "bytes", "input_sha256",
                *(k for run in LIMITS for k in (run, run + "_s")))
EVIDENCE = ("selected", "lane", "evidence", "evidence_sha256", "generator",
            "generation_s", "checker", "replay_s")
FIELDS = ("instanceid", "name", "family", "published", *MEASUREMENTS, "verdict", *EVIDENCE)
SHA256 = re.compile("[0-9a-f]{64}")


def validate(row):
    verdict = row["verdict"]
    if verdict == "excluded":
        if any(row[k] for k in MEASUREMENTS + EVIDENCE):
            raise ValueError("measurement on excluded input")
        return
    if not SHA256.fullmatch(row["input_sha256"]) or min(int(row[k]) for k in MEASUREMENTS[:3]) <= 0:
        raise ValueError("invalid input metadata")
    if row["seq60"] and (row["seq15"] != "timeout" or row["miter30"]):
        raise ValueError("unexpected retry")
    decisions = []
    for run, limit in LIMITS.items():
        result, elapsed = row[run], row[run + "_s"]
        if not result and not elapsed and run != "seq15":
            continue
        seconds = float(elapsed)
        if result == "timeout":
            if not math.isfinite(seconds) or seconds < limit:
                raise ValueError("invalid timeout")
        elif result not in ("sat", "unsat", "unknown") or not 0 < seconds < limit:
            raise ValueError("invalid trial")
        elif result != "unknown":
            decisions.append(run)
    if not decisions:
        if verdict != "open" or any(row[k] for k in EVIDENCE):
            raise ValueError("selection without a decision")
        return
    if row["selected"] not in decisions or any(row[k] != verdict for k in decisions):
        raise ValueError("missing or inconsistent selection")
    if row["published"] not in (verdict, "unknown"):
        raise ValueError("disagreement with published verdict")
    kind = row["evidence"]
    if verdict == "sat":
        if kind != "model" or not SHA256.fullmatch(row["evidence_sha256"]):
            raise ValueError("missing model")
    elif kind == "drat":
        if (not SHA256.fullmatch(row["evidence_sha256"]) or row["generator"] not in GENERATORS
                or row["checker"] not in CHECKERS):
            raise ValueError("incomplete proof record")
        if not 0 < float(row["generation_s"]) < 5000:
            raise ValueError("invalid generation time")
    elif kind == "exhaustive":
        if (row["selected"], row["lane"], row["checker"]) not in {
            ("miter30", "small_miter", "check_miter"),
            ("seq60", "arithmetic_coloring", "verify_vdw+replay_vdw"),
        }:
            raise ValueError("missing independent comparison")
    elif kind != ("published" if row["published"] == verdict else "report only"):
        raise ValueError("unsupported evidence")
    if kind not in ("drat", "model") and row["evidence_sha256"]:
        raise ValueError("unexpected artifact")
    if kind != "drat" and (row["generator"] or row["generation_s"]):
        raise ValueError("unexpected generator")
    if kind in ("drat", "exhaustive"):
        replay = float(row["replay_s"])
        if not math.isfinite(replay) or replay <= 0:
            raise ValueError("invalid replay time")
    elif row["checker"] or row["replay_s"]:
        raise ValueError("unexpected replay")


def audit(path=LEDGER, archives=None):
    with path.open(newline="") as stream:
        reader = csv.DictReader(stream)
        if tuple(reader.fieldnames or ()) != FIELDS:
            raise ValueError("incorrect columns")
        rows = sorted(reader, key=lambda r: r["instanceid"])
    identity = "".join("\t".join(row[k] for k in FIELDS[:4]) + "\n" for row in rows)
    if len(rows) != 400 or hashlib.sha256(identity.encode()).hexdigest() != CORPUS:
        raise ValueError("unexpected corpus or published results")
    excluded = "".join(r["instanceid"] for r in rows if r["verdict"] == "excluded")
    if hashlib.sha256(excluded.encode()).hexdigest() != EXCLUDED:
        raise ValueError("unexpected exclusion set")
    for row in rows:
        validate(row)
        if archives and row["evidence_sha256"]:
            folder, ext = (row["selected"], ".model.gz") if row["verdict"] == "sat" else ("proof", ".drat.gz")
            archive = archives / folder / (row["instanceid"] + ext)
            digest = hashlib.sha256()
            with gzip.open(archive, "rb") as f:
                while part := f.read(1024 * 1024):
                    digest.update(part)
            if digest.hexdigest() != row["evidence_sha256"]:
                raise ValueError(f"artifact mismatch for {archive}")
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archives", type=Path)
    rows = audit(archives=parser.parse_args().archives)
    for key in (*LIMITS, "verdict", "evidence"):
        print(key, dict(Counter(row[key] for row in rows if row[key])))
