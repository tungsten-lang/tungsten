"""Account for every SC2024 main-track input, including the initial exclusions."""

import argparse
import gzip
import hashlib
import json
import math
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

from sc2024_coverage import SHA256, audit as baseline
from sc2024_followup import audit as followup
from sc2024_long import CHECKERS, audit as long_trials, evidence_digest as digest
from sc2024_retry import GUARDED, LEDGER, audit as retries

REVIEW = LEDGER.with_name("sc2024-review.json")
CHECKS = LEDGER.with_name("sc2024-checks.json")
DIRECT = LEDGER.with_name("sc2024-direct-drat.json")
PACKING = "79c39a6da205232f7742465537c974ab72ea0a1252875b7253579451f32e190e"
TREE = "7057d38f9984ff3e3bad8afae51c3a3992e69097d6272e5de9437855cac2a958"
PAIRED = "1c04b52589a18b4bb21c732aac1cd85975c86d460ffb8373b6c4882169a4dbf8"
TABLE = "1d7162166de82405587fa9f6376d5c0390c501e712c703337aa16e570d13cdcf"
CLOSURE = "662b1544c4e64e1a3f2640947abef8a957a6666adc95a50fd22cb13f19898465"
MODEL_CHECK = "a74d22218d8ca1152ede275731332010944a6f691ad01b485ec3eb9bfe7222eb"
TRIALS = {
    "synthesis": ("79b9e24dd9af185dbec18c9b0a32b1e2", GUARDED),
    "equivalence": ("44fd38bd0c5fc7336be468161dee4eda", GUARDED),
    "table": ("1e3c3e8d349759b8b482a6f2721762c4", TABLE),
}
VERIFIERS = {
    "check": "103bd917efb589d3354b2dfc0da5b6e76c4eca64ec61e0e5e2b9279933511714",
    "check_demands": "4bc06fa5b57ef4c315bf7762f5d800a97d0bf991de70400f66a89c067ba945d4",
    "check_regular.py": "5d569d15ee8f93ec724bb4b440448d98b98cf4b3f46ce4152d1a24f7c6d2d8d4",
    "check_domains.py": "db58780273cb69ac48a02b99971f5ddb049425617f748f589d10c14cb501a13e",
    "domain_tree": "5e0de03114e60c2cd368a9744a0d5dce9ed30bc897a40856c63229738df47982",
    "check_bounds.py": "c489fce7c454128baf3caa53aaabd75eb24af17283ac2d65d9ad00b50aa13099",
}
# Later evidence only upgrades an earlier published-only verdict. A
# missing Wassat build means the checker started from the CNF alone.
REPLAYS = {
    "hardware-miter": ("closure-drat", "check", CLOSURE, {"fixedforward"}),
    "argumentation": ("obligation-drat", "check", TABLE, {"cover", "compressed"}),
    "reg-n": ("bva-drat", "check", TABLE, {"additionsforward"}),
    "maxsat-optimum": ("demands", "check_demands", TABLE, {"full"}),
    "ramsey": ("regular", "check_regular.py", TABLE, {"short"}),
    "binary-pigeon-hole": ("domains", "check_domains.py", None, {"domains"}),
    "subgraph-isomorphism": ("domain-tree", "domain_tree", None, {"tree"}),
    "tseitin": ("tseitin", "check_bounds.py", None, {"parity"}),
    "or_randxor": ("tseitin", "check_bounds.py", None, {"parity"}),
}
RECEIPTS = {
    "check": r"s VERIFIED UNSAT \([1-9]\d* additions, \d+ RAT\)",
    "check_demands": r"s VERIFIED UNSAT \([1-9]\d* labels, [1-9]\d* nodes\)",
    "check_regular.py": r"s VERIFIED UNSAT \([1-9]\d* neighborhoods, [1-9]\d* degree matches\)",
    "check_domains.py": r"VERIFIED UNSAT, search nodes \d+",
    "domain_tree": r"c nodes [1-9]\d*\ns VERIFIED UNSAT",
    "check_bounds.py": r"s VERIFIED UNSAT \([1-9]\d* (original|paired OR) parity equations sum to a contradiction\)",
}
DIRECT_MODES = {
    "cellular-automata": {"sum-drat"},
    "polynomial-multiplication": {"rank-drat"},
    "planning": {"transition-drat"},
    "grs-fp-comm": {"mux-drat"},
    "st-connectivity-principle": {"crossing-drat"},
    "software-verification": {"scout"},
    "scheduling": {"mdd-drat", "heavy"},
    "popularity-similarity": {"heavy"},
    "puzzle": {"heavy"},
    "bitvector": {"heavy"},
    "knights-tour": {"paired-cover-drat"},
    "argumentation": {"obligation-drat"},
    "miter": {"local-drat"},
    "risc-instruction-removal-subrv": {"cases-drat"},
    "hardware-verification": {"staged"},
    "cril-misc": {"staged"},
    "hardware-model-checking": {"staged"},
}
COMPRESSED = {"paired-cover-drat", "obligation-drat"}


def validate(row, original):
    h, build = TRIALS[row["trial"]]
    if (original["verdict"] != "excluded" or h != row["instanceid"] or row["name"] != original["name"]
            or row["binary_sha256"] != build or not SHA256.fullmatch(row["input_sha256"])
            or min(row["variables"], row["clauses"]) <= 0 or not SHA256.fullmatch(row["stdout_sha256"])):
        raise ValueError("wrong formula, build or output")
    if row["seconds"] != 5000 or not 0 < row["wall"] < row["seconds"] or row["result"] != original["published"]:
        raise ValueError("late or inconsistent result")
    env = {"WASSAT_PROFILE": "1", "WASSAT_LONG_SEARCH": "1", "WASSAT_KSEARCH": "1"}
    if row["result"] == "sat":
        args = ["--sequential", "--fast"]
        if (row["rc"] != 10 or row["checker"] != "check_output.py" or row["checker_sha256"] != MODEL_CHECK
                or "proof_sha256" in row):
            raise ValueError("missing checked model")
    else:
        args = ["--sequential", "--drat", "proof.drat"]
        env["WASSAT_DRAT_ARM"] = "heavy"
        if (row["result"] != "unsat" or row["rc"] != 20 or row["checker"] != "drat-trim"
                or row["checker_sha256"] != CHECKERS["drat-trim"]
                or not all(SHA256.fullmatch(row.get(k, "")) for k in ("proof_sha256", "report_sha256"))
                or not 0 < row.get("replay_s", 0) < math.inf):
            raise ValueError("missing checked refutation")
    if row["args"] != args or row["env"] != env:
        raise ValueError("wrong invocation")


def check_archive(folder, row):
    source, output = folder / "original.cnf", folder / "out"
    settings = json.loads((folder / "settings.json").read_text())
    fields = ("trial", "instanceid", "name", "variables", "clauses", "input_sha256", "binary_sha256",
              "seconds", "env", "args")
    if (settings != {key: row[key] for key in fields} or json.loads((folder / "checked.json").read_text()) != row
            or digest(source) != row["input_sha256"] or digest(output) != row["stdout_sha256"]
            or digest(folder / "wassat") != row["binary_sha256"]):
        raise ValueError("trial archive mismatch")
    with source.open("rb") as stream:
        header = stream.readline().decode().split()
    if header != ["p", "cnf", str(row["variables"]), str(row["clauses"])]:
        raise ValueError("wrong dimensions")
    checker = Path(__file__).resolve().parents[1] / "competition" / "check_output.py"
    subprocess.run([sys.executable, checker, source, output, row["result"].upper(), str(row["rc"])], check=True)
    if row["result"] == "unsat":
        report = folder / "check"
        if (digest(folder / "proof.drat") != row["proof_sha256"] or digest(report) != row["report_sha256"]
                or "s VERIFIED" not in report.read_text().splitlines()):
            raise ValueError("proof or replay receipt mismatch")


def validate_replay(row, original):
    if (original["family"] not in REPLAYS or row["instanceid"] != original["instanceid"]
            or row["input_sha256"] != original["input_sha256"]):
        raise ValueError("wrong replay input")
    mode, checker, build, tags = REPLAYS[original["family"]]
    report = row["verified"]
    if (row["trial"] not in tags or row["mode"] != mode or row["checker"] != checker
            or row["checker_sha256"] != VERIFIERS[checker] or not 0 < row["replay_s"] < math.inf
            or not re.fullmatch(RECEIPTS[checker], report)
            or hashlib.sha256((report + "\n").encode()).hexdigest() != row["report_sha256"]):
        raise ValueError("invalid checker or verification report")
    fields = {"instanceid", "input_sha256", "mode", "trial", "checker", "checker_sha256",
              "verified", "report_sha256", "replay_s"}
    if build:
        fields.update(("solver_sha256", "env"))
        if row.get("solver_sha256") != build or row.get("env") != {"WASSAT_LONG_SEARCH": "1", "WASSAT_PROFILE": "1"}:
            raise ValueError("wrong certificate generator")
    if build or mode == "domain-tree":
        fields.update(("generation_s", "size", "evidence_sha256"))
        if (not 0 < row.get("generation_s", 0) < 5000 or not SHA256.fullmatch(row.get("evidence_sha256", ""))
                or type(row.get("size")) is not int or row["size"] <= 0):
            raise ValueError("missing or late certificate")
    if mode == "domain-tree" and report != f"c nodes {row['size']}\ns VERIFIED UNSAT":
        raise ValueError("expected one byte per split")
    if mode == "bva-drat":
        fields.add("raw_sha256")
        if not SHA256.fullmatch(row.get("raw_sha256", "")):
            raise ValueError("missing original trace digest")
    if fields != row.keys():
        raise ValueError("unexpected replay fields")


def check_replay_archive(folder, row):
    trial = folder / row["trial"]
    if (json.loads((folder / "ok.json").read_text()) != row
            or digest(trial / "report") != row["report_sha256"]):
        raise ValueError("verification receipt mismatch")
    if "evidence_sha256" not in row:
        return
    with gzip.open(folder / "evidence.gz") as proof:
        if (hashlib.file_digest(proof, "sha256").hexdigest() != row["evidence_sha256"]
                or proof.tell() != row["size"]):
            raise ValueError("certificate mismatch")
    status = "s GENERATED" if row["mode"] == "domain-tree" else "s UNSATISFIABLE"
    if [s for s in (trial / "out").read_text().splitlines() if s.startswith("s ")] != [status]:
        raise ValueError("wrong generator status")
    if "raw_sha256" in row:
        raw, additions = hashlib.sha256(), hashlib.sha256()
        with gzip.open(folder / "raw.gz") as proof:
            for line in proof:
                raw.update(line)
                if not line.startswith(b"d "):
                    additions.update(line)
        if raw.hexdigest() != row["raw_sha256"] or additions.hexdigest() != row["evidence_sha256"]:
            raise ValueError("incorrect deletion filtering")


def validate_direct(row, original):
    mode = row["mode"]
    if (row["instanceid"] != original["instanceid"] or row["input_sha256"] != original["input_sha256"]
            or mode not in DIRECT_MODES.get(original["family"], ())):
        raise ValueError("wrong DRAT input or mode")
    # The file limit applies to bytes Wassat wrote. The proof digest
    # and size always refer to the complete, uncompressed DRAT stream.
    written = row.get("gzip_size") if mode in COMPRESSED else row["size"]
    if (row["rc"] != 20 or row["reason"] or not 0 < row["wall"] < row["limit_s"] <= 5000
            or not 0 < row["replay_s"] < math.inf or type(row["size"]) is not int or row["size"] <= 0
            or ("gzip_size" in row) != (mode in COMPRESSED) or type(written) is not int
            or type(row["cap_mib"]) is not int or not 0 < written <= row["cap_mib"] * 2**20
            or not all(SHA256.fullmatch(row.get(f, "")) for f in ("proof_sha256", "stdout_sha256", "report_sha256"))):
        raise ValueError("incomplete or late DRAT proof")
    build = {"mdd-drat": PACKING, "paired-cover-drat": PAIRED,
             "obligation-drat": TREE, "local-drat": TREE}.get(mode, CLOSURE)
    trial = {"mdd-drat": "cap1", "cases-drat": "guards"}.get(mode, mode)
    env = {"WASSAT_PROFILE": "1", "WASSAT_LONG_SEARCH": "1"}
    if mode in ("scout", "heavy", "staged"):
        env.update(WASSAT_KSEARCH="1", WASSAT_DRAT_ARM=mode)
        expected = ("drat-trim", CHECKERS["drat-trim"], ["-w"])
        receipt = "s VERIFIED"
    else:
        expected = ("check_extensions", VERIFIERS["check"], ["--guards"] if mode == "cases-drat" else [])
        receipt = RECEIPTS["check"]
    if (row["solver_sha256"] != build or row["env"] != env
            or row["trial"] != trial
            or (row["checker"], row["checker_sha256"], row["checker_args"]) != expected
            or not re.fullmatch(receipt, row["verified"])):
        raise ValueError("wrong generator or DRAT checker")


def check_direct_archive(folder, row):
    trial = folder / row["trial"]
    output, report = trial / "out", trial / "report"
    if (json.loads((folder / "ok.json").read_text()) != row
            or digest(output) != row["stdout_sha256"] or digest(report) != row["report_sha256"]
            or [s for s in output.read_text().splitlines() if s.startswith("s ")] != ["s UNSATISFIABLE"]
            or row["verified"] not in report.read_text().splitlines()):
        raise ValueError("DRAT archive receipt mismatch")
    proof = folder / "proof.drat.gz"
    if "gzip_size" in row and proof.stat().st_size != row["gzip_size"]:
        raise ValueError("compressed DRAT size mismatch")
    with gzip.open(proof) as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != row["proof_sha256"] or stream.tell() != row["size"]:
            raise ValueError("DRAT archive proof mismatch")


def audit(path=REVIEW, archives=None, checks=CHECKS, check_archives=None, direct=DIRECT, direct_archives=None):
    corpus = {r["instanceid"]: r for r in baseline()}
    decisions = {}

    def record(h, result, elapsed, evidence):
        if (h not in corpus or h in decisions or result not in ("sat", "unsat") or not 0 < float(elapsed) < 5000
                or not evidence or evidence == "report only"):
            raise ValueError("duplicate, incomplete or late decision")
        decisions[h] = result, evidence

    for h, row in corpus.items():
        if row["selected"]:
            record(h, row["verdict"], row[row["selected"] + "_s"], row["evidence"])
    for ledger in (followup, long_trials):
        for h, row in ledger()[1].items():
            record(h, row["result"], row["seconds"], row["evidence"])
    for h, row in retries()[1].items():
        record(h, row["result"], row["wall"], row["check"]["checker"])
    seen = set()
    for row in json.loads(path.read_text()):
        tag, h = row["trial"], row["instanceid"]
        if tag not in TRIALS or h not in corpus or tag in seen:
            raise ValueError("unexpected review trial")
        seen.add(tag)
        validate(row, corpus[h])
        if archives:
            check_archive(archives / tag, row)
        record(h, row["result"], row["wall"], row["checker"])
    if seen != TRIALS.keys():
        raise ValueError("incomplete review")
    for row in json.loads(checks.read_text()):
        h = row["instanceid"]
        if decisions.get(h) != ("unsat", "published"):
            raise ValueError("duplicate replay or no published-only UNSAT decision")
        validate_replay(row, corpus[h])
        if check_archives:
            check_replay_archive(check_archives / h, row)
        decisions[h] = "unsat", row["mode"]
    if direct is not None:
        for row in json.loads(direct.read_text()):
            h = row["instanceid"]
            if decisions.get(h) != ("unsat", "published"):
                raise ValueError("duplicate or ineligible direct DRAT proof")
            validate_direct(row, corpus[h])
            if direct_archives:
                check_direct_archive(direct_archives / h, row)
            decisions[h] = "unsat", "drat"
    return corpus, decisions


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archives", type=Path, help="rehash the review artifacts and recheck both SAT models")
    parser.add_argument("--check-archives", type=Path, help="rehash later UNSAT certificates and verification reports")
    parser.add_argument("--direct-archives", type=Path, help="rehash direct DRAT proofs, outputs and checker reports")
    parser.add_argument("--remaining", action="store_true", help="list all inputs without a timed decision")
    parser.add_argument("--published", action="store_true", help="list decisions confirmed by published results only")
    args = parser.parse_args()
    corpus, decisions = audit(archives=args.archives, check_archives=args.check_archives,
                              direct_archives=args.direct_archives)
    counts = Counter(result for result, _ in decisions.values())
    published = {h for h, (_, evidence) in decisions.items() if evidence == "published"}
    missing = corpus.keys() - decisions.keys()
    print(f'{len(decisions)}/{len(corpus)} timed ({counts["sat"]} SAT, {counts["unsat"]} UNSAT), {len(missing)} remaining')
    print(f"{len(decisions)-len(published)} independently checked, {len(published)} published only")
    for h, row in corpus.items():
        if args.remaining and h in missing:
            print("remaining", h, row["name"])
        if args.published and h in published:
            print("published", h, row["name"])
