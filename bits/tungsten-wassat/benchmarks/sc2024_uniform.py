"""Audit fresh single-configuration results or run the pinned entry on a DIMACS file."""
import argparse
import gzip
import hashlib
import json
import math
import os
import re
import resource
from collections import Counter
from pathlib import Path

import sc2024_main as main

CONFIG = main.DIRECT.with_name("sc2024-uniform-config.json")
LEDGER = main.DIRECT.with_name("sc2024-uniform.json")
CANDIDATE = main.DIRECT.with_name("sc2024-candidate.json")
CANDIDATE_RELEASE = "5488e2274bd2af3c63380b00c46f6866e2e1e232699afae01ed8952e6b6b54fb"
CAPACITY = main.DIRECT.with_name("sc2024-capacity.json")
CAPACITY_RELEASE = "2b4db11fd704bb954979d29f95024ae7bb695e550a88c9ed2ffd91baca8c04ba"
LAYERS = main.DIRECT.with_name("sc2024-layers.json")
LAYERS_RELEASE = "0953b5e6d244aa97eec4d0177e80026a9263026b030f801d2b224dd3f3426038"
STREAM = main.DIRECT.with_name("sc2024-stream.json")
STREAM_RELEASE = "d8214d52fe2e84da5103e3023e115f3edad714fb89349035f11da3cf6db0238d"
BUILDS = {
    "pinned": (LEDGER, None),
    "candidate": (CANDIDATE, CANDIDATE_RELEASE),
    "capacity": (CAPACITY, CAPACITY_RELEASE),
    "layers": (LAYERS, LAYERS_RELEASE),
    "stream": (STREAM, STREAM_RELEASE),
}
CONFIG_HASH = "d14f31edaa9de148f70973ed3069bfd981a1938c7b45619531c35a926dfbc278"
MODEL_CHECK = "38be50ae328c148d6c95574750a4b72a38777397aedc9e09575ee33d958cfbe3"
PACKED = {"obligation-drat", "circuit-drat", "paired-cover-drat", "closure-drat", "color-drat", "direct"}
TRIM = {"scout", "heavy", "staged", "bva-drat", "direct"}
PROOFS = PACKED | TRIM | {
    "mdd-drat", "local-drat", "cases-drat", "bdd-drat", "hall-drat", "rank-drat", "mux-drat",
    "split-drat", "transition-drat", "block-drat", "sum-drat", "window-drat", "product-drat",
    "quota-drat", "resource-drat", "regular-drat", "roster-drat", "order-drat", "independent-drat",
    "slot-drat", "matching-drat", "chain-drat", "cover-drat", "crossing-drat", "threshold-drat",
    "residue-drat", "paired-drat",
}


def config(candidate=False, *, build="pinned"):
    if main.digest(CONFIG) != CONFIG_HASH:
        raise ValueError("configuration changed")
    if build not in BUILDS or (candidate and build != "pinned"):
        raise ValueError("select one known release")
    settings = json.loads(CONFIG.read_text())
    digest = BUILDS["candidate" if candidate else build][1]
    if digest:
        settings["executable_sha256"] = digest
    if build == "stream":
        # Limit the physical gzip archive. Earlier releases keep their
        # original 15 GiB limit and discovery settings for reproducibility.
        settings["cap_mib"] = 64 * 1024
        settings["env"] = {"WASSAT_PROOF_FIRST": "1", "WASSAT_PROFILE": "1",
                           "TUNGSTEN_MEMORY_LIMIT": "18G", "TUNGSTEN_INHERIT_PROCESS_GROUP": "1"}
    return settings


def manifest_digest(settings):
    # The harness archives each manifest with two-space indentation and a final LF.
    return hashlib.sha256((json.dumps(settings, indent=2) + "\n").encode()).hexdigest()


def validate(row, original, result, settings):
    if (row["instanceid"] != original["instanceid"] or row["input_sha256"] != original["input_sha256"]
            or row["config_sha256"] != manifest_digest(settings)
            or row["solver_sha256"] != settings["executable_sha256"]
            or row["result"] != result or row["rc"] != {"sat": 10, "unsat": 20}[result]
            or not 0 < row["wall"] < settings["limit_s"] or not 0 < row["replay_s"] < math.inf
            or not all(main.SHA256.fullmatch(row[key]) for key in ("output_sha256", "report_sha256"))):
        raise ValueError("wrong input, build, settings, result or timing")
    mode = row["mode"]
    if "recovered_trial_sha256" in row and (
            result != "unsat" or not main.SHA256.fullmatch(row["recovered_trial_sha256"])):
        raise ValueError("invalid interrupted proof record")
    if result == "sat":
        if mode != "model" or {"proof_sha256", "proof_bytes", "written", "compressed"} & row.keys():
            raise ValueError("invalid model record")
        nv, nc, largest = map(int, row["verified"].split())
        if (nv, nc) != (int(original["variables"]), int(original["clauses"])) or not 0 < largest <= nv:
            raise ValueError("wrong model dimensions")
        expected = "check", MODEL_CHECK, []
    else:
        if (mode == "direct") != (settings["executable_sha256"] == STREAM_RELEASE):
            raise ValueError("wrong proof mode for this release")
        if mode == "color-drat" and row["solver_sha256"] != LAYERS_RELEASE:
            raise ValueError("color proof unavailable on this release")
        if (mode not in PROOFS or not main.SHA256.fullmatch(row.get("proof_sha256", ""))
                or type(row["proof_bytes"]) is not int or not 0 < row["proof_bytes"]
                or type(row["written"]) is not int or not 0 < row["written"] <= settings["cap_mib"] * 2**20
                or row["compressed"] is not (mode in PACKED)
                or (not row["compressed"] and row["proof_bytes"] != row["written"])):
            raise ValueError("missing or inconsistent DRAT evidence")
        if mode in TRIM:
            expected = "drat-trim", main.CHECKERS["drat-trim"], ["-w"]
            receipt = "s VERIFIED"
        else:
            expected = "check", main.VERIFIERS["check"], ["--guards"] if mode == "cases-drat" else []
            receipt = main.RECEIPTS["check"]
        if not re.fullmatch(receipt, row["verified"]):
            raise ValueError("missing DRAT verdict")
    if (row["checker"], row["checker_sha256"], row["checker_args"]) != expected:
        raise ValueError("wrong checker or arguments")


def check_generation(path, row):
    # The interrupted run recorded these measurements before starting
    # replay. A restored trace must match that run's original receipt.
    keys = ("instanceid", "input_sha256", "config_sha256", "solver_sha256", "rc", "wall",
            "mode", "output_sha256", "proof_sha256", "proof_bytes", "written", "compressed")
    expected = {key: row[key] for key in keys}
    expected["result"] = "incomplete"
    if main.digest(path) != row["recovered_trial_sha256"] or json.loads(path.read_text()) != expected:
        raise ValueError("interrupted generation mismatch")


def check_archive(folder, row):
    report = folder / "report"
    if (json.loads((folder / "ok.json").read_text()) != row
            or main.digest(report) != row["report_sha256"]
            or row["verified"] not in report.read_text().splitlines()
            or main.digest(folder / "out.gz") != row["output_sha256"]):
        raise ValueError("output or replay receipt mismatch")
    with gzip.open(folder / "out.gz", "rt") as stream:
        if stream.readline().rstrip() != "c portfolio: " + row["mode"]:
            raise ValueError("wrong portfolio worker")
        statuses = [line.strip() for line in stream if line.startswith("s ")]
    if statuses != ["s SATISFIABLE" if row["result"] == "sat" else "s UNSATISFIABLE"]:
        raise ValueError("wrong competition output")
    # Older campaigns released some large proofs after replay. Require
    # every direct-search archive and every recovered trace at any size.
    recovered = "recovered_trial_sha256" in row
    if recovered:
        check_generation(folder / "trial.json", row)
    trace = folder / "proof.drat.gz"
    if row["result"] == "unsat" and (row["mode"] == "direct" or recovered or row["written"] <= 2**21 or trace.exists()):
        if not trace.is_file():
            raise ValueError("missing DRAT archive")
        if row["compressed"] and trace.stat().st_size != row["written"]:
            raise ValueError("compressed DRAT size mismatch")
        with gzip.open(trace) as stream:
            if (hashlib.file_digest(stream, "sha256").hexdigest() != row["proof_sha256"]
                    or stream.tell() != row["proof_bytes"]):
                raise ValueError("DRAT archive mismatch")


def gaps(rows, archives=None, *, candidate=False, build="pinned"):
    # The previous audit defines eligibility and the expected verdict,
    # never a fallback for a missing measurement.
    originals, eligible = main.audit()
    for r in json.loads(main.REVIEW.read_text()):
        originals[r["instanceid"]] = r
    settings = config(candidate, build=build)
    seen = set()
    for row in rows:
        key = row["instanceid"]
        if key not in eligible or key in seen:
            raise ValueError("duplicate or ineligible trial")
        validate(row, originals[key], eligible[key][0], settings)
        if archives:
            check_archive(archives / key, row)
        seen.add(key)
    # Preserve the full track denominator. A published verdict on its own
    # does not constitute a timed Wassat decision.
    previous = {k: originals[k]["name"] for k in eligible if k not in seen}
    undecided = {k: row["name"] for k, row in originals.items() if k not in eligible}
    return previous, undecided


def audit(rows, archives=None):
    """Return only previously decided inputs still missing a fixed-build result."""
    return gaps(rows, archives)[0]


def solve(binary, cnf, work, *, candidate=False, build="pinned"):
    settings = config(candidate, build=build)
    if main.digest(binary) != settings["executable_sha256"]:
        raise ValueError("unexpected Wassat binary")
    env = {k: v for k, v in os.environ.items() if k in ("HOME", "PATH", "TMPDIR")}
    cap = settings["cap_mib"] * 2**20
    resource.setrlimit(resource.RLIMIT_FSIZE, (cap, cap))
    os.execve(binary, [str(binary), "compete", str(cnf), str(work)], {**env, **settings["env"]})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    releases = parser.add_mutually_exclusive_group()
    parser.set_defaults(build="pinned")
    for name, description in (("candidate", "Hall and round-robin"), ("capacity", "serial table growth"),
                              ("layers", "subset and two-color proofs"), ("stream", "compressed direct search")):
        releases.add_argument("--" + name, dest="build", action="store_const", const=name,
                              help="use the separate release for " + description)
    parser.add_argument("--archives", type=Path, help="rehash outputs, reports and retained proofs")
    listing = parser.add_mutually_exclusive_group()
    listing.add_argument("--missing", action="store_true", help="show previously decided inputs missing on this build")
    listing.add_argument("--remaining", action="store_true", help="list all gaps across the full main track")
    parser.add_argument("--solve", type=Path, nargs=3, metavar=("WASSAT", "CNF", "EMPTY_DIR"),
                        help="exec the fixed build and configuration under an external 5000 s wall limit")
    args = parser.parse_args()
    build = args.build
    if args.solve:
        solve(*args.solve, build=build)
    ledger = BUILDS[build][0]
    records = json.loads(ledger.read_text())
    missing, undecided = gaps(records, args.archives, build=build)
    counts = Counter(r["result"] for r in records)
    remaining = len(missing) + len(undecided)
    print(f'{len(records)}/{len(records) + remaining} checked on {build} build, {counts["sat"]} models, '
          f'{counts["unsat"]} direct DRAT proofs, {remaining} remaining '
          f'({len(missing)} previous decisions, {len(undecided)} without a decision)')
    if args.remaining:
        for label, group in (("previous", missing), ("undecided", undecided)):
            for key, name in sorted(group.items()):
                print(label, key, name)
    elif args.missing:
        for key, name in sorted(missing.items()):
            print(key, name)
