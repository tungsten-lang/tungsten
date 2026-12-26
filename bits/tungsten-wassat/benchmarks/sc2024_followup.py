"""Audit follow-up decisions on exactly the open rows of the first SC2024 ledger."""

import argparse
import csv
import gzip
import hashlib
import math
import subprocess
import tempfile
from collections import Counter
from pathlib import Path

from sc2024_coverage import LEDGER as BASE, SHA256, audit as baseline

LEDGER = BASE.with_name("sc2024-followup.csv")
PROOF_BUILD = "ea3704aea8a57e3cf41f612c04487f0f2ee9ebb88b697b9f08ee93874bea23bb"
TRIALS = {
    "breaks": (20, "556165890a59dfadeb99b98b683700e3a2620bd991392ad4509c0755d11365e0"),
    "calendar": (585, "d7a297910836a157737087727cf27c8c6bc2ed894f22207c8c029100b39f9342"),
    "extended": (1200, "9c8ac54243cb930720654f0761ec0d916401caf52248d5b917e800e1ad7b29c6"),
    "fill": (30, "e18dc663594195fb4bd11a986dbbf54bc13b371615b41dc017f699e8703d220a"),
    "gates": (1450, "683e7a2d5d7af55c29789bda23a0e7bb3ab8476fcafb7a48037ecc3b37fe4a19"),
    "hall": (30, "a9a55401f2e6e69d0d6b3c2d40881092a75699cbb64916d0ca81988b9d8855a2"),
    "large": (300, "683e7a2d5d7af55c29789bda23a0e7bb3ab8476fcafb7a48037ecc3b37fe4a19"),
    "layers": (32, "1f0f6089e2655e2a727367a7745c43b190682a01bef6a5a3bb57ce63db015f2b"),
    "lift": (1280, "66d65a983a334b7f8ea8372852327ace550c84fe51900b806aabe6e7b70ef3d9"),
    "medium": (350, "683e7a2d5d7af55c29789bda23a0e7bb3ab8476fcafb7a48037ecc3b37fe4a19"),
    "mod": (1075, "d26da82a03d49d698ac7c43c4ad0d5758bc90eaf9a6fa73c0c0ecfbea8e73d27"),
    "more": (350, "26c0c9abd6584941cc6d296a62ef40909ad129029d054958c4c29bcc0a7f121b"),
    "new": (260, "26c0c9abd6584941cc6d296a62ef40909ad129029d054958c4c29bcc0a7f121b"),
    "paired": (5000, "6f0ce1ec0fe54839272064f92cb299d92f77b85e5a2bff562b9279cc03bb945a"),
    "period": (37, "d7a297910836a157737087727cf27c8c6bc2ed894f22207c8c029100b39f9342"),
    "portfolio": (975, "8014543d85ea6902a616e19a9794f136616ed2b0a177205c8b2f591fee3c0c63"),
    "price": (115, "29417e9ff7ee2ab7ae2fab3af7ec822fe8e94ab6efb829df4db48b3c7d3452fa"),
    "race": (45, "26c0c9abd6584941cc6d296a62ef40909ad129029d054958c4c29bcc0a7f121b"),
    "reverse": (60, "eb2c06f978f87cdd716e891a1f7ac9efa1d6afd72499a058e761fb4fc9e01873"),
    "robin": (20, "b113f14089f62451317606f6d699f9f6ddfcede0a5daacda5d45356290237fdc"),
    "sched": (1200, "683e7a2d5d7af55c29789bda23a0e7bb3ab8476fcafb7a48037ecc3b37fe4a19"),
    "shadow": (30, "9c8ac54243cb930720654f0761ec0d916401caf52248d5b917e800e1ad7b29c6"),
    "small": (300, "683e7a2d5d7af55c29789bda23a0e7bb3ab8476fcafb7a48037ecc3b37fe4a19"),
    "staged": (1190, "9c8ac54243cb930720654f0761ec0d916401caf52248d5b917e800e1ad7b29c6"),
    "triangle": (25, "784ed096df3aadb7d2c01e5d658c6c468afa2a2de8fdbf4041968b9289ef0b17"),
    "triple": (30, "7c776aa4b29dc213305220463192b0feb13e829aa5672c8413e5529754fcc918"),
    "walk": (740, "26c0c9abd6584941cc6d296a62ef40909ad129029d054958c4c29bcc0a7f121b"),
    "width": (20, "8014543d85ea6902a616e19a9794f136616ed2b0a177205c8b2f591fee3c0c63"),
}
FIELDS = ("instanceid", "name", "input_sha256", "trial", "solver_sha256", "limit_s", "seconds",
          "result", "lane", "evidence", "evidence_sha256", "checker", "replay_s", "certificate",
          "generator", "generation_s", "proof_solver_sha256")


def validate(row, original):
    if original["verdict"] != "open" or any(row[k] != original[k] for k in FIELDS[:3]):
        raise ValueError("wrong input or baseline status")
    limit = int(row["limit_s"])
    if TRIALS.get(row["trial"]) != (limit, row["solver_sha256"]) or not 0 < limit <= 5000:
        raise ValueError("unrecognized release or budget")
    seconds = float(row["seconds"])
    result, kind = row["result"], row["evidence"]
    if not math.isfinite(seconds) or seconds <= 0 or (result == "timeout") != (seconds >= limit):
        raise ValueError("invalid elapsed time or timeout")
    if result in ("timeout", "unknown"):
        if any(row[k] for k in FIELDS[8:]):
            raise ValueError("evidence without a decision")
        return
    if result not in ("sat", "unsat") or original["published"] not in ("unknown", result):
        raise ValueError("invalid or conflicting verdict")
    if result == "sat" and kind != "model":
        raise ValueError("missing SAT model")
    checker = {"model": "check", "drat": "finalchecker22", "layers": "check_layers",
               "capacity": "check_mdd", "domains": "check_domains", "breaks": "check_breaks",
               "width": "check_width", "periods": "check_periods",
               "transversal": "check_transversal", "published": ""}
    if result == "unsat" and (kind == "model" or kind not in checker):
        raise ValueError("unconfirmed refutation")
    if kind == "published" and original["published"] != result:
        raise ValueError("no published confirmation")
    if row["checker"] != checker[kind]:
        raise ValueError("wrong checker")
    if kind in ("model", "drat"):
        if not SHA256.fullmatch(row["evidence_sha256"]):
            raise ValueError("missing artifact digest")
    elif row["evidence_sha256"]:
        raise ValueError("unexpected artifact")
    if kind not in ("model", "published"):
        replay = float(row["replay_s"])
        if not math.isfinite(replay) or replay <= 0:
            raise ValueError("invalid replay time")
    elif row["replay_s"]:
        raise ValueError("unexpected replay")
    if kind == "drat":
        if (row["generator"] not in ("hall-drat", "residue-drat")
                or row["proof_solver_sha256"] not in (TRIALS["hall"][1], PROOF_BUILD)
                or not 0 < float(row["generation_s"]) < 5000):
            raise ValueError("invalid DRAT record")
    elif any(row[k] for k in FIELDS[-3:]):
        raise ValueError("unexpected DRAT metadata")
    if kind == "capacity":
        weights = list(map(int, row["certificate"].split()))
        if row["lane"] != "mdd_packing" or not weights or min(weights) < 0 or sum(weights) == 0:
            raise ValueError("invalid weights")
    elif kind == "layers":
        if row["lane"] != "subset_layers" or not 3 <= int(row["certificate"]) <= 10:
            raise ValueError("invalid subset dimension")
    elif kind == "periods":
        if row["lane"] != "periodic_orders" or not 3 <= int(row["certificate"]) <= 120:
            raise ValueError("invalid period")
    elif kind == "width":
        n, k = map(int, row["certificate"].split())
        if row["lane"] != "clique_width" or not 2 <= k < n <= 20:
            raise ValueError("invalid width")
    elif kind == "breaks":
        if row["lane"] != "round_robin_breaks" or not 4 <= int(row["certificate"]) <= 20:
            raise ValueError("invalid teams")
    elif kind == "domains":
        if row["lane"] != "sgi_mcsplit" or int(row["certificate"]) < 1:
            raise ValueError("invalid domain enumeration")
    elif kind == "transversal":
        n, k, families, graphs = map(int, row["certificate"].split())
        if (row["lane"] != "triangle_transversal" or not 1 <= k <= n or not 3 <= n <= 18
                or not 0 < families <= graphs):
            raise ValueError("invalid transversal enumeration")
    elif row["certificate"]:
        raise ValueError("unexpected certificate")


def build_transversal(folder):
    binary = Path(folder) / "check_transversal"
    source = Path(__file__).with_name("check_transversal.cpp")
    subprocess.run(["c++", "-std=c++17", "-O3", source, "-o", binary], check=True)
    return binary


def check_file(row, archives, inputs, transversal=None):
    h = row["instanceid"]
    if archives and row["evidence_sha256"]:
        folder, suffix = (row["trial"], ".model.gz") if row["result"] == "sat" else ("proof", ".drat.gz")
        path = archives / folder / (h + suffix)
        digest = hashlib.sha256()
        with gzip.open(path, "rb") as stream:
            while chunk := stream.read(1024 * 1024):
                digest.update(chunk)
        if digest.hexdigest() != row["evidence_sha256"]:
            raise ValueError(f"artifact mismatch for {path}")
    if inputs and row["certificate"]:
        from check_breaks import verify as breaks
        from check_domains import verify as domains
        from check_layers import verify as layers
        from check_mdd import clauses, verify as capacity
        from check_periods import verify as periods
        from check_width import verify as width

        path = inputs / (h + ".cnf")
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != row["input_sha256"]:
                raise ValueError(f"input mismatch for {path}")
        if row["evidence"] == "layers":
            layers(clauses(path), int(row["certificate"]))
        elif row["evidence"] == "periods":
            periods(clauses(path), int(row["certificate"]))
        elif row["evidence"] == "width":
            width(clauses(path), *map(int, row["certificate"].split()))
        elif row["evidence"] == "breaks":
            breaks(clauses(path), int(row["certificate"]))
        elif row["evidence"] == "domains":
            if domains(clauses(path)) != int(row["certificate"]):
                raise ValueError("domain enumeration disagrees")
        elif row["evidence"] == "transversal":
            n, k, families, graphs = row["certificate"].split()
            expected = f"VERIFIED UNSAT {n} vertices {k} limit {families} triangle families {graphs} graphs"
            result = subprocess.run([transversal, path, n, k], capture_output=True, text=True)
            if result.returncode or result.stdout.strip() != expected:
                raise ValueError(f"transversal enumeration disagrees for {path}: {result.stderr.strip()}")
        else:
            capacity(clauses(path), list(map(int, row["certificate"].split())))


def audit(path=LEDGER, archives=None, inputs=None):
    original = {r["instanceid"]: r for r in baseline() if r["verdict"] == "open"}
    seen, decisions = set(), {}
    with path.open(newline="") as f:
        reader = csv.DictReader(f)
        if tuple(reader.fieldnames or ()) != FIELDS:
            raise ValueError("incorrect follow-up columns")
        attempts = list(reader)
    for row in attempts:
        h = row["instanceid"]
        trial = (h, row["trial"])
        if h not in original or trial in seen or None in row or None in row.values():
            raise ValueError("foreign, duplicate or malformed trial")
        seen.add(trial)
        validate(row, original[h])
        if row["result"] in ("sat", "unsat"):
            if h in decisions:
                raise ValueError("double-counted decision")
            decisions[h] = row
    if len(original) != 144 or {h for h, _ in seen} != original.keys():
        raise ValueError("incomplete follow-up")
    if inputs:
        with tempfile.TemporaryDirectory() as folder:
            checker = build_transversal(folder)
            for row in decisions.values():
                check_file(row, archives, inputs, checker)
    elif archives:
        for row in decisions.values():
            check_file(row, archives, None)
    return attempts, decisions


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archives", type=Path, help="follow-up archive root")
    parser.add_argument("--inputs", type=Path, help="replay structural checks on INSTANCEID.cnf files")
    parser.add_argument("--open", action="store_true", help="list unresolved inputs and their longest cutoff")
    args = parser.parse_args()
    attempts, decisions = audit(archives=args.archives, inputs=args.inputs)
    print("Trials", dict(Counter(r["result"] for r in attempts)))
    print("Decisions", len(decisions), dict(Counter(r["result"] for r in decisions.values())))
    print("Evidence", dict(Counter(r["evidence"] for r in decisions.values())))
    print("Cumulative", 211 + len(decisions), "open", 144 - len(decisions))
    if args.open:
        limits = {}
        for row in attempts:
            h = row["instanceid"]
            if h not in decisions:
                limits[h] = max(limits.get(h, 0), int(row["limit_s"]))
        for row in baseline():
            if row["instanceid"] in limits:
                print(f'{limits[row["instanceid"]]:4d}s  {row["family"]:<24} {row["name"]}')
