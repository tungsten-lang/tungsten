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


def check(binary, checker):
    env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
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
    print("5 verified DRAT proofs, 5 checked models and 5 stale-directory rejections")


if __name__ == "__main__":
    check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
