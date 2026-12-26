#!/usr/bin/env python3
"""Exercise the decision and independent replay paths on small CNFs."""
from collections import defaultdict
from itertools import combinations, permutations
import os
from pathlib import Path
import random
import subprocess
import sys
import tempfile


def board(h):
    # Two pushes separated by two walks. A three-step plan is impossible.
    cells, boxes = 6, 2
    moves = [(0, 1, 0, 2), (1, 5, None, None), (5, 0, None, None), (0, 3, 1, 4)]
    first = len(moves)
    flags = first + cells*(boxes+1)
    clear = flags + 2*boxes
    end = clear + 2*cells
    initial = {first, first+cells+1, first+2*cells+3, flags+1, flags+3}
    initial.update(clear+2*i+int(i in (0, 1, 3)) for i in range(cells))
    arcs = defaultdict(list)
    for a, (u, v, box, w) in enumerate(moves):
        dest = v if box is None else w
        arcs[first+u, first+v].append(a)
        arcs[None, clear+2*u].append(a)
        arcs[clear+2*dest, clear+2*dest+1].append(a)
        if box is not None:
            start = first+cells*(box+1)
            arcs[start+v, start+w].append(a)
            arcs[None, flags+2*box].append(a)
    for x in range(first, end):
        arcs[x, x] = []

    def v(x, t):
        return 1+x*h+t

    rows = [[-v(k, h-1)] for k, (x, _) in enumerate(arcs, end) if x is not None and x not in initial]
    for t in reversed(range(h)):
        for x in range(first, end):
            rows.append([-v(x, t)] + [v(k, t) for k, (_, y) in enumerate(arcs, end) if y == x])
        for k, ((x, y), actions) in enumerate(arcs.items(), end):
            if x is not None and t+1 < h:
                rows.append([-v(k, t), v(x, t+1)])
            rows.append([-v(k, t), v(y, t)])
            if actions:
                rows.append([-v(k, t)] + [v(a, t) for a in actions])
                rows.extend([-v(a, t), v(k, t)] for a in actions)
        for start in (*range(first, flags, cells), *range(flags, end, 2)):
            width = cells if start < flags else 2
            rows.extend([-v(x, t), -v(y, t)] for x, y in combinations(range(start, start+width), 2))
    return rows + [[v(flags, 0)], [v(flags+2, 0)]]


def network(open_case, pins):
    # Negative and positive gate outputs, non-topological numbering,
    # and a fixed input. The last gate compares equivalent signals.
    rows = [[pins+4], [1]]

    def gate(v, x, y):
        rows.extend([[v, -x, -y], [-v, x], [-v, y]])

    # In the open case the only witness sets every pin, including
    # the first pin outside the 4096-valuation tile.
    prev = 4
    for i in range(5, pins+4):
        gate(pins+i, i, prev)
        prev = pins+i
    gate(-2, prev, pins+4)
    gate(3, pins+4, prev)
    # Assert the conjunction of opposite signals in the closed case.
    gate(1, -2 if open_case else 2, 3)
    random.Random(17).shuffle(rows)
    return rows


def elimination(closed):
    # For K9 a centroid fork has three parts of size at most four.
    # Its crossing edges need at least five cover vertices. Without
    # the incident-pair obligations all forward arcs can be false.
    m = 9
    edges = list(combinations(range(m), 2))
    n = len(edges)
    pairs = list(combinations(range(n), 2))
    arc = len(pairs)+1
    first = arc+n*n
    order, rows = {}, []

    def a(i, j):
        return arc+i*n+j

    for rank, (i, j) in enumerate(pairs, 1):
        order[i, j], order[j, i] = rank, -rank
        rows.extend([[-a(j, i), -a(i, j)], [-rank, -a(j, i)], [rank, -a(i, j)]])
    for i, j, k in permutations(range(n), 3):
        rows.append([-order[i, j], -order[j, k], order[i, k]])
        rows.append([-a(i, j), -a(i, k), a(j, k), a(k, j)])
    if closed:
        for i, j in pairs:
            if set(edges[i]) & set(edges[j]):
                rows.extend([[order[i, j], a(j, i)], [-order[i, j], a(i, j)]])
    rows.append([-a(0, 0)])
    carry, start, stop = [], [], []
    wire = first+n*m+n*(n-1)
    for i in range(n):
        base = first+i*m
        rows.append([base+x for x in edges[i]])
        rows.extend([-a(i, j), *(base+x for x in e)] for j, e in enumerate(edges) if j != i)
        prev = []
        for x in range(base, base+m):
            if len(prev) == 4:
                stop.append([-x, -prev[3]])
            if x == base+m-1:
                break
            curr = list(range(wire, wire+min(x-base+1, 4)))
            wire += len(curr)
            start.append([-x, curr[0]])
            carry.extend([-u, v] for u, v in zip(prev, curr))
            carry.extend([-u, v, -x] for u, v in zip(prev, curr[1:]))
            prev = curr
    return rows+carry+start+stop


def ordered(open_case):
    # Equivalent products on permuted inputs. Omitting the reverse
    # implication of gate 5 permits them to disagree.
    rows = [[1], [-4, 2], [-4, 3], [4, -2, -3], [-5, 3], [-5, 2]]
    if not open_case:
        rows.append([5, -3, -2])
    return rows + [[-6, -4, 5], [-6, 4, -5], [6, -4, -5], [6, 4, 5], [7, -6, -1], [-7]]


def check_project(solver, checker, path):
    # Three unit jobs compete for two slots. Positive budget roots
    # have negative child references, with children numbered last.
    rows = [[1], [-23, -36], [36, -34], [34], [-26, -37], [37, -35], [35]]
    for i in range(3):
        m = 23+3*i
        rows.append([m, m+1, m+2])
        for k in range(3):
            a = 5+6*i+2*k
            rows.extend([[-m-k, -m-(k+1)%3], [a, -m-k, -2-i], [a+1, -m-k, 2+i]])
            for b in range(5, 5+6*i, 2):
                rows.extend([[-a, -b, -32], [-a-1, -b-1, -33]])
    rows.extend([[32], [33]])
    write_cnf(path, rows)
    proof = path.with_suffix(".project")
    result = subprocess.run([solver, "certify", path, "--project", proof],
                            capture_output=True, text=True, timeout=15)
    assert result.returncode == 20, result

    def replay(valid):
        r = subprocess.run([checker, path, proof], capture_output=True, text=True, timeout=15)
        assert (r.returncode == 0 and "s VERIFIED UNSAT" in r.stdout) == valid, r

    replay(True)
    original = proof.read_text().splitlines()
    assert original[0].startswith("project 1 ")
    compact = "\n".join(original[:-2]).replace("project 1 ", "project 2 ", 1)+"\n"
    proof.write_text(compact)
    replay(True)
    proof.write_text(compact+"1\n")
    replay(False)
    proof.write_text(compact)
    # Delete one exclusion so a simultaneous pair becomes legal.
    rows.remove([-22, -16, -33])
    write_cnf(path, rows)
    replay(False)


def write_cnf(path, rows):
    nv = max(abs(x) for r in rows for x in r)
    path.write_text(f"p cnf {nv} {len(rows)}\n" + "".join(" ".join(map(str, r))+" 0\n" for r in rows))


def run(solver, checker, path, lane, rows, closed):
    write_cnf(path, rows)
    env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
    env["WASSAT_LONG_SEARCH"] = "1"
    result = subprocess.run([solver, path, "--fast", "--sequential"], env=env,
                            capture_output=True, text=True, timeout=15)
    check = subprocess.run([*checker, path], capture_output=True, text=True, timeout=15)
    if closed:
        assert result.returncode == 20 and f"c lane: {lane}" in result.stdout.splitlines(), result
        assert check.returncode == 0 and "s VERIFIED UNSAT" in check.stdout, check
    else:
        assert result.returncode == 10 and "s SATISFIABLE" in result.stdout, result
        assert check.returncode != 0, check


if __name__ == "__main__":
    solver, box_check, net_check, project_check, lut_check = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "case.cnf"
        check_project(solver, project_check, path)
        for closed in (True, False):
            run(solver, [box_check], path, "box_plan", board(3 if closed else 4), closed)
            for count in (1, 6, 13):
                run(solver, [net_check], path, "and_network", network(not closed, count), closed)
            run(solver, [lut_check], path, "lut_ordered", ordered(not closed), closed)
            edge_check = Path(__file__).resolve().parents[1] / "competition/check_edge_cover.py"
            run(solver, [sys.executable, edge_check], path, "edge_cover_tree", elimination(closed), closed)
    print("6 bounds, 6 satisfiable controls and both project certificate formats verified")
