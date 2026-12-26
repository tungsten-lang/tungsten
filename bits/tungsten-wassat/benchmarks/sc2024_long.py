"""Reconcile timed trials with the 21 inputs left open after the SC2024 follow-up."""

import argparse
import csv
import gzip
import hashlib
import json
import math
from collections import Counter
from pathlib import Path

from sc2024_coverage import SHA256, audit as baseline
from sc2024_followup import LEDGER as PREVIOUS, audit as followup

LEDGER = PREVIOUS.with_name("sc2024-long.csv")
FIELDS = ("instanceid", "name", "input_sha256", "trial", "solver_sha256", "limit_s", "seconds",
          "result", "lane", "evidence", "evidence_sha256", "checker", "checker_sha256", "replay_s",
          "generator", "generation_s", "proof_solver_sha256")

# Each trial records the cutoff, the release binary and any changes to
# the environment in sc2025-standalone.json. Times are wall seconds.
BUILDS = {
    "box24": "77028e36d29338e03dc5839b5703fa5092ff152e4b2a6de4eb28f7d44bc6b083",
    "case24": "36c06d4b094ed4672e6bd6d0465a7407f9a2205219080e68493fccb719d1ac04",
    "choices24": "66c0eeaedc7745ff7d8ef917536c844ed9fa743a38754cd36556e9fb25f5b9c3",
    "closed24": "43aeac8efedeac2a8007368c0096a739328e2efaab20d2cb97f0c2081413a731",
    "dates24": "2ed2d9d6a55ffe89ee9d1614ca710c706b2dc26cb0c6d6ccf5f12c552bc00e73",
    "edge24": "a3e3eb8981ef0d766491fa7fb245d3bda3a93515571fa4fc25535984e2b0f7d8",
    "event24": "ca14f5f2afb6fab39972ebedfe2d707fab62998d7b6ed56a3bb3c29b2a4011f0",
    "flex24": "4e73ecff43ba664f7b6b6b1ac3514936bec35720baeee5948ccade4474d4d137",
    "lut24": "f024581d989c4eed30888ae0de46cd5f3d8d44d8da5596ed57373beb61600247",
    "mdd24": "55f638f7073e1dda342a991e52cb70d96360345e0378938e4064ea37f6fcb06c",
    "mix24": "18bf951c92f03ce9b0b963c78d3dd1bc84e24bde3f07905a2802485c7d50057c",
    "net24": "f8177a71cf7457e482d9e7e4b68d13b97254f6fe7413989950f0478056418a89",
    "stage24": "262dea60c7a52f149a82ab2fee6a01337c4c69fcb3ab16824e7d1b1f3a5050e1",
    "sweep24": "e89dd32dd47606a296aa65dd3926112597cad3b872ec2eb415d3d2bd2df96688",
    "verified24": "e18dcfa11eeb558ccf9cb430bd670e06221bf22174dea53d9e309d2124c1743b",
    "weights24": "260d5aa7a4a52ecbe22e9002a2a85107ff100cdbde119c016e72187e8903f638",
}
CHECKERS = {
    "check": "38be50ae328c148d6c95574750a4b72a38777397aedc9e09575ee33d958cfbe3",
    "check_and_network": "9f5964889998b7d55f2b952f1bec6c95873dc131876b90ec67ae0a510b907c78",
    "check_box_plan": "4c1ae29f007793d183ace22256c1cb7713a84437b59020b8e4e98c027ad46483",
    "check_edge_cover.py": "916a3f0987215223bdbe95ad9d0a989a68e38242fa31b8646a9d9cc735fcfa30",
    "check_lut_ordered": "2d64d209456d8b74ea641ec4a0338d40e12b7f3fb259c77ea7eb56e700be7189",
    "check_project": "7cbe0a78b88dba2266060b18de6221991c7721b62b3c354c58eca8f1465576d2",
    "drat-trim": "cdc538a6b65537b47e4c95a99ae3759768b7c708b72ffecd59e8b36ac94c184b",
    "finalchecker22": "2e870b6c5800709df956c36a436774fabbb4b5fffc316285781364c67581be42",
}
EXPANDED = {
    "WASSAT_PRE_MAX_CLAUSES": "6000000",
    "WASSAT_PRE_TICKS": "320000000",
    "WASSAT_PRE_HEAVY_TICKS": "1500000000",
}
SWEEP = {"WASSAT_GATE_SWEEP": "1", "WASSAT_GATE_PROBE": "2"}
TRIALS = {
    "branches": (2440, "case24", {"WASSAT_BRANCHES": "1"}),
    "deep": (5000, "verified24", {}),
    "edge": (180, "edge24", {}),
    "expanded": (4200, "weights24", EXPANDED),
    "general": (5000, "edge24", {}),
    "hardware": (5000, "verified24", {}),
    "logic": (2900, "lut24", {**EXPANDED, **SWEEP}),
    "mdd": (4600, "mdd24", {}),
    "network": (5000, "net24", {}),
    "partial": (1750, "sweep24", {"WASSAT_PARTIAL": "1"}),
    "runbox24": (300, "box24", {}),
    "rundates24": (340, "dates24", {}),
    "runflex24": (340, "flex24", {}),
    "runlut24": (90, "lut24", {}),
    "runmix24": (300, "mix24", {}),
    "runweights24": (340, "weights24", {}),
    "sized": (5000, "verified24", {}),
    "software": (5000, "verified24", {}),
    "sweep": (3300, "flex24", SWEEP),
    "table": (5000, "verified24", {"WASSAT_TABLE_CIRCUIT_MS": "3600000"}),
    "testchoices24": (30, "choices24", {}),
    "widepre": (2900, "lut24", {**EXPANDED, **SWEEP}),
}


# For structural checks, record the artifact type and independent checker.
STRUCTURAL = {
    "box_plan": ("board", "check_box_plan"),
    "and_network": ("network", "check_and_network"),
    "edge_cover_tree": ("forks", "check_edge_cover.py"),
    "lut_ordered": ("ordered", "check_lut_ordered"),
}
# For generated proofs also pin the archive subdirectory and generator build.
PROOF = {
    "split-drat": ("drat", "finalchecker22", "extchoices24", "choices24"),
    "project": ("project", "check_project", "event24", "event24"),
    "cdcl": ("drat", "drat-trim", "heavy", "verified24"),
    "partial": ("drat", "drat-trim", "partial", "sweep24"),
    "staged": ("drat", "drat-trim", "stage", "stage24"),
    "branches": ("drat", "drat-trim", "branches", "closed24"),
}


def validate(row, original):
    if any(row[k] != original[k] for k in FIELDS[:3]):
        raise ValueError("input identity mismatch")
    limit, build, _ = TRIALS[row["trial"]]
    if int(row["limit_s"]) != limit or not 0 < limit <= 5000 or row["solver_sha256"] != BUILDS[build]:
        raise ValueError("wrong release or time limit")
    seconds = float(row["seconds"])
    result = row["result"]
    if not math.isfinite(seconds) or seconds <= 0 or (result == "timeout") != (seconds >= limit):
        raise ValueError("time inconsistent with result")
    if result in ("unknown", "timeout"):
        if any(row[k] for k in FIELDS[8:]):
            raise ValueError("evidence without a decision")
        return
    if result not in ("sat", "unsat") or original["published"] not in ("unknown", result):
        raise ValueError("invalid or conflicting result")
    h = row["instanceid"]
    kind = row["evidence"]
    generator = row["generator"]
    if not SHA256.fullmatch(row["evidence_sha256"]):
        raise ValueError("missing evidence digest")
    if not generator and any(row[k] for k in FIELDS[-2:]):
        raise ValueError("unexpected generator metadata")
    if result == "sat":
        if kind != "model" or generator or row["replay_s"]:
            raise ValueError("invalid model metadata")
        checker = "check"
        path = Path(row["trial"]) / (h + ".model.gz")
    else:
        duration = float(row["replay_s"])
        if not math.isfinite(duration) or duration <= 0:
            raise ValueError("invalid check duration")
        if generator:
            if generator not in PROOF:
                raise ValueError("unknown proof generator")
            expected, checker, folder, proof_build = PROOF[generator]
            if (kind != expected or not 0 < float(row["generation_s"]) < 5000
                    or row["proof_solver_sha256"] != BUILDS[proof_build]):
                raise ValueError("invalid proof record")
            path = Path("proofs") / folder / (h + "." + kind)
        else:
            if STRUCTURAL.get(row["lane"]) != (kind, row["checker"]):
                raise ValueError("structural check does not match lane")
            checker = row["checker"]
            path = Path("proofs") / kind / (h + ".check")
    if row["checker"] != checker or row["checker_sha256"] != CHECKERS[checker]:
        raise ValueError("unexpected checker")
    return path


def check_settings(archives):
    base = json.loads(LEDGER.with_name("sc2025-standalone.json").read_text())
    for name, (limit, build, env) in TRIALS.items():
        saved = json.loads((archives / name / "settings.json").read_text())
        if (saved["timeout"] != limit or saved["flags"] != base["flags"] or
                saved["env"] != {**base["env"], **env} or
                saved["hashes"] != {build: BUILDS[build], "check": CHECKERS["check"]}):
            raise ValueError(f"configuration mismatch for {name}")


def evidence_digest(path):
    """Hash the uncompressed evidence. Prefer an existing plain proof."""
    if path.suffix == ".drat" and not path.exists():
        path = path.with_suffix(".drat.gz")
    opener = gzip.open if path.suffix == ".gz" else open
    with opener(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def audit(path=LEDGER, archives=None):
    _, prior = followup()
    original = {r["instanceid"]: r for r in baseline()
                if r["verdict"] == "open" and r["instanceid"] not in prior}
    if archives:
        check_settings(archives)
    with path.open(newline="") as stream:
        reader = csv.DictReader(stream)
        if tuple(reader.fieldnames or ()) != FIELDS:
            raise ValueError("incorrect ledger columns")
        attempts = list(reader)
    seen, decisions = set(), {}
    for row in attempts:
        h, trial = row["instanceid"], row["trial"]
        if (None in row or None in row.values() or h not in original or trial not in TRIALS
                or (h, trial) in seen):
            raise ValueError("foreign, duplicate or malformed trial")
        seen.add((h, trial))
        artifact = validate(row, original[h])
        if artifact and archives and evidence_digest(archives / artifact) != row["evidence_sha256"]:
            raise ValueError(f"artifact mismatch for {artifact}")
        if row["result"] in ("sat", "unsat"):
            if h in decisions:
                raise ValueError("duplicate decision")
            decisions[h] = row
    if (len(original) != 21 or len(seen) != 33 or {h for h, _ in seen} != original.keys()
            or {t for _, t in seen} != TRIALS.keys()):
        raise ValueError("incomplete trial coverage")
    full = {row["instanceid"] for row in attempts if row["result"] == "timeout" and int(row["limit_s"]) == 5000}
    if original.keys() - decisions.keys() - full:
        raise ValueError("open input without a full trial")
    return attempts, decisions


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archives", type=Path, help="check settings and artifact digests at this archive root")
    parser.add_argument("--open", action="store_true", help="list unresolved inputs")
    args = parser.parse_args()
    attempts, decisions = audit(archives=args.archives)
    print("Trials", dict(Counter(r["result"] for r in attempts)))
    print("Decisions", len(decisions), dict(Counter(r["result"] for r in decisions.values())))
    print("Evidence", dict(Counter(r["evidence"] for r in decisions.values())))
    print("Cumulative", 334 + len(decisions), "open", 21 - len(decisions))
    if args.open:
        limits = {}
        for row in attempts:
            if row["instanceid"] not in decisions:
                name = row["name"]
                limits[name] = max(limits.get(name, 0), int(row["limit_s"]))
        for name, limit in sorted(limits.items()):
            print(f"{limit:4d}s  {name}")
