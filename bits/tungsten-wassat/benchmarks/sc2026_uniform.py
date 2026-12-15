#!/usr/bin/env python3
"""One executable and one environment for the entire local SC2026 track.

Each subprocess uses the regular sc2026.py harness for timing, competition
output checks and model replay. Only the input changes. The optional work
order affects the queue, never solver parameters or the set of instances.
"""
import argparse
import csv
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

import sc2026

SETTINGS = Path(__file__).with_name("sc2026-long.env")
COLUMNS = "solverid instanceid runtime status score vresult lane".split()


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def solver_id(manifest):
    identity = hashlib.sha256(json.dumps(manifest, sort_keys=True).encode()).hexdigest()
    return f"wassat-{identity[:16]}"


def configuration(solver, hints):
    settings = dict(line.split("=", 1) for line in SETTINGS.read_text().splitlines() if line)
    if not all(k.startswith("WASSAT_") for k in settings):
        raise ValueError("expected Wassat settings")
    env = {k: os.environ[k] for k in ("HOME", "PATH", "TMPDIR", "SC2026_CACHE") if k in os.environ}
    env.update(settings)
    if hints:
        env["WASSAT_PROJECT_HINTS"] = str(hints.resolve())
    manifest = {
        "binary_sha256": digest(solver), "settings_sha256": digest(SETTINGS),
        "hints_sha256": digest(hints) if hints else "none",
        "arguments": "INPUT --fast", "timeout": int(sc2026.OFFICIAL_TIMEOUT),
    }
    return env, manifest


def run(args):
    corpus = args.dir.resolve()
    solver = args.solver.resolve()
    index = json.loads((corpus / "index.json").read_text())
    field = sc2026.published()
    ids = [index[p.stem]["hash"] for p in sorted(corpus.glob("*.cnf"))]
    if len(ids) != len(field) or set(ids) != field.keys():
        raise ValueError("the corpus must contain each published input exactly once")
    for entry in index.values():
        if entry["verdict"] != field[entry["hash"]]["verdict"]:
            raise ValueError("indexed verdict differs from published verdict")
    if args.order:
        with args.order.open() as stream:
            costs = {r["instanceid"]: float(r["solve_sec"]) for r in csv.DictReader(stream)}
        ids.sort(key=costs.get, reverse=True)
    env, manifest = configuration(solver, args.hints)
    label = solver_id(manifest)
    command = [sys.executable, "-B", str(Path(sc2026.__file__).resolve()), "run",
               "--dir", str(corpus), "--solver", str(solver), "--solverid", label,
               "--timeout", str(manifest["timeout"])]

    def measure(instance):
        if configuration(solver, args.hints) != (env, manifest):
            raise ValueError("the executable or configuration changed")
        print(f"start {instance}", file=sys.stderr, flush=True)
        with tempfile.TemporaryDirectory() as scratch:
            selection = Path(scratch) / "one.csv"
            selection.write_text(f"instanceid\n{instance}\n")
            proc = subprocess.run(command + ["--cohort", str(selection)], text=True,
                                  stdout=subprocess.PIPE, env=env, check=True)
        lines = (line for line in proc.stdout.splitlines() if not line.startswith("#"))
        row, = csv.DictReader(lines)
        if row["instanceid"] != instance or row["solverid"] != label:
            raise ValueError("trial identity mismatch")
        return row

    with args.output.open("x", newline="") as out:
        for key, value in manifest.items():
            print(f"# {key}={value}", file=out)
        print(f"# jobs={args.jobs}", file=out)
        writer = csv.DictWriter(out, COLUMNS, lineterminator="\n")
        writer.writeheader()
        out.flush()
        with ThreadPoolExecutor(args.jobs) as pool:
            for future in as_completed([pool.submit(measure, h) for h in ids]):
                row = future.result()
                writer.writerow(row)
                out.flush()
                print(f"done {row['instanceid']} {row['status']} {row['runtime']} {row['lane']}",
                      file=sys.stderr, flush=True)
        if configuration(solver, args.hints) != (env, manifest):
            raise ValueError("the executable or configuration changed")
        print(f"# completed={len(ids)}", file=out)


def check_rows(rows, field, evidence, label):
    """Only verdict evidence may come from earlier work, never timings."""
    seen = set()
    counts = Counter()
    for row in rows:
        key = row["instanceid"]
        if key not in field or key in seen or row["solverid"] != label:
            raise ValueError(f"unexpected, repeated or mixed-configuration result for {key}")
        seen.add(key)
        elapsed = float(row["runtime"])
        if not 0 < elapsed < sc2026.OFFICIAL_TIMEOUT:
            raise ValueError(f"{key} outside time limit")
        status = row["status"]
        verdict = row["vresult"]
        published = field[key]["verdict"]
        if verdict not in ("sat", "unsat") or published not in ("unknown", verdict):
            raise ValueError(f"{key} invalid or conflicting verdict")
        expected = verdict
        if verdict == "unsat" and published == "unknown":
            expected = "unsat-unverified"
            prior = evidence[key]
            if prior["checked_status"] != "unsat" or not prior["verification"]:
                raise ValueError(f"{key} has no independent UNSAT check")
        if status != expected:
            raise ValueError(f"{key} inconsistent harness status")
        # Keep the original harness penalty for an uncertified answer.
        penalty = 2 * sc2026.OFFICIAL_TIMEOUT if status == "unsat-unverified" else elapsed
        if float(row["score"]) != penalty:
            raise ValueError(f"{key} inconsistent PAR-2 score")
        counts[status] += 1
    if seen != field.keys():
        raise ValueError("incomplete track")
    return counts


def audit(args):
    field = sc2026.published()
    docs = Path(__file__).resolve().parents[1] / "docs"
    sc2026.audit_coverage(docs, field)
    with (docs / "sc2026-coverage.csv").open() as stream:
        evidence = {r["instanceid"]: r for r in csv.DictReader(stream)}
    lines = args.audit.read_text().splitlines()
    records = [line[2:].split("=", 1) for line in lines if line.startswith("# ")]
    meta = dict(records)
    if len(records) != len(meta) or int(meta.pop("completed")) != len(field) or int(meta.pop("jobs")) < 1:
        raise ValueError("incomplete or duplicate run metadata")
    meta["timeout"] = int(meta["timeout"])
    if meta["timeout"] != sc2026.OFFICIAL_TIMEOUT or meta["arguments"] != "INPUT --fast":
        raise ValueError("unexpected time limit or command")
    if meta["settings_sha256"] != digest(SETTINGS):
        raise ValueError("settings changed")
    for name, path in (("binary", args.solver), ("hints", args.hints)):
        value = meta[f"{name}_sha256"]
        if not (name == "hints" and value == "none") and not re.fullmatch("[0-9a-f]{64}", value):
            raise ValueError(f"invalid {name} digest")
        if path and digest(path) != value:
            raise ValueError(f"{name} changed")
    rows = csv.DictReader(line for line in lines if not line.startswith("# "))
    counts = check_rows(rows, field, evidence, solver_id(meta))
    print(f"{sum(counts.values())}/{len(field)} checked under {meta['timeout']}s. "
          f"{counts['sat']} replayed SAT, {counts['unsat']} published UNSAT, "
          f"{counts['unsat-unverified']} UNSAT matched earlier independent checks.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dir", type=Path, default=sc2026.DEFAULT_DIR)
    parser.add_argument("--solver", type=Path)
    parser.add_argument("--hints", type=Path)
    parser.add_argument("--jobs", type=int, default=1)
    parser.add_argument("--order", type=Path, help="queue longest first using a previous coverage CSV")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--output", type=Path, help="write a new full-track run")
    mode.add_argument("--audit", type=Path, help="check the run and its recorded verdict evidence")
    options = parser.parse_args()
    if options.audit:
        audit(options)
    elif options.solver:
        run(options)
    else:
        parser.error("--output requires --solver")
