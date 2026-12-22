#!/usr/bin/env python3
"""Run the interval coloring checker on both sides of two small thresholds."""

from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def clauses(n, k, red=4):
    rows = [[2*i+1, 2*i+2] for i in range(n)]
    for width, offset in ((red, 1), (k, 2)):
        for start in range(n):
            for step in range(1, (n-1-start)//(width-1)+1):
                rows.append([-(2*(start+j*step)+offset) for j in range(width)])
    return rows


def check(binary, path, n, k, rows, message):
    with path.open("w") as stream:
        print("p cnf", 2*n, len(rows), file=stream)
        for clause in reversed(rows):
            print(*reversed(clause), 0, file=stream)
    proc = subprocess.run([binary, path, str(n), str(k), "3"], timeout=10,
                          capture_output=True, text=True)
    if message == "UNSAT verified":
        if proc.returncode == 0 and proc.stdout.startswith(message):
            return
    elif proc.returncode == 1 and message in proc.stderr and not proc.stdout:
        return
    raise AssertionError((n, k, message, proc.returncode, proc.stdout, proc.stderr))


def trace_checks(binary, replay, path):
    directory = path.parent / "proof"
    args = [path, "35", "4", "3", directory]
    run = subprocess.run([binary, *args], timeout=10, check=True, capture_output=True, text=True)
    count = run.stdout.split()[-2]

    def verify(accept):
        result = subprocess.run([replay, *args], timeout=10, capture_output=True, text=True)
        if accept:
            if result.returncode == 0 and f"s VERIFIED UNSAT ({count} nodes," in result.stdout:
                return
        elif result.returncode == 1 and not result.stdout:
            return
        raise AssertionError((accept, result))

    verify(True)
    part = directory / "0"
    original = part.read_bytes()
    for damaged in (original[:-1], original + b"\0", b"\xff\xff" + original[2:]):
        part.write_bytes(damaged)
        verify(False)
    part.write_bytes(original)
    part.unlink()
    verify(False)
    part.write_bytes(original)
    rows = clauses(35, 4)
    rows[-1] = rows[0]
    check(binary, path, 35, 4, rows, "missing required clause")
    verify(False)
    print("6 interval trace checks passed")


def triples(binary, replay, path):
    rows = clauses(9, 3, red=3)
    directory = path.parent / "triples"
    args = [path, "9", "3", "1", directory, "3"]
    with path.open("w") as stream:
        print("p cnf", 18, len(rows), file=stream)
        for clause in rows:
            print(*clause, 0, file=stream)
    subprocess.run([binary, *args], check=True, timeout=10, capture_output=True)
    subprocess.run([replay, *args], check=True, timeout=10, capture_output=True)
    if subprocess.run([replay, *args[:-1]], timeout=10, capture_output=True).returncode != 1:
        raise AssertionError("accepted a proof under the wrong red width")
    # Replay the paired proof on the equivalent one-variable encoding.
    single_path = path.parent / "single.cnf"
    comparison = [single_path, "9", "3", "1"]
    single = [[(-x+1)//2 if x % 2 else x//2 for x in row] for row in rows[9:]]
    for index in (None, 0, -1):
        instance = single.copy()
        if index is not None:
            instance[index] = single[1]
        with single_path.open("w") as stream:
            print("p cnf", 9, len(instance), file=stream)
            for clause in instance:
                print(*clause, 0, file=stream)
        runs = [subprocess.run([exe, *comparison, folder, "3"], timeout=10, capture_output=True)
                for exe, folder in ((replay, directory), (binary, path.parent / "single"))]
        if index is None:
            for proc in runs:
                proc.check_returncode()
        elif any(proc.returncode != 1 or b"missing" not in proc.stderr for proc in runs):
            raise AssertionError("failed to detect a missing progression")
    root = directory / "root"
    root.write_bytes(root.read_bytes()[:-1])
    if subprocess.run([replay, *args], timeout=10, capture_output=True).returncode != 1:
        raise AssertionError("accepted an incomplete split tree")


def main(binary, replay=None):
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "interval.cnf"
        for n, k in ((18, 3), (35, 4)):
            check(binary, path, n-1, k, clauses(n-1, k), "coloring exists")
            check(binary, path, n, k, clauses(n, k), "UNSAT verified")
        rows = clauses(35, 4)
        if replay:
            trace_checks(binary, replay, path)
            triples(binary, replay, path)
        # Replace one pair, a red progression or a blue progression with
        # a duplicate. Row counts and the header still look complete.
        for index in (0, 35, -1):
            damaged = rows.copy()
            damaged[index] = rows[1]
            check(binary, path, 35, 4, damaged, "missing required clause")
        check(binary, path, 35, 4, rows + [[71]], "literal out of range")
    print("8 interval coloring checks passed")


if __name__ == "__main__":
    main(*sys.argv[1:])
