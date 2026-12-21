#!/usr/bin/env python3
"""Check exact-length paths and reported endpoints on every three-state graph."""

from itertools import product
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def graphs():
    pairs = list(product("abc", repeat=2))
    for mask in range(1 << len(pairs)):
        arcs = [edge for i, edge in enumerate(pairs) if mask & (1 << i)]
        facts = "".join(f" (h{x}{y} : R {x} {y})" for x, y in arcs)
        args = f"(R : α → α → Prop) (a b c : α){facts}"
        # Direct enumeration stops after five edges. This deliberately
        # counts walks that pass through a vertex more than once.
        front = {"a"}
        for n in range(6):
            goal = ("relation.steps R 0 a b", "relation.steps R 1 a c",
                    "relation.steps R 2 a b", "relation.steps R 3 a a",
                    "relation.has_path R 4 a", "relation.steps R 5 a c")[n]
            valid = bool(front) if n == 4 else goal[-1] in front
            edges = ", ".join(f"{x}→{y}" for x, y in arcs)
            ends = ", ".join(sorted(front))
            report = f"R = {{{edges}}}, steps(a, {n}) = {{{ends}}}"
            yield f"{args} : {goal}", valid, report
            front = {v for u, v in arcs if u in front}


def cases():
    for claim, valid, _ in graphs():
        yield claim, valid


def check(binary):
    rows = list(graphs())
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "counted.sat"
        path.write_text("import counted_paths\n" + "".join(
            f"+ row{i} {goal} := by auto\n" for i, (goal, _, _) in enumerate(rows)))
        result = subprocess.run([binary, "check", "--no-cache", "--audit", str(path)],
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    log = result.stdout
    yes = set(map(int, re.findall(r"^✓ row(\d+) :", log, re.M)))
    reports = {int(i): model for i, model in re.findall(
        r"\(theorem row(\d+)\): [^\n]*auto failed\n\s+counterexample: ([^\n]+)", log)}
    for i, (goal, valid, model) in enumerate(rows):
        if (i in yes, reports.get(i)) != (valid, None if valid else model):
            raise AssertionError(f"row{i} expected {valid}: {goal}\n{reports.get(i)}\n{log[-360:]}")
    if result.returncode != 1 or log.count("✗") != len(reports):
        raise AssertionError(log[-600:])
    print(f"{len(yes)} goals proved, {len(reports)} counterexamples verified")


if __name__ == "__main__":
    check(sys.argv[1])
