#!/usr/bin/env python3
"""Check common descendants and conversions against finite graph closure."""

from itertools import combinations
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def graphs(edges):
    for mask in range(1 << len(edges)):
        yield [edge for bit, edge in enumerate(edges) if mask & (1 << bit)]


def meets(edges, undirected):
    paths = {v: {v} for v in "yzab"}
    for x, y in edges:
        paths[x].add(y)
        if undirected:
            paths[y].add(x)
    for k in paths:
        for row in paths.values():
            if k in row:
                row.update(paths[k])
    return bool(paths["y"] & paths["z"])


def claim(edges, premise):
    facts = [f"(e{i} : {'reachable ' if i % 2 else ''}R {x} {y})"
             for i, (x, y) in enumerate(edges)]
    return " ".join(["(R : α → α → Prop) (y z a b : α)", *premise, *facts,
                     ": ∃ u, reachable R y u ∧ reachable R z u"])


def cases():
    # With just positive facts, the graph itself witnesses any failure.
    # Under a diamond, joinability is connectivity. Disconnected pairs
    # are separated by collapsing each component to a distinct self-loop.
    links = ["ya", "ay", "zb", "bz", "ab", "ba", "yb", "za"]
    for edges in graphs(links):
        yield claim(edges, []), meets(edges, False)
        diamond = "(square : ∀ x y z, R x y → R x z → y = z ∨ (∃ u, R y u ∧ R z u))"
        yield claim(edges, [diamond]), meets(edges, True)

    # All acyclic graphs in this order admit a decreasing rank. Adding
    # a fresh sink below each component makes them locally confluent
    # without connecting any previously disconnected pair.
    local = "(local : ∀ x y z, R x y → R x z → ∃ u, reachable R y u ∧ reachable R z u)"
    for edges in graphs(list(combinations("ayzb", 2))):
        for evidence in [["(wf : relation.terminating R)"],
                         ["(p : α → ℕ)", "(down : ∀ a b, R a b → p b < p a)"]]:
            yield claim(edges, [local, *evidence]), meets(edges, True)


def check_model(goal, model):
    """Reconstruct the reported graph, two loops or two finite chains."""
    edges = re.findall(r"\(e\d+ : (?:reachable )?R (\w) (\w)\)", goal)
    fields = [set(field.split(", ")) if field else set() for field in re.findall(r"\{([^}]*)\}", model)]
    if "(square :" not in goal and "(local :" not in goal:
        arcs, left, right = fields
        assert arcs == {f"{x}→{y}" for x, y in edges}
        assert "y" in left and "z" in right and left.isdisjoint(right)
        for side in (left, right):
            assert all(x not in side or y in side for x, y in edges)
        return
    a, b = fields[:2]
    assert "y" in a and "z" in b and a.isdisjoint(b)
    assert all({x, y} <= a or {x, y} <= b for x, y in edges)
    if "(square :" in goal:
        assert "only self-loops" in model and len(fields) == 2
        return
    # States are (side, height). All edges of the model go to smaller
    # heights on the same side, so each side has a unique minimum.
    height = {v: int(n) for v, n in (entry.split("=") for entry in fields[2])}
    assert set(height) == a | b and min(height.values()) >= 0
    assert all(height[x] > height[y] for x, y in edges)


def check(binary):
    rows = list(cases())
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "joins.sat"
        path.write_text("import confluence\n" + "".join(
            f"+ row{i} {goal} := by auto\n" for i, (goal, _) in enumerate(rows)))
        result = subprocess.run([binary, "check", "--audit", "--no-cache", str(path)],
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    log = result.stdout
    yes = set(map(int, re.findall(r"^✓ row(\d+) :", log, re.M)))
    no = set(map(int, re.findall(r"\(theorem row(\d+)\): [^\n]*auto failed", log)))
    models = {int(i): model for i, model in re.findall(
        r"\(theorem row(\d+)\): [^\n]*auto failed\n\s+counterexample: no common descendant, (.*)", log)}
    for i, (goal, valid) in enumerate(rows):
        if (i in yes, i in no) != (valid, not valid):
            raise AssertionError(f"row{i} expected {valid}: {goal}\n{log[-600:]}")
        if not valid:
            check_model(goal, models[i])
    if result.returncode != 1 or log.count("✗") != len(no) or set(models) != no:
        raise AssertionError(log[-600:])
    print(f"{len(yes)} joins proved, {len(no)} counterexamples verified")


if __name__ == "__main__":
    check(sys.argv[1])
