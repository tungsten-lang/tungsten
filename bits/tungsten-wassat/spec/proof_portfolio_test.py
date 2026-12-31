"""Exercise the same Wassat entry point on both sides of a satisfiability change."""
import gzip
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from direct_drat_test import color, local, obligation, paired_cover


def units(opened):
    return [[1], [2 if opened else -1]]


def check_repair(binary, checker, env, directory):
    # Both signs of 1 have a model in the first component. The second
    # component is UNSAT. Forward replay must check even the unused RAT
    # step that a backward checker can prune from this refutation.
    cnf = directory / "repair.cnf"
    body = "1 2 0\n-1 2 0\n3 4 0\n-3 4 0\n3 -4 0\n-3 -4 0\n"
    # A tautology can still be visited during the checker's RAT scan.
    for name, enabled, extra, pivot in (("control", False, "", None), ("regular", True, "", 1),
                                        ("pivot", True, "1 -1 0\n", None), ("tail", True, "-1 3 -3 0\n", -1)):
        cnf.write_text(f"p cnf 4 {7 if extra else 6}\n" + body + extra)
        work = directory / f"repair-{name}"
        work.mkdir()
        settings = dict(env, WASSAT_MODEL_REPAIR=str(int(enabled)))
        run = subprocess.run([binary, "compete", cnf, work], env=settings, capture_output=True, text=True, timeout=20)
        assert run.returncode == 20 and "s UNSATISFIABLE" in run.stdout.splitlines(), run
        trace = work / "proof.drat"
        if pivot is not None:
            assert trace.read_text().startswith(f"{pivot} 0\n2 0\n")
        for rup_only in (False, True):
            args = [checker, cnf, trace, "-f"] + (["-U"] if rup_only else [])
            replay = subprocess.run(args, capture_output=True, text=True, timeout=20)
            if pivot is not None and rup_only:
                assert replay.returncode != 0 and "s NOT VERIFIED" in replay.stdout.splitlines(), replay
            else:
                assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), replay

    # Force the proof worker on a SAT input as compete stops at discovery.
    cnf.write_text("p cnf 3 3\n-1 2 0\n-1 3 0\n1 2 0\n")
    trace = directory / "sat.drat"
    args = [binary, cnf, "--sequential", "--drat", trace]
    run = subprocess.run(args, env=dict(env, WASSAT_DRAT_ARM="heavy", WASSAT_MODEL_REPAIR="1"),
                         capture_output=True, text=True, timeout=20)
    assert run.returncode == 10 and "s SATISFIABLE" in run.stdout.splitlines() and not trace.exists(), run
    model = {int(x) for line in run.stdout.splitlines() if line.startswith("v ") for x in line[2:].split()}
    assert {-1, 2} <= model and (3 in model) != (-3 in model), run


def check(binary, checker):
    env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        check_repair(binary, checker, env, directory)
        # The path is opaque to both the solver and the worker redirection.
        cnf = directory / "input '$HOME; echo' .cnf"
        for fixture in (units, paired_cover, obligation, local, color):
            for opened in (False, True):
                rows = fixture(opened)
                n = max(abs(x) for row in rows for x in row)
                cnf.write_text(f"p cnf {n} {len(rows)}\n" +
                               "".join(" ".join(map(str, row)) + " 0\n" for row in rows))
                work = directory / f"trial {fixture.__name__} {opened}"
                work.mkdir()
                args = [binary, "compete", cnf, work]
                r = subprocess.run(args, env=env, text=True, capture_output=True, timeout=20)
                lines = r.stdout.splitlines()
                statuses = [line for line in lines if line.startswith("s ")]
                traces = list(work.glob("proof.drat*"))
                if opened:
                    assert r.returncode == 10 and statuses == ["s SATISFIABLE"] and not traces, r
                    lits = [int(x) for line in lines if line.startswith("v ") for x in line[2:].split()]
                    assert lits.pop() == 0 and len(lits) == n and {abs(x) for x in lits} == set(range(1, n + 1))
                    assert all(set(row).intersection(lits) for row in rows)
                else:
                    assert r.returncode == 20 and statuses == ["s UNSATISFIABLE"], r
                    trace, = traces
                    if fixture is color:
                        assert lines[0] == "c portfolio: color-drat" and trace.suffix == ".gz", r
                    proof = directory / "replay.drat"
                    data = trace.read_bytes()
                    proof.write_bytes(gzip.decompress(data) if trace.suffix == ".gz" else data)
                    replay = subprocess.run([checker, cnf, proof], capture_output=True, text=True, timeout=20)
                    assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), replay
                    stale = subprocess.run(args, env=env, text=True, capture_output=True, timeout=20)
                    assert stale.returncode == 1 and "s UNSATISFIABLE" not in stale.stdout, stale
                    assert trace.read_bytes() == data
    print("9 verified DRAT proofs, 6 checked models, 2 rejected RUP controls and 5 stale-directory rejections")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
