#!/usr/bin/env python3
"""Generate every event trace in an empty directory, then replay all branches."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def prepare(source, output, cnf, project):
    # Always run code from the checkout. Only project data and tree
    # instructions come from the evidence directory.
    for name in ("activities.txt", "schedule-best.txt", "cases.json", "verify.py", "data.py"):
        shutil.copyfile(source / name, output / name)
    for name in ("generator", "replay"):
        shutil.copytree(source / name, output / name,
                        ignore=shutil.ignore_patterns("__pycache__", "*.drat", "*.trace"))
    shutil.copyfile(cnf, output / "input.cnf")
    shutil.copyfile(project, output / "job.mm")
    return json.loads((output / "cases.json").read_text())


def generate(work, traces, cases, workers):
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp) / "prove"
        subprocess.run([os.environ.get("CXX", "c++"), "-O3", "-std=c++17",
                        work / "generator/prove.cpp", "-o", exe], check=True)

        def branch(case):
            path = traces / case["trace"]
            args = [str(v) for pair in case["modes"].items() for v in pair]
            result = subprocess.run([exe, "activities.txt", "replay/selprice58.txt",
                                     "replay/selcap58.txt", "3600", *args], cwd=work,
                                    env=dict(os.environ, SCHEDULE_TRACE=str(path)), timeout=3650,
                                    check=True, text=True, stdout=subprocess.PIPE)
            print(path.name, result.stdout.strip(), flush=True)
            if not result.stdout.startswith("exhausted nodes ") or not path.stat().st_size:
                raise ValueError(f"branch incomplete: {path.name}")

        with ThreadPoolExecutor(workers) as pool:
            list(pool.map(branch, reversed(cases)))


def run(cnf, bundle, workers, project=None):
    if project is not None:
        bundle.mkdir()
        (bundle / "traces").mkdir()
        shutil.copyfile(project, bundle / "job.mm")
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        cases = prepare(Path(__file__).resolve().parent, work, cnf, bundle / "job.mm")
        traces = bundle / "traces"
        if project is not None:
            generate(work, traces, cases, workers)
        (work / "traces").symlink_to(traces.resolve(), target_is_directory=True)
        subprocess.run([sys.executable, "-B", "verify.py"], cwd=work, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--project", type=Path, help="generate new traces from PSPLIB before replay")
    parser.add_argument("--jobs", type=int, default=2)
    args = parser.parse_args()
    run(args.cnf, args.bundle.resolve(), args.jobs, args.project)
