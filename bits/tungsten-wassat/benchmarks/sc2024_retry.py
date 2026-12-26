"""Audit the individual SC2024 retries and report remaining inputs."""

import argparse
import csv
import json
import re
from collections import Counter
from decimal import Decimal, InvalidOperation
from itertools import product
from pathlib import Path

from sc2024_coverage import SHA256
from sc2024_long import BUILDS, CHECKERS, LEDGER as PREVIOUS, audit as previous, evidence_digest as digest

LEDGER = PREVIOUS.with_name("sc2024-retry.json")
LIVENESS = LEDGER.with_name("sc2024-liveness.csv")
CHUNK = "c855201b23786893debd42afb5cc85a2e08c53c69dd1fda338fa769c81570f61"
SCHUR = "460ad6f291edfed2787159e4519bd696bdeda6989ec19ca270be3af7d2406157"
GUARDED = "f664d4a5b0f9ea4e9b408c5b58a906785ee61db4d2176af2249a3ef45e9c0d20"
GROUPED = "eeefa9bc3baf43b4c2eae0b4cbd5afadac9975f731d27247dc380d27cbbaae13"
GROUPED_ENV = {"WASSAT_KSEARCH": "1", "WASSAT_KCHRONO": "1", "WASSAT_SHRINK": "1",
               "WASSAT_OTFS": "0", "WASSAT_LONG_SEARCH": "1", "WASSAT_PROFILE": "1"}
VERIFIERS = {
    "check_horn_counts.py": "085a9206df4ce1bf0eeea74af92581e7cdc181a95f6c685f9d49fd763a94297d",
    **CHECKERS,
    "check_schur": "f39199cc0b85cc2758f0ab00d96969e5206f39a78f2394f37c868f875c8ad398",
    "check_guarded_float": "c700ed8aaf516b2f9220886275426932e0931015208b6f73c1496faa72ac9add",
}
TRIALS = {
    "aggressive11": ("096e4854", CHUNK, 5000, False),
    "heavy11": ("096e4854", SCHUR, 4999, True),
    "focused11": ("096e4854", SCHUR, 5000, False),
    "proof16": ("5ab3040d", BUILDS["stage24"], 4999, True),
    "shift16": ("5ab3040d", CHUNK, 3960, False),
    "aggressive20": ("dcf5b822", CHUNK, 4120, False),
    "heavy20": ("dcf5b822", SCHUR, 4770, True),
    "stable20": ("dcf5b822", SCHUR, 5000, False),
    "proof81": ("69e34d0f", BUILDS["stage24"], 4999, True),
    "chunk81": ("69e34d0f", CHUNK, 4999, True),
    "aggressive81": ("69e34d0f", CHUNK, 5000, False),
    "schur136": ("b172b4c2", SCHUR, 5000, False),
    "guarded11": ("096e4854", GUARDED, 5000, False),
    "sweep20": ("dcf5b822", GUARDED, 5000, False),
    "grouped20": ("dcf5b822", GROUPED, 5000, False),
}


def liveness_times(path=LIVENESS):
    """Sum the recorded cases separately from timed whole-input decisions."""
    needed = {("upper", 1)} | {("exact", k) for k in range(2, 15)}
    generation = replay = Decimal(0)
    with path.open(newline="") as stream:
        for row in csv.DictReader(stream):
            case = row["condition"], int(row["count"])
            if case not in needed:
                raise ValueError("duplicate or unexpected liveness case")
            needed.remove(case)
            if not (row["mode"] or "").strip():
                raise ValueError("missing liveness search mode")
            if not all((row[key] or "").isdecimal() for key in ("additions", "rat_steps")):
                raise ValueError("invalid liveness proof counts")
            additions = int(row["additions"])
            if not additions or int(row["rat_steps"]) > additions:
                raise ValueError("invalid liveness proof counts")
            if not all(SHA256.fullmatch(row[key] or "") for key in ("query_sha256", "additions_sha256")):
                raise ValueError("invalid liveness evidence digest")
            try:
                elapsed, checked = Decimal(row["generation_s"]), Decimal(row["replay_s"])
            except (InvalidOperation, TypeError) as error:
                raise ValueError("invalid liveness time") from error
            if not all(t.is_finite() and t > 0 for t in (elapsed, checked)):
                raise ValueError("invalid liveness time")
            generation += elapsed
            replay += checked
    if needed:
        raise ValueError("incomplete liveness ledger")
    return generation, replay


def check_grouped_trace(trace, row):
    """Each of the six fixed cycles has zero, one or two survivors."""
    counts = Counter(map(sum, product(range(3), repeat=6)))
    groups = [(k, i, n) for k, n in sorted(counts.items()) for i in range(1, n + 1)]
    paths = [tuple(map(int, m)) for m in re.findall(r"^c prof rank count=(\d+) path=(\d+)/(\d+)$", trace, re.M)]
    steps = re.findall(r"^c prof rank step=(\d+) (root contradiction|probes=\d+ checks=9 proved=\d+) conflicts=(\d+)$",
                       trace, re.M)
    if (paths != groups or len(steps) != row["groups"] or [int(k) for k, _, _ in steps] != [k for k, _, _ in groups]
            or sum(kind == "root contradiction" for _, kind, _ in steps) != row["root_conflicts"]
            or sum(int(c) for _, _, c in steps) != row["conflicts"]):
        raise ValueError("incomplete grouped liveness trace")


def check_liveness_archive(folder, row):
    """Match the whole-input run to the separately verified 14-case partition."""
    if (digest(folder / "original.cnf") != row["input_sha256"] or digest(folder / "horn_search") != GROUPED
            or digest(folder / "err") != row["trace_sha256"]
            or digest(folder / "check_horn_counts.py") != row["check"]["checker_sha256"]):
        raise ValueError("liveness trial mismatch")
    check_grouped_trace((folder / "err").read_text(), row)
    receipts = []
    with LIVENESS.open(newline="") as stream:
        for case in csv.DictReader(stream):
            k = case["count"]
            query = folder / f"{k}.cnf"
            if not query.exists():
                query = query.with_suffix(".cnf.gz")
            receipt = folder / f"{k}.receipt"
            expected = f's VERIFIED UNSAT ({case["additions"]} additions, {case["rat_steps"]} RAT)'
            if (digest(query) != case["query_sha256"] or digest(folder / f"{k}.drat") != case["additions_sha256"]
                    or expected not in receipt.read_text().splitlines()):
                raise ValueError(f"liveness evidence mismatch for case {k}")
            receipts.append(f"{k} {digest(receipt)} {expected}")
    if receipts != (folder / "check").read_text().splitlines():
        raise ValueError("liveness replay reports disagree")


def check_archive(archives, row):
    folder = archives / row["trial"]
    saved = json.loads((folder / "result.json").read_text())
    if saved["rc"] == -15 and saved["result"] == "error":
        saved["result"] = "stopped"
    settings = json.loads((folder / "settings.json").read_text())
    measured = {"rc", "result", "wall", "proof_sha256", "size", "trace_sha256", "groups", "root_conflicts", "conflicts"}
    if (saved != {k: v for k, v in row.items() if k not in ("trial", "check")}
            or settings != {k: v for k, v in saved.items() if k not in measured}):
        raise ValueError("archived trial or settings mismatch")
    if "check" not in row:
        return
    check = row["check"]
    if "s UNSATISFIABLE" not in (folder / "out").read_text().splitlines():
        raise ValueError("missing solver verdict")
    if check["checker"] == "check_schur":
        report = archives / "schur.check"
        counts = f'{check["prefixes"]} prefixes {check["nodes"]} tail nodes'
        if (report.read_text().strip() != "VERIFIED UNSAT " + counts
                or f'cases={check["prefixes"]} nodes={check["nodes"]}' not in (folder / "out").read_text()
                or digest(archives / "check_schur") != check["checker_sha256"]):
            raise ValueError("coloring searches disagree")
    else:
        report = folder / "check"
        if json.loads((folder / "verified.json").read_text()) != check:
            raise ValueError("incorrect replay settings")
        if check["checker"] == "check_horn_counts.py":
            check_liveness_archive(folder, row)
        elif check["checker"] == "check_guarded_float":
            if (report.read_text().strip() != "VERIFIED UNSAT 7 inputs 8 inequalities"
                    or digest(archives / check["checker"]) != check["checker_sha256"]
                    or digest(folder / "out") != check["witness_sha256"]):
                raise ValueError("guarded float evidence mismatch")
        elif "s VERIFIED" not in report.read_text().splitlines():
            raise ValueError("checker did not verify proof")
        elif digest(folder / "proof.drat") != row["proof_sha256"]:
            raise ValueError("proof digest mismatch")
    if digest(report) != check["report_sha256"]:
        raise ValueError("checker report digest mismatch")


def audit(path=LEDGER, archives=None):
    trials, prior = previous()
    original = {r["instanceid"]: r for r in trials if r["instanceid"] not in prior}
    attempts = json.loads(path.read_text())
    seen, decisions = set(), {}
    for row in attempts:
        tag, h = row["trial"], row["instanceid"]
        if tag not in TRIALS or tag in seen or h not in original:
            raise ValueError("unexpected trial")
        seen.add(tag)
        prefix, binary, cutoff, drat = TRIALS[tag]
        if (not h.startswith(prefix) or any(row[k] != original[h][k] for k in ("name", "input_sha256"))
                or row["binary_sha256"] != binary or row["seconds"] != cutoff or row["drat"] != drat):
            raise ValueError("input or build mismatch")
        dt, limit = row["wall"], row["seconds"]
        if not (0 < limit <= 5000 and 0 < dt < float("inf")):
            raise ValueError("invalid trial time")
        outcome = row["result"]
        if outcome == "unsat":
            check = row.get("check", {})
            if (h in decisions or dt >= limit or row["rc"] != 20
                    or not SHA256.fullmatch(check.get("report_sha256", ""))
                    or check.get("checker_sha256", "") != VERIFIERS.get(check.get("checker"))
                    or not 0 < check.get("seconds", 0) < float("inf")):
                raise ValueError("unverified, duplicate or late decision")
            if tag == "schur136":
                if (check["checker"] != "check_schur" or row["drat"]
                        or check.get("prefixes") != 483612 or check.get("nodes") != 43693521578):
                    raise ValueError("invalid exhaustive check")
            elif tag == "grouped20":
                if (row.get("args") != ["grouped", "500000"] or row.get("env") != GROUPED_ENV
                        or row.get("groups") != 3**6 or not 0 <= row.get("root_conflicts", -1) <= row["groups"]
                        or row.get("conflicts", -1) < 0 or not SHA256.fullmatch(row.get("trace_sha256", ""))
                        or check["checker"] != "check_horn_counts.py" or check.get("cases_sha256") != digest(LIVENESS)
                        or Decimal(str(check["seconds"])) != liveness_times()[1]):
                    raise ValueError("missing grouped search or independent case evidence")
            elif tag == "guarded11":
                if (check["checker"] != "check_guarded_float"
                        or row["env"].get("WASSAT_FLOAT_WITNESS") != "1"
                        or not SHA256.fullmatch(check.get("witness_sha256", ""))):
                    raise ValueError("missing guarded float certificate")
            elif not (row["drat"] and check["checker"] == "drat-trim"
                      and SHA256.fullmatch(row.get("proof_sha256", ""))):
                raise ValueError("missing proof")
            decisions[h] = row
        elif "check" in row or not ((outcome == "timeout" and row["rc"] == -9 and dt >= limit)
                                    or (outcome == "resource" and row["rc"] == -9 and dt < limit)
                                    or (outcome == "stopped" and row["rc"] == -15)
                                    or (outcome == "error" and row["rc"] not in (0, 10, 20, -15))):
            raise ValueError("unexpected trial result")
        if archives:
            check_archive(archives, row)
    if seen != TRIALS.keys() or {r["instanceid"] for r in attempts} != original.keys():
        raise ValueError("missing retry")
    return attempts, decisions, {h: r["name"] for h, r in original.items() if h not in decisions}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archives", type=Path, help="verify the original trial logs and evidence")
    parser.add_argument("--open", action="store_true", help="list inputs without a decision under 5,000 seconds")
    args = parser.parse_args()
    attempts, decisions, remaining = audit(archives=args.archives)
    print("Trials", dict(Counter(r["result"] for r in attempts)))
    print("New decisions", len(decisions), "cumulative", 355 - len(remaining), "outside time limit", len(remaining))
    if args.open:
        generation, replay = liveness_times()
        print(f"Separate liveness runs took {generation:.3f}s for generation and {replay:.3f}s for replay")
        for name in sorted(remaining.values()):
            print(name)
