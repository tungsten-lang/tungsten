#!/usr/bin/env python3
"""Run the interval coloring checker on both sides of two small thresholds."""

from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def clauses(n, k):
    rows = [[2*i+1, 2*i+2] for i in range(n)]
    for width, offset in ((4, 1), (k, 2)):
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


def main(binary):
    with TemporaryDirectory() as tmp:
        path = Path(tmp) / "interval.cnf"
        for n, k in ((18, 3), (35, 4)):
            check(binary, path, n-1, k, clauses(n-1, k), "coloring exists")
            check(binary, path, n, k, clauses(n, k), "UNSAT verified")
        rows = clauses(35, 4)
        # Replace one pair, a red progression or a blue progression with
        # a duplicate. Row counts and the header still look complete.
        for index in (0, 35, -1):
            damaged = rows.copy()
            damaged[index] = rows[1]
            check(binary, path, 35, 4, damaged, "missing required clause")
        check(binary, path, 35, 4, rows + [[71]], "literal out of range")
    print("8 interval coloring checks passed")


if __name__ == "__main__":
    main(sys.argv[1])
