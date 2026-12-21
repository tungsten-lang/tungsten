#!/usr/bin/env python3
"""Check length comparisons against all three-state directed graphs."""

from itertools import product
from pathlib import Path
import re
import subprocess
import sys
import tempfile


STATES = range(3)
FORKS = ["none", "locally_confluent", "confluent", "diamond", "deterministic"]
STOPS = ["none", "weakly_normalizing", "terminating"]
GOALS = ["m = n", "m ≤ n", "n ≤ m"]


def graph(mask):
    return [{y for y in STATES if mask & (1 << (3 * x + y))} for x in STATES]


def walk(edges, start, n):
    row = {start}
    for _ in range(n):
        row = {z for y in row for z in edges[y]}
    return row


def laws(edges):
    paths = [set.union(*(walk(edges, x, n) for n in STATES)) for x in STATES]
    sinks = {x for x in STATES if not edges[x]}

    def joins(rows, targets):
        return all(y == z or targets[y] & targets[z]
                   for row in rows for y, z in product(row, repeat=2))

    return {"none": True,
            "deterministic": all(len(row) <= 1 for row in edges),
            "diamond": joins(edges, edges),
            "locally_confluent": joins(edges, paths),
            "confluent": joins(paths, paths),
            "weakly_normalizing": all(row & sinks for row in paths),
            "terminating": all(not walk(edges, x, 3) for x in STATES)}


def examples():
    for mask in range(512):
        edges = graph(mask)
        facts = laws(edges)
        rows = [(x, m, n, y, z) for x, m, n in product(STATES, repeat=3)
                for y in walk(edges, x, m) for z in walk(edges, x, n)]
        yield facts, edges, rows


def claim(fork, stop, shared, ty, tz, goal):
    end = "y" if shared else "z"
    parts = ["(R : α → α → Prop)", "(x y : α)" if shared else "(x y z : α)", "(m n : ℕ)"]
    if fork == "deterministic":
        parts.append("(det : ∀ a b c, R a b → R a c → b = c)")
    elif fork != "none":
        parts.append(f"(d : relation.{fork} R)")
    if stop != "none":
        parts.append(f"(stop : relation.{stop} R)")
    parts.extend(["(a : relation.steps R m x y)", f"(b : relation.steps R n x {end})"])
    if ty:
        parts.append("(ty : ∀ u, ¬R y u)")
    if tz:
        parts.append("(tz : ∀ u, ¬R z u)")
    return " ".join(parts) + " : " + goal


def holds(goal, m, n):
    return {"m = n": m == n, "m ≤ n": m <= n, "n ≤ m": n <= m}[goal]


def cases():
    # Finite models can refute a claim. The kernel must prove every
    # claim which survives enumeration for arbitrary state types.
    graphs = list(examples())
    for fork, stop, shared, ty, tz, goal in product(FORKS, STOPS, range(2), range(2), range(2), GOALS):
        if shared and tz:
            continue
        bad = any(not holds(goal, m, n)
                  for facts, edges, rows in graphs if facts[fork] and facts[stop]
                  for x, m, n, y, z in rows
                  if (not shared or y == z) and (not ty or not edges[y]) and (not tz or not edges[z]))
        yield claim(fork, stop, shared, ty, tz, goal), not bad


def verify_model(statement, arcs, assignments):
    edges = [set() for _ in STATES]
    for arc in arcs.split(", "):
        u, v = map(int, arc.split("→"))
        assert u in STATES and v in STATES
        edges[u].add(v)
    env = {k: int(v) for k, v in (item.split("=") for item in assignments.split(", "))}
    predicates = laws(edges)
    for name in FORKS + STOPS:
        if f"relation.{name} R" in statement or (name == "deterministic" and "(det :" in statement):
            assert predicates[name], (name, statement)
    second = "z" if "steps R n x z" in statement else "y"
    assert env["y"] in walk(edges, env["x"], env["m"])
    assert env[second] in walk(edges, env["x"], env["n"])
    for end in "yz":
        if f"(t{end} :" in statement:
            assert not edges[env[end]]
    assert not holds(statement.rsplit(" : ", 1)[1], env["m"], env["n"])


def check(binary):
    rows = list(cases())
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "lengths.sat"
        path.write_text("import descent\n" + "".join(
            f"+ row{i} {goal} := by auto\n" for i, (goal, _) in enumerate(rows)))
        result = subprocess.run([binary, "check", "--no-cache", "--audit", str(path)],
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    log = result.stdout
    yes = set(map(int, re.findall(r"^✓ row(\d+) :", log, re.M)))
    no = set(map(int, re.findall(r"\(theorem row(\d+)\): [^\n]*auto failed", log)))
    reports = {int(i): (arcs, env) for i, arcs, env in re.findall(
        r"\(theorem row(\d+)\): [^\n]*auto failed\n\s+counterexample: R = \{([^}]*)\}, ([^\n]+)", log)}
    for i, (goal, valid) in enumerate(rows):
        if (i in yes, i in no) != (valid, not valid):
            raise AssertionError(f"row{i} expected {valid}: {goal}\n{log[-600:]}")
        if not valid:
            verify_model(goal, *reports[i])
    if result.returncode != 1 or log.count("✗") != len(no) or set(reports) != no:
        raise AssertionError(log[-600:])
    print(f"{len(yes)} goals proved, {len(no)} counterexamples verified")


if __name__ == "__main__":
    check(sys.argv[1])
