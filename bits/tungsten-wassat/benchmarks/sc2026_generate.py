#!/usr/bin/env python3
"""Repeat a proof-inclusive measurement, with replay outside the timer.

Pass the generator from the trial manifest. The choice is explicit so
that individual experiments can be reproduced without consulting any
previous verdict, proof or instance ID.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import monotonic

from sc2026_certified import HERE, SINGLE, TREE, checkers, inventory, require, verify
import verify_sorting_bound as sorting


def generate(args):
    generator, cnf, out = args.generator, args.cnf, args.output
    allowed = checkers(generator)
    if len(allowed) == 1:
        checker = next(iter(allowed))
    else:
        checker = args.clausal_checker or ("check_aig" if generator == "aig" else "drat-trim")
        require(checker in allowed, f"{checker} cannot check {generator}")
    proof = out / "proof"
    solver = args.solver
    python = [sys.executable, "-B"]
    settings = (HERE / "sc2026-long.env").read_text().splitlines()
    env = {key: os.environ[key] for key in ("PATH", "HOME", "TMPDIR") if key in os.environ}
    env.update(line.split("=", 1) for line in settings)
    out.mkdir()
    start = monotonic()

    def run(*cmd, code=0, dest=None, extra=None):
        with (dest.open("xb") if dest else open(os.devnull, "wb")) as stream:
            with subprocess.Popen(cmd, env={**env, **(extra or {})}, stdout=stream,
                                  start_new_session=True) as proc:
                try:
                    rc = proc.wait(timeout=5000 - (monotonic()-start))
                except subprocess.TimeoutExpired:
                    os.killpg(proc.pid, signal.SIGKILL)
                    raise
                require(rc == code, f"{cmd[0]} returned {rc}, expected {code}")

    if generator == "model":
        run(solver, cnf, "--fast", dest=out / "output", code=10)
    elif generator == "drat":
        run(solver, cnf, "--drat", proof, code=20)
    elif generator in SINGLE:
        run(solver, "certify", cnf, "--"+generator.removeprefix("native-"), proof, code=20)
    else:
        run(solver, cnf, "--fast", code=20)
    searched = monotonic()

    if generator in SINGLE:
        pass
    elif generator == "cadical":
        run(args.cadical, "-q", cnf, proof, code=20)
    elif generator == "pair-drat":
        run(*python, HERE / "pair_drat.py", cnf, solver, proof)
    elif generator.startswith("split-"):
        run(args.tools / "split_rup", cnf, proof, generator.split("-")[1], str(args.nodes), code=20)
    elif generator in TREE:
        engine = args.tools / (generator+"_tree")
        if generator == "threshold":
            run(*python, HERE / "threshold_proof.py", "write", cnf, proof, engine)
        else:
            run(engine, "write", cnf, proof)
    elif generator == "guard":
        out.rmdir()
        run(*python, HERE / "guard_proof.py", "write", cnf, out, "--project",
            args.tools / "guard_projection", "--solver", solver)
    elif generator.startswith("veripb-"):
        flags = []
        if generator == "veripb-pigeonhole":
            flags = ["--drat", out / "proof.drat"]
            run(solver, cnf, *flags, code=20)
        run(*python, HERE / "counting_proof.py", generator.removeprefix("veripb-"), cnf,
            out / "proof.pbp", *flags)
    elif generator.startswith("interval-"):
        _, red, blue, n = generator.split("-")
        out.rmdir()
        run(args.tools / "vdw_gen", cnf, n, blue, str(args.jobs), out, red)
    elif generator == "balance":
        run(solver, cnf, "--fast", dest=out / "proof.cert", code=20, extra={"WASSAT_PRODUCT_DUMP": "1"})
    elif generator == "tuples":
        run(*python, HERE / "tuple_proof.py", "write", cnf, out / "proof.tree")
    elif generator == "sorting":
        partition = out / "partition.txt"
        run(args.tools / "partition", cnf, dest=partition)
        layers, _, width, _, _, cases = sorting.partition(partition)

        def suffix(i):
            with TemporaryDirectory() as tmp:
                child = Path(tmp) / "suffix.cnf"
                child.write_text(sorting.suffix_cnf(cases[i], width, len(layers)-1))
                run(solver, child, "--drat", out / f"case-{i}.drat", code=20)

        with ThreadPoolExecutor(args.jobs) as workers:
            list(workers.map(suffix, range(len(cases))))
    elif generator == "schedule":
        from j3037.verified58 import regenerate
        require(args.project is not None, "schedule generation needs --project")
        traces = out / "traces"
        traces.mkdir()
        (out / "job.mm").write_bytes(args.project.read_bytes())
        with TemporaryDirectory() as tmp:
            cases = regenerate.prepare(Path(regenerate.__file__).parent, Path(tmp), cnf, args.project)
            regenerate.generate(Path(tmp), traces, cases, args.jobs)
    else:
        flags = ["--gap", str(args.gap)] if args.gap else []
        run(*python, HERE / "structural_proof.py", "write", generator, cnf, out / "proof.json", *flags)

    finished = searched if generator in SINGLE else monotonic()
    require(finished-start <= 5000, "proof generation exceeded 5000 s")
    verify(dict(generator=generator, checker=checker), cnf, out, args)
    checked = monotonic()
    print(json.dumps(dict(generator=generator, solve_s=searched-start, proof_s=finished-searched,
                          total_s=finished-start, check_s=checked-finished, inventory=inventory(out))))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("generator")
    parser.add_argument("cnf", type=Path)
    parser.add_argument("output", type=Path, help="new directory for evidence")
    parser.add_argument("--solver", required=True, type=Path)
    parser.add_argument("--tools", type=Path, required=True)
    parser.add_argument("--gap", type=int, help="minimum separation for circular packing")
    parser.add_argument("--project", type=Path, help="PSPLIB project for the schedule projection")
    parser.add_argument("--nodes", type=int, default=25000000)
    parser.add_argument("--jobs", type=int, choices=range(1, 65), default=3, metavar="N")
    parser.add_argument("--clausal-checker", choices=("drat-trim", "dsr-trim", "check_aig",
                                                       "check_extensions", "check_prefix"))
    parser.add_argument("--drat-trim", default="drat-trim")
    parser.add_argument("--dsr-trim", default="dsr-trim")
    parser.add_argument("--veripb", default="veripb")
    parser.add_argument("--cadical", default="cadical")
    parser.set_defaults(dsr_tools=None)
    options = parser.parse_args()
    options.solver = options.solver.resolve()
    options.tools = options.tools.resolve()
    generate(options)
