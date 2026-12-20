#!/usr/bin/env python3
"""Independent finite checks for invariants, representatives and separation."""

from itertools import product
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def models(edges):
    # Enumerate all assignments of two labels satisfying the edge equations.
    # Two labels suffice to separate any two disconnected components.
    for bits in product(range(2), repeat=4):
        label = dict(zip("xyab", bits))
        if all(label[u] == label[v] for u, v in edges):
            yield label


def cases():
    links = ["xa", "ay", "by", "bx", "ab", "ba", "ya"]
    for mask in range(1 << len(links)):
        edges = [edge for i, edge in enumerate(links) if mask & (1 << i)]
        labels = list(models(edges))
        facts = " ".join(f"(h{i} : {'reachable ' if i % 2 else ''}R {u} {v})"
                         for i, (u, v) in enumerate(edges))
        start = "(R : α → α → Prop) (x y a b : α)"
        keep = "(keep : ∀ i j, R i j → f i = f j)"
        same = all(m["x"] == m["y"] for m in labels)
        inv = f"{start} (f : α → β) {keep} {facts}"
        yield f"{inv} : f x = f y", same
        # A constant label on each component is realizable by adding a
        # fresh terminal below that component and mapping every state to it.
        land = "(land : ∀ i, reachable R i (f i))"
        done = "(done : ∀ i j, ¬R (f i) j)"
        norm = f"{start} (f : α → α) {land} {keep} {done} {facts}"
        yield f"{norm} : relation.joinable R x y", same

        # Skip inconsistent premises. A witness to failure can collapse
        # each label to a self-loop, so equal labels really do join.
        apart = [m for m in labels if m["a"] != m["b"]]
        if apart:
            valid = all(m["x"] != m["y"] for m in apart)
            yield f"{inv} (apart : f a ≠ f b) : ¬relation.joinable R x y", valid


def check(binary):
    rows = list(cases())
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "normalize.sat"
        path.write_text("import normalization\n" + "".join(
            f"+ row{i} {goal} := by auto\n" for i, (goal, _) in enumerate(rows)))
        result = subprocess.run([binary, "check", "--no-cache", "--audit", str(path)],
                                text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    log = result.stdout
    yes = set(map(int, re.findall(r"^✓ row(\d+) :", log, re.M)))
    no = set(map(int, re.findall(r"\(theorem row(\d+)\): [^\n]*auto failed", log)))
    reports = {int(i): (set(a.split(", ")), set(b.split(", "))) for i, a, b in re.findall(
        r"\(theorem row(\d+)\): [^\n]*auto failed\n\s+counterexample: [^\n]*A = \{([^}]*)\}, B = \{([^}]*)\}", log)}
    for i, (goal, valid) in enumerate(rows):
        if (i in yes, i in no) != (valid, not valid):
            raise AssertionError(f"row{i} expected {valid}: {goal}\n{log[-600:]}")
        if not valid:
            # Each side has a looping state with an edge to its own
            # sink. Check that both the premises and the denial hold.
            a, b = reports[i]
            assert a.isdisjoint(b) and {"x", "y"} <= a | b
            edges = re.findall(r"\(h\d+ : (?:reachable )?R (\w) (\w)\)", goal)
            assert all({u, v} <= a or {u, v} <= b for u, v in edges)
            if "(apart :" in goal:
                assert {"a", "b"} <= a | b and ("a" in a) != ("b" in a)
                assert ("x" in a) == ("y" in a)
            else:
                assert ("x" in a) != ("y" in a)
    if result.returncode != 1 or log.count("✗") != len(no) or set(reports) != no:
        raise AssertionError(log[-600:])
    print(f"{len(yes)} goals proved, {len(no)} counterexamples verified")


if __name__ == "__main__":
    check(sys.argv[1])
