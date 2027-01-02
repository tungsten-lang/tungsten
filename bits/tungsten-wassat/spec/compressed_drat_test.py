"""Check streamed DRAT against the same solver's plain bytes and drat-trim."""
import gzip
from itertools import combinations
import os
from pathlib import Path
import resource
import subprocess
import sys
from tempfile import TemporaryDirectory


def write_fixture(path):
    # An implication chain spills the preprocessing prefix. The
    # pigeonhole component then spills several search buffers.
    steps, holes = 100000, 8
    pigeons = [range(steps + i * holes + 1, steps + (i + 1) * holes + 1) for i in range(holes + 1)]
    exclusions = [[-x, -y] for column in zip(*pigeons) for x, y in combinations(column, 2)]
    with path.open("w") as cnf:
        cnf.write(f"p cnf {pigeons[-1][-1]} {steps + len(pigeons) + len(exclusions)}\n1 0\n")
        for v in range(1, steps):
            cnf.write(f"-{v} {v + 1} 0\n")
        for row in pigeons + exclusions:
            cnf.write(" ".join(map(str, row)) + " 0\n")


def check(binary, checker, directory):
    env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
    cnf = directory / "original.cnf"
    plain = directory / "proof.drat"
    packed = directory / "proof.drat.gz"

    def solve(*args, cap=None, **options):
        def limit():
            resource.setrlimit(resource.RLIMIT_FSIZE, (cap, cap))

        return subprocess.run([binary, *args], env=dict(env, **options), text=True, capture_output=True,
                              timeout=60, preexec_fn=limit if cap else None)

    write_fixture(cnf)
    args = [cnf, "--sequential", "--drat"]
    baseline = solve(*args, plain, WASSAT_DRAT_ARM="auto")
    assert baseline.returncode == 20, baseline
    raw = plain.read_bytes()
    assert len(raw) > 2**20 and raw.endswith(b"\n0\n")
    work = directory / "work"
    work.mkdir()
    run = solve("compete", cnf, work, cap=len(raw) // 2, WASSAT_PROOF_FIRST="1")
    assert run.returncode == 20 and run.stdout.startswith("c portfolio: direct\ns UNSATISFIABLE\n"), run
    assert not (work / plain.name).exists()
    data = gzip.decompress((work / packed.name).read_bytes())
    assert data == raw
    replay = subprocess.run([checker, cnf, "-w"], input=data, capture_output=True, timeout=60)
    assert replay.returncode == 0 and b"s VERIFIED" in replay.stdout.splitlines(), replay.stdout[-500:]

    # No partial or stale certificate on budget exhaustion or a failed write.
    packed.write_bytes(b"stale")
    short = solve(*args, packed, "--conflicts", "1", WASSAT_DRAT_ARM="auto")
    assert short.returncode == 0 and "s UNKNOWN" in short.stdout and not packed.exists(), short
    failed = solve(*args, packed, cap=1024, WASSAT_DRAT_ARM="auto")
    assert failed.returncode != 20 and "s UNSATISFIABLE" not in failed.stdout and not packed.exists(), failed

    for text, expected in (("p cnf 1 1\n0\n", 20), ("p cnf 1 2\n1 0\n-1 0\n", 20),
                           ("p cnf 1 1\n1 0\n", 10)):
        cnf.write_text(text)
        dual = solve(*args, packed, "--proof", directory / "proof.wrat")
        assert dual.returncode == expected, dual
        if expected == 20:
            assert gzip.decompress(packed.read_bytes()) == b"0\n"
        else:
            assert not packed.exists()
    print("Verified compressed preprocessing, search, early exits, dual output and file limits")


if __name__ == "__main__":
    with TemporaryDirectory() as tmp:
        check(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), Path(tmp))
