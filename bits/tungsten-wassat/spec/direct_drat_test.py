#!/usr/bin/env python3
"""Generate small proofs with the Wassat CLI and independently replay each one."""
import argparse
from itertools import combinations, product
import os
from pathlib import Path
import subprocess
import tempfile


def matching(open_case):
    rows = [[10, 11], [-10, 12], [-11, 12], [-13]]
    # The three vertices are visible only after resolution and propagation.
    for edges in ([1, 2, 3, 4, 5, 6], [1, 2, 3, 7, 8, 9], [4, 5, 6, 7, 8, 9]):
        rows.append([-12, 13, *edges])
        for a, b in combinations(edges, 2):
            if open_case and (a, b) == (1, 4):
                continue
            wire = 14 + len(rows)
            rows.extend([[-a, wire], [-wire, -b]])
    return rows


def hall(open_case):
    rows = [[3 * i + j for j in range(1, 4)] for i in range(4)]
    return rows + [[-a, -b] for col in zip(*rows) for a, b in combinations(col, 2)
                   if not (open_case and (a, b) == (1, 4))]


def balance(open_case):
    # Three rows against two columns, with both sides exact-one.
    groups = [[1, 2], [3, 4], [5, 6], [1, 3, 5], [2, 4, 6]]
    return groups + [[-a, -b] for row in groups for a, b in combinations(row, 2)
                     if not (open_case and (a, b) == (1, 3))]


def residue(open_case):
    # The four degree-three parity checks of a tetrahedron.
    rows = []
    for i, xs in enumerate(((1, 2, 3), (1, 4, 5), (2, 4, 6), (3, 5, 6))):
        for bits in product((0, 1), repeat=3):
            if sum(bits) % 2 != (i == 0 and not open_case):
                rows.append([-x if bit else x for x, bit in zip(xs, bits)])
    return rows


def threshold(open_case):
    # The diagram requires at least three of four inputs.
    rows = [[-3, -4]] if open_case else [[-1, -2], [-3, -4]]
    return rows + [[1, 2, 3, 4], [-6, 1], [-6, 2], [-7, -2, -1], [-7, 2, 1],
                   [-8, 6], [-8, 3], [-9, 3, 6], [-9, -3, 7],
                   [-5, 4, 8], [-5, -4, 9], [5]]


def resource(open_case):
    # Three choices, four relays, two shared colors. Permute signs
    # and reverse alternate color lists to require reconstruction.
    picks = [list(range(j, j+4)) for j in (1, 5, 9)]
    rows = list(picks)
    for j, column in enumerate(zip(*picks)):
        r = 13+j
        rows.extend([[-x, r] for x in column])
        rows.extend([[-a, -b] for a, b in combinations(column, 2)])
        a, b = 17+2*j, 18+2*j
        rows.append([-r, a, b] if j % 2 else [b, -r, a])
        for k in range(j):
            for color in range(2):
                if not (open_case and (j, k, color) == (1, 0, 0)):
                    rows.append([-r, -13-k, -a-color, -17-2*k-color])
    return [[-x if x % 3 == 0 else x for x in row] for row in rows]


def slot(open_case):
    rows = []
    for s in range(4):
        x, y = 17 + 2*s, 18 + 2*s
        rows.extend([[-x, -s-1], [-y, -s-1]] + [[-x, -y, -s-1]]*5 + [[25]])
    for i in range(4):
        base = 4*i + 1
        rows.append(list(range(base, base+4)))
        if i:
            for s in range(4):
                if not open_case:
                    rows.append([-s-1, -base-(s+1)%4])
                for k in range(2):
                    pin = 17 + 2*s + k
                    rows.append([-base-s, pin if i & (1 << k) else -pin])
    return rows


def window(open_case):
    # Compare (a & b) & c with a & (b & c), or with a & b.
    rows = []
    for y, a, b in ((4, 1, 2), (5, 2, 3), (6, 4, 3), (7, 1, 5)):
        rows.extend([[-y, a], [-y, b], [y, -a, -b]])
    other = 4 if open_case else 7
    return rows + [[-8, 6], [-8, -other], [-9, -6], [-9, other], [10, 8, 9], [-10]]


def mux(open_case):
    rows = [[1], [-9, 5, -6], [-9, -5, 6], [9, 5, 6], [9, -5, -6]]

    def gate(v, a, b):
        rows.extend([[-a, -b, v], [-v, a], [-v, b]])

    for v, args in enumerate([(4, -7), (-4, -8), (-10, -11), (3, -12), (-3, -7),
                              (-13, -14), (2, -15)], 10):
        gate(v, *args)
    rows.append([-16])
    for v in range(17, 24):
        g = 2 if v < 22 else 9
        gate(v, g if v % 2 == 0 else -g, -7 if v < 22 else -8)
        rows.append([-v])
    gate(24, 2, 3)
    gate(25, 4, 9)
    gate(26, 24 if open_case else 7, 25 if open_case else 8)
    return rows + [[26 if open_case else -26]]


def twins(open_case):
    # Duplicate both colors of each vertex in a triangle, alternating signs.
    rows = [[a, -a-1, a+2, -a-3] for a in (1, 5, 9)]
    rows.append([1, 5, 9, -10])
    for r in range(3):
        for i in range(4):
            for j in range(4):
                if i // 2 == j // 2 and not (open_case and (r, i, j) == (0, 1, 0)):
                    rows.append([-rows[r][i], -rows[(r+1) % 3][j]])
    return rows


def block(open_case):
    # Match the rows of two blocks and prescribe their half parities.
    rows, rules = [], []
    for base, odd in [(1, not open_case), (17, False)]:
        rows.extend([list(range(base, base+4)), list(range(base+4, base+8)), list(range(base+8, base+16))])
        rules.extend([[-base-j, -base-4-j] for j in range(4)])
        for v in rows[-1]:
            for j in range(4):
                if ((v-base) % 2 ^ (j % 2 & odd)) != j // 2:
                    rules.extend([[-v, -base-j], [-v, -base-4-j]])
    return rows + rules + [[-i, -j-16] for start in (1, 5) for i in range(start, start+4)
                           for j in range(start, start+4) if i != j]


def mixed(open_case):
    return [[1], [-4, 2, 3], [-4, -2, -3], [-5, 2, -3], [-5, -2, 3],
            [5, 2, 3], [5, -2, -3], [-6, 4], [-6, -5 if open_case else 5], [6]]


def bdd(open_case):
    return [[1], [-2, 3, 4], [-4, 2], [-4, -3], [-6, 2, -1], [-6, -2, -3],
            [6, 2, 1], [6, -2, 3], [-7, 4, 6], [-7, -4, -6], [7, -4, 6], [7, 4, -6],
            [-7 if open_case else 7]]


def teacher(open_case):
    # Two teachers, three days and four periods per day. A course
    # needs two lessons on distinct days with the same teacher.
    ids = iter(range(1, 10000))
    working = [[next(ids) for _ in range(3)] for _ in range(2)]
    courses, rows = [], []
    for _ in range(12 if open_case else 13):
        choice = [next(ids), next(ids)]
        rows.extend([choice, [-choice[0], -choice[1]]])
        slots = []
        for day in range(3):
            flag = next(ids)
            times = [next(ids) for _ in range(4)]
            slots.extend(times)
            rows.append([-flag, *times])
            rows.extend([[-a, -flag, working[t][day]] for t, a in enumerate(choice)])
            # At most one slot on this day, using a prefix OR.
            prefix = [next(ids) for _ in range(3)]
            for i, x in enumerate(times):
                rows.append([-x, flag])
                if i < 3:
                    rows.append([-x, prefix[i]])
                if i:
                    rows.append([-x, -prefix[i-1]])
                if 0 < i < 3:
                    rows.append([-flag, -prefix[i-1], prefix[i]])
        one, two = next(ids), next(ids)
        rows.extend([[-one, slots[0]], [-two]])
        for x in slots[1:]:
            a, b = next(ids), next(ids)
            rows.extend([[-a, one, x], [-b, two, x], [-b, one]])
            one, two = a, b
        rows.append([two])
        for other, periods in courses:
            for a, b in zip(choice, other):
                rows.extend([[-a, -b, -x, -y] for x, y in zip(slots, periods)])
        courses.append((choice, slots))
    return rows


def obligation(open_case):
    # Both open rows offer 2 and 3. Each witness can open a further
    # row whose only support conflicts with its own guard.
    rows = [[-i, -i-4] for i in range(1, 5)]
    rows += [[5], [8], [-5, 2, 3], [-8, 2, 3], [-6, 2], [-7, 3], [-2, 7]]
    return rows + ([] if open_case else [[-3, 6]])


def mycielski(open_case):
    # Two layers on an edge need four colors. The three bit labels
    # are related by XOR gates, with a complemented bit at vertex 0.
    n, edges = 2, [(0, 1)]
    for _ in range(2):
        edges += [(v, n+u) for u, v in edges] + [(u, n+v) for u, v in edges] + [(n+i, 2*n) for i in range(n)]
        n = 2*n+1
    rows, z = [], 3*n
    for u, v in edges:
        outputs = []
        for k in range(3):
            a, b = 3*u+k+1, 3*v+k+1
            z += 1
            rows.extend([[-z, a, b], [-z, -a, -b], [z, -a, b], [z, a, -b]])
            outputs.append(-z if 1 in (a, b) else z)
        rows.append(outputs)
    for v in range(n):
        for d in range(4 if open_case else 3, 8):
            raw = d ^ (v == 0)
            rows.append([(-1 if raw >> k & 1 else 1) * (3*v+k+1) for k in range(3)])
    return rows


def independent(open_case):
    # Demand four true vertices in two edges plus an isolated vertex.
    n, k = 5, 4
    rows = [[-1, -2]] + ([] if open_case else [[-3, -4]])
    prev = []
    v = n+1
    for x in range(1, n+1):
        states = list(range(v, v+min(x, k)+1))
        v += len(states)
        rows.append(states)
        rows.extend([[-a, -b] for a, b in combinations(states, 2)])
        if x == 1:
            rows.extend([[1, states[0]], [-1, states[1]]])
        for t, p in enumerate(prev):
            rows.extend([[-p, x, states[t]], [-states[t], x, p]])
            if t < k:
                rows.extend([[-p, -x, states[t+1]], [-states[t+1], -x, p]])
            else:
                rows.append([-p, -x])
        prev = states
    return rows + [[prev[k]]]


def path(open_case):
    # Each cell holds one value and requires support for adjacent values.
    # Repeating the first value would leave too few cells to finish.
    n = 4
    cells = [list(range(1+n*i, 1+n*(i+1))) for i in range(n)]
    rows = list(cells)
    for i, cell in enumerate(cells):
        rows.extend([[-a, -b] for a, b in combinations(cell, 2)])
        for v, x in enumerate(cell):
            for w in (v-1, v+1):
                if 0 <= w < n:
                    rows.append([-x] + [other[w] for j, other in enumerate(cells) if i != j])
    return rows + [[1], [6 if open_case else 5]]


def ramsey(open_case):
    # A five-cycle and its complement both avoid triangles. No coloring
    # survives on six vertices.
    vertices = range(5 if open_case else 6)
    edges = {e: i for i, e in enumerate(combinations(vertices, 2), 1)}
    return [[sign * edges[e] for e in combinations(triple, 2)]
            for sign in (1, -1) for triple in combinations(vertices, 3)]


def overlap(open_case):
    return [[-1, -2], [-3, -4], [1, 3], [1, 4], [2, 3]] + ([] if open_case else [[2, 4]])


def exercise(binary, checker, folder, fixture, arm=None):
    cnf, proof = folder / "test.cnf", folder / "test.drat"
    env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
    if arm:
        env["WASSAT_DRAT_ARM"] = arm
        cmd = [binary, cnf, "--sequential", "--drat", proof]
    else:
        name = "matching" if fixture is balance else fixture.__name__
        cmd = [binary, "certify", cnf, f"--{name}-drat", proof]
    for opened in (False, True):
        rows = fixture(opened)
        n = max(abs(x) for row in rows for x in row)
        cnf.write_text(f"p cnf {n} {len(rows)}\n" +
                       "".join(" ".join(map(str, row)) + " 0\n" for row in rows))
        r = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=20)
        if opened:
            # Reuse the destination to catch stale proofs on declined inputs.
            assert r.returncode == (10 if arm else 0) and not proof.exists(), (cmd, r)
        else:
            assert r.returncode == 20 and "s UNSATISFIABLE" in r.stdout.splitlines(), (cmd, r)
            replay = subprocess.run([checker, cnf, proof], text=True, capture_output=True, timeout=20)
            assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), (cmd, replay)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wassat", type=Path)
    parser.add_argument("drat_trim", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="wassat-drat-") as tmp:
        fixtures = (matching, hall, slot, window, mux, threshold, residue, resource, balance,
                    twins, block, mixed, bdd, overlap, ramsey, path, independent, mycielski, obligation, teacher)
        for fixture in fixtures:
            exercise(args.wassat.resolve(), args.drat_trim.resolve(), Path(tmp), fixture)
        for mode in ("light", "heavy"):
            exercise(args.wassat.resolve(), args.drat_trim.resolve(), Path(tmp), hall, mode)
    print(f"{len(fixtures)+2} verified DRAT proofs and {len(fixtures)+2} open controls")
