"""Audit or replay the standalone SC2025 release or the earlier fixed entry."""

import argparse
import csv
import gzip
import hashlib
import json
import os
from collections import Counter
from pathlib import Path

from sc2025_coverage import BIT, SHA256, collect

BENCH = BIT / "benchmarks"
ENTRY = BENCH / "sc2025_entry.py"
DOCS = BIT / "docs"
STANDALONE = "wassat-final12"
TOOLS = {
    "WASSAT": "wassat-uniform11",
    "AFFINE_CIRCUIT": "circuit",
    "AFFINE_CHECKER": "drat-trim",
    "AFFINE_EXPORTER": "stp_simple",
}


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def configuration():
    lines = (BENCH / "sc2026-long.env").read_text().splitlines()
    settings = dict(line.split("=", 1) for line in lines if line)
    return {**settings, "WASSAT_ADAPTIVE_SEARCH": "1", "WASSAT_PROFILE": "1"}


def check_manifest(manifest, *, standalone=False):
    hashes = manifest["hashes"]
    if (manifest["timeout"] != 5000 or manifest["flags"] != ["--fast", "--sequential"]
            or manifest["env"] != configuration()):
        raise ValueError("unexpected solver configuration")
    if standalone:
        if set(hashes) != {STANDALONE} or not SHA256.fullmatch(hashes[STANDALONE]):
            raise ValueError("expected just the standalone Wassat executable")
        return
    for name in TOOLS.values():
        if not SHA256.fullmatch(hashes[name]):
            raise ValueError(f"invalid tool digest for {name}")
    sources = ["run.py", "compare.py", "recover.py", "arithmetic.py"]
    for path in [ENTRY] + [BENCH / "affine_miter" / name for name in sources]:
        if hashes[path.name] != sha(path):
            raise ValueError(f"source changed for {path.name}")


def audit(rows, reference, manifest_hash, *, standalone=False):
    remaining = {r["instanceid"]: r for r in reference}
    counts = Counter()
    longest = (0, "")
    for row in rows:
        key = row["instanceid"]
        expected = remaining.pop(key, None)
        if not expected or expected["name"] != row["name"]:
            raise ValueError(f"unexpected or duplicate input {key}")
        status, digest = row["verdict"], row["output_sha256"]
        if status == "unattempted":
            if standalone:
                raise ValueError(f"missing standalone trial for {key}")
            if expected["verdict"] != "open" or any(
                row[k] for k in ("manifest_sha256", "wall_s", "lane", "output_sha256", "exit")
            ):
                raise ValueError(f"unexpected trial fields for {key}")
        else:
            if row["manifest_sha256"] != manifest_hash:
                raise ValueError(f"inconsistent manifest for {key}")
            elapsed = float(row["wall_s"])
            if status == "timeout":
                if (not 5000 <= elapsed < float("inf") or row["exit"] != "-9"
                        or digest or row["lane"]):
                    raise ValueError(f"invalid timeout for {key}")
            elif status in ("sat", "unsat"):
                if (not 0 < elapsed < 5000 or not SHA256.fullmatch(digest)
                        or expected["verdict"] != status
                        or row["exit"] != ("10" if status == "sat" else "20")):
                    raise ValueError(f"invalid decision for {key}")
                longest = max(longest, (elapsed, row["name"]))
                if row["lane"] in ("float_bound", "affine_miter") and status != "unsat":
                    raise ValueError(f"invalid arithmetic decision for {key}")
                if row["lane"] == "affine_miter":
                    if standalone:
                        raise ValueError(f"assisted decision in standalone run for {key}")
                    counts["assisted"] += 1
            else:
                raise ValueError(f"unexpected verdict for {key}")
        counts[status] += 1
    if remaining:
        raise ValueError(f"missing {len(remaining)} inputs")
    return counts, longest


def check_outputs(directory, rows, manifest_hash):
    """Match the raw trial records and uncompressed solver output to the CSV."""
    if sha(directory / "settings.json") != manifest_hash:
        raise ValueError("raw run used a different manifest")
    pending = {r["instanceid"]: r for r in rows if r["verdict"] != "unattempted"}
    with (directory / "results.jsonl").open() as stream:
        for record in map(json.loads, stream):
            key = record["hash"]
            row = pending.pop(key, None)
            if (not row or record["result"] != row["verdict"] or record["lane"] != row["lane"]
                    or record["wall"] != float(row["wall_s"]) or str(record["rc"]) != row["exit"]):
                raise ValueError(f"trial mismatch for {key}")
            if record["result"] == "timeout":
                if record.get("model_sha256") or (directory / f"{key}.model.gz").exists():
                    raise ValueError(f"unexpected model for timeout {key}")
                continue
            if record["result"] == "sat":
                with gzip.open(directory / f"{key}.model.gz", "rb") as model:
                    digest = hashlib.file_digest(model, "sha256").hexdigest()
                if digest != record["model_sha256"]:
                    raise ValueError(f"recorded model digest mismatch for {key}")
            else:
                digest = sha(directory / f"{key}.out")
            if digest != row["output_sha256"]:
                raise ValueError(f"output digest mismatch for {key}")
    if pending:
        raise ValueError(f"missing {len(pending)} trial records")


def replay(path, manifest, *, standalone=False):
    env = {k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR") if k in os.environ}
    if standalone:
        binary = Path(os.environ["WASSAT"]).resolve()
        if sha(binary) != manifest["hashes"][STANDALONE]:
            raise ValueError("unexpected standalone Wassat build")
        return os.execve(binary, [str(binary), str(path.resolve()), *manifest["flags"]],
                         {**env, **manifest["env"]})
    for variable, name in TOOLS.items():
        executable = Path(os.environ[variable]).resolve()
        if sha(executable) != manifest["hashes"][name]:
            raise ValueError(f"unexpected build for {variable}")
        env[variable] = str(executable)
    # Keep the launch separate from the reference answers. The measurement
    # harness supplies the process group, deadline and output checker.
    os.execve(ENTRY, [str(ENTRY), str(path.resolve())], {**env, **configuration()})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--standalone", action="store_true",
                        help="select the direct Wassat run without the affine comparison tools")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--replay", type=Path, help="exec the pinned entry on this CNF")
    action.add_argument("--outputs", type=Path, help="check raw trial records and saved outputs")
    args = parser.parse_args()
    path = DOCS / ("sc2025-standalone.json" if args.standalone else "sc2025-uniform.json")
    manifest = json.loads(path.read_text())
    check_manifest(manifest, standalone=args.standalone)
    if args.replay:
        replay(args.replay, manifest, standalone=args.standalone)
    with path.with_suffix(".csv").open(newline="") as src:
        rows = list(csv.DictReader(src))
    counts, longest = audit(rows, collect(), sha(path), standalone=args.standalone)
    if args.outputs:
        check_outputs(args.outputs, rows, sha(path))
        print("Raw records and output digests verified")
    total = counts["sat"] + counts["unsat"]
    print(f"{total}/400 decisions, {counts['sat']} SAT, {counts['unsat']} UNSAT")
    timeouts = counts["timeout"]
    print(f"{total - counts['assisted']} standalone, {counts['assisted']} assisted, "
          f"{timeouts} timeout{'s' if timeouts != 1 else ''}, {counts['unattempted']} unattempted")
    print(f"Longest decision {longest[0]} s on {longest[1]}")


if __name__ == "__main__":
    main()
