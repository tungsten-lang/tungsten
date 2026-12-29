#!/usr/bin/env python3
"""Generate small proofs with the Wassat CLI and independently replay each one."""
import argparse
import gzip
from itertools import combinations, count, product
import os
from pathlib import Path
import subprocess
import tempfile


def color(open_case):
    # The full interval is symmetric. A certificate must also cover
    # the reflected choices skipped by the decision-only search.
    n = 57 if open_case else 58
    return [[sign * (start + j * step) for j in range(width)]
            for width, sign in ((3, 1), (8, -1))
            for step in range(1, n)
            for start in range(1, n + 1 - (width - 1) * step)]


def reversed_color(open_case):
    # At most three true and four false variables. Exercise the
    # opposite polarity with quadruple exclusions.
    vertices = range(1, 8 if open_case else 9)
    return [[-x for x in c] for c in combinations(vertices, 4)] + list(combinations(vertices, 5))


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


def partial_hall(open_case):
    # The first three rows share two resources. The fourth has two
    # private resources, so the total number of groups is sufficient.
    rows = [[1, 2, 3], [4, 5, 6], [7, 8, 9], [10, 11]]
    groups = [[1, 2, 4, 7], [3, 5, 6, 8, 9]]
    return rows + [[-x, -y] for g in groups for x, y in combinations(g, 2)
                   if not (open_case and (x, y) == (1, 4))]


def binary_hall(open_case):
    # Interleaved blocks, scrambled literals, different domains. Deleting
    # one mutex lets the middle two rows share code 3.
    domains = [{3, 6}, {1, 3, 6}, {1, 3}, {1, 6}]

    def forbid(i, code):
        return [(1 + i + 4*j) * (-1 if code & (1 << j) else 1) for j in (2, 0, 1)]

    rows = [forbid(i, c) for i, domain in enumerate(domains) for c in range(8) if c not in domain]
    return rows + [forbid(i, c) + forbid(j, c) for i, j in combinations(range(4), 2)
                   for c in sorted(domains[i] & domains[j]) if not (open_case and (i, j, c) == (1, 2, 3))]


def empty_binary_domain(open_case):
    # The second block stays free to take a different value.
    rows = [[1, 2], [1, -2], [-1, 2], [-1, -2], [3, 4], [1, 2, 3, 4]]
    if open_case:
        rows[3] = [1, 2]
    return rows + [[5, 6]]


def round_robin(open_case):
    # Four teams, two halves of three dates. Remove the overflow
    # prohibition to allow the four unavoidable breaks.
    rows = []
    for i, j in combinations(range(4), 2):
        for h in range(2):
            pair = []
            for d in range(3*h, 3*h+3):
                a, b = 73 + 6*i + d, 73 + 6*j + d
                x, y = 1 + 6*(3*i+j-1) + d, 1 + 6*(3*j+i) + d
                rows.extend([[-x, a], [-x, -b], [-y, b], [-y, -a]])
                pair.extend([x, y])
            rows.append(pair)
    for i in range(20):
        a = 73 + i + i//5
        rows.extend([[97+i, a+1, a], [97+i, -a-1, -a]])
    # Merge in threes across team boundaries, truncating at four.
    fresh = count(117)
    groups = [[97+i] for i in range(20)]
    while len(groups) > 1:
        children = groups[:3]
        merged = [next(fresh) for _ in range(min(4, sum(map(len, children))))]
        for split in product(*(range(len(g)+1) for g in children)):
            if 1 <= sum(split) <= 4:
                rows.append([-g[t-1] for g, t in zip(children, split) if t] + [merged[sum(split)-1]])
        groups = groups[3:] + [merged]
    if not open_case:
        rows.append([-groups[0][-1]])
    return rows


def triple_capacity(open_case):
    # Each sign permits two choices among five. Keep the row count
    # constant when a duplicate replaces one necessary exclusion.
    rows = [[s * x for x in triple] for s in (1, -1) for triple in combinations(range(1, 6), 3)]
    if open_case:
        rows[-1] = rows[-2]
    return rows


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


def resource(open_case, n=4):
    # Three choices, n relays, two shared colors. Permute signs
    # and reverse alternate color lists to require reconstruction.
    picks = [list(range(j*n+1, (j+1)*n+1)) for j in range(3)]
    relay, token = 3*n+1, 4*n+1
    rows = list(picks)
    for j, column in enumerate(zip(*picks)):
        r = relay+j
        rows.extend([[-x, r] for x in column])
        rows.extend([[-a, -b] for a, b in combinations(column, 2)])
        a, b = token+2*j, token+2*j+1
        rows.append([-r, a, b] if j % 2 else [b, -r, a])
        for k in range(j):
            for color in range(2):
                if not (open_case and (j, k, color) == (1, 0, 0)):
                    rows.append([-r, -relay-k, -a-color, -token-2*k-color])
    return [[-x if x % 3 == 0 else x for x in row] for row in rows]


def wide_resource(open_case):
    return resource(open_case, 129)


def slot(open_case, n=4):
    # Each slot has a binary selector for its row. On every branch
    # of row one, the next column is unavailable to every other row.
    rows = []
    width = (n-1).bit_length()
    top = n*n+width*n
    for s in range(n):
        pins = [n*n+width*s+k+1 for k in range(width)]
        rows.extend([[-v, -s-1] for v in pins])
        rows.extend([[-v for v in pins]+[-s-1]]*5+[[top+1]])
    for i in range(n):
        base = n*i+1
        rows.append(list(range(base, base+n)))
        if i:
            for s in range(n):
                if not open_case:
                    rows.append([-s-1, -base-(s+1)%n])
                for k in range(width):
                    pin = n*n + width*s + k + 1
                    rows.append([-base-s, pin if i & (1 << k) else -pin])
    return rows


def shared_slots(open_case):
    return slot(open_case, 16)


def tight_slots(open_case):
    # After the first choice, thirteen rows have only thirteen slots.
    # Matching forces the two outsiders into the two remaining slots.
    # Vary the outsiders so the proof has to select different row sets.
    n = 16
    rows = slot(True, n)
    for s in range(n):
        a, b = 1 + s % (n-2), n-1
        x, y = (s+1) % n, (s+2) % n
        for i in range(1, n):
            if i not in (a, b):
                rows.append([-s-1, -n*i-x-1])
            if i != a:
                rows.append([-s-1, -n*i-y-1])
        if not open_case:
            rows.append([-s-1, -n*a-y-1, -n*b-x-1])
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


def paired_cover(open_case):
    # Each cycle selects one of two opposite pairs of groups. Swapping
    # two groups in the other cycle rules out both orientations.
    rows = []
    labels = [[1, 2, 3], [4, 5], [6, 7], [8, 9, 10]]
    for order in ((0, 1, 2, 3), (0, 1, 2, 3) if open_case else (0, 1, 3, 2)):
        groups = [labels[i] for i in order]
        rows.extend(groups[i-1] + groups[i] for i in range(4))
    pairs = {tuple(sorted((-a, -b))) for row in rows for a, b in combinations(row, 2)}
    return rows + sorted(pairs)


def local(open_case):
    # Even parity with wires 1 and 4 equal forces wires 2 and 3 equal.
    rows = [[a, b, c, d] for a, b, c, d in product((1, -1), (2, -2), (3, -3), (4, -4))
            if a*b*c*d < 0]
    return rows + [[-1, 4], [1, -4], [2, 3], [-2, 3 if open_case else -3]]


def obligation(open_case):
    # Both open rows offer 2 and 3. Each witness can open a further
    # row whose only support conflicts with its own guard.
    rows = [[-i, -i-4] for i in range(1, 5)]
    rows += [[5], [8], [-5, 2, 3], [-8, 2, 3], [-6, 2], [-7, 3], [-2, 7]]
    return rows + ([] if open_case else [[-3, 6]])


def empty_obligation(open_case):
    # A required row has no witnesses. Emit one empty clause.
    return [[-1, -3], [-2, -4], [-3], [-4, 2]] + ([] if open_case else [[3]])


def dead_guard(open_case):
    # Witness 1 needs guard 7. Guard 10 rules out one support, and
    # guard 9 loses its last support when witness 2 is excluded.
    rows = [[-i, -i-5] for i in range(1, 6)]
    rows += [[-6, 5], [-7, 3, 4], [-8, 5], [-9, 2, 5] if open_case else [-9, 2],
             [-10], [1], [-1, 7], [-3, 10], [-4, 9], [-1, -2]]
    return rows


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
    rows = [[-1, -2]] + ([] if open_case else [[-3, -4]])
    return exact_count(rows, 5, 4)


def subset_packing(points, demand):
    n = 1 << points
    rows = [[-1-a, -1-b] for a, b in combinations(range(n), 2)
            if (a ^ b).bit_count() == 1 or
            ((a ^ b).bit_count() == 2 and a.bit_count() == b.bit_count())]
    return exact_count(rows, n, demand)


def subset_layers(open_case):
    rows = subset_packing(5, 7)
    if open_case:
        # Without this insertion edge a seventh vertex fits.
        rows.remove([-1, -2])
    return rows


def exact_count(rows, n, k):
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


def sparse_ramsey(open_case):
    # A cycle on eight vertices with opposite vertices joined avoids
    # triangles and independent four-sets. Nine vertices are impossible.
    vertices = range(8 if open_case else 9)
    edges = {e: i for i, e in enumerate(combinations(vertices, 2), 1)}
    return [[sign * edges[e] for e in combinations(group, 2)]
            for sign, size in ((1, 3), (-1, 4)) for group in combinations(vertices, size)]


def sum_counts(open_case):
    rows = []
    for x in (1, 5):
        y, a, b = x + 1, x + 2, x + 3
        rows.extend([[-a, x, y], [b, -x], [a, -b, y], [-a, -b, x], [a, b, -y]])
    rows.extend([[1, 2], [1, -2], [5, 6], [5, -6], [-1, -2], [-5, -6]])
    return rows + [[9, -3, -4]] + ([] if open_case else [[-9, -7]])


def mdd(open_case):
    # Jobs weigh nine in total. A second bin of size five allows
    # (3+1, 2+2+1). Skip a suffix whenever all its jobs fit.
    weights = (3, 2, 2, 1, 1)
    rows = [[2*i+1, 2*i+2] for i in range(len(weights))]
    todo = [(1, 0, 4), (2, 0, 5 if open_case else 4)]
    ids = {key: 11+i for i, key in enumerate(todo)}
    rows.extend([[11], [12]])
    for key in todo:
        machine, i, space = key
        x = 2*i + machine
        for take in (0, 1):
            left = space - take*weights[i]
            if left < 0:
                child = 100
            elif left >= sum(weights[i+1:]):
                child = 101
            else:
                state = machine, i+1, left
                if state not in ids:
                    ids[state] = 11+len(ids)
                    todo.append(state)
                child = ids[state]
            rows.append([-ids[key], -x if take else x, child])
    return rows + [[-100], [101]]


def quota(open_case):
    # Select one item covering two rows. Only the open case has an overlap.
    rows = []
    for offset, group in ((4, (1, 2)), (8, (2, 4) if open_case else (3, 4))):
        for x in range(1, 5):
            y = x + offset
            rows.extend([[-x, y if x in group else -y], [x, -y]])
    root = 13
    for xs, k in (([-1, -2, -3, -4], 3), ([1, 2, 3, 4], 1),
                  ([-5, -6, -7, -8], 3), ([-9, -10, -11, -12], 3)):
        rows.append([root, -xs[0]])
        rows.extend([[-root-j] for j in range(1, k)])
        for x in xs[1:-1]:
            head = root + k
            rows.extend([[head, -x], [-root, head]])
            for j in range(1, k):
                rows.extend([[-x, -root-j+1, head+j], [-root-j, head+j]])
            rows.append([-x, -head+1])
            root = head
        root += k
        rows.append([-xs[-1], -root+1])
    return rows


def adder(open_case):
    # Two reductions of the same four products. One starts with
    # two half adders, the other starts with a full adder.
    rows = []
    n = 16

    def both(x, y):
        nonlocal n
        n += 1
        rows.extend([[n, -x, -y], [-n, x], [-n, y]])
        return n

    def half(x, y):
        return -both(-both(x, -y), -both(-x, y)), both(x, y)

    def full(x, y, z):
        s, c = half(x, y)
        t, d = half(s, z)
        return t, -both(-c, -d)

    a, b, c, d = (both(i, i+1) for i in range(1, 9, 2))
    x, p = half(a, b)
    y, q = half(c, d)
    _, r = half(x, y)
    first, _ = full(p, q, r)
    a, b, c, d = (both(i, i+1) for i in range(9, 17, 2))
    x, p = full(a, b, c)
    _, q = half(x, d)
    second, _ = half(p, q)
    for i in range(1, 9):
        rows.extend([[i, -i-8], [-i, i+8]])
    return rows + [[first], [second if open_case else -second]]


def synthesis(opened, width=4, size=5):
    # Low two bits of the population count, or two attainable partial sums.
    ids = count(1)
    rows = []

    def choose(n):
        choices = [next(ids) for _ in range(n)]
        rows.append(choices)
        rows.extend([[-x, -y] for x, y in combinations(choices, 2)])
        return choices

    gates = []
    for g in range(size):
        a = choose(width+g)
        b = choose(width+g)
        for i, x in enumerate(a):
            for j in range(i+1):
                rows.append([-b[j], -x])
        gates.append((a, b, [next(ids) for _ in range(4)]))
    low, high = choose(size), choose(size)
    for pattern in range(1 << width):
        pins = [next(ids) for _ in range(width+size)]
        rows.extend([[v if pattern & (1 << i) else -v] for i, v in enumerate(pins[:width])])
        target = (pattern & 3).bit_count() if opened else pattern.bit_count()
        for g, (a, b, table) in enumerate(gates):
            z = pins[width+g]
            rows.extend([[-low[g], z if target & 1 else -z], [-high[g], z if target & 2 else -z]])
            for i, j in combinations(range(width+g), 2):
                for k, t in enumerate(table):
                    x, y = pins[i], pins[j]
                    guard = [-a[i], -b[j], -x if k & 2 else x, -y if k & 1 else y]
                    rows.extend([guard + [t, -z], guard + [-t, z]])
    return rows


def fold(opened):
    # The four one-sided gate definitions exclude all input pairs.
    # Switching one polarity leaves a satisfying assignment.
    rows = [[1], [4, -2, -3], [5, -2, 3], [6, 2, -3], [7, 2, 3],
            [-8, -4], [-8, -5], [-9, -6], [-9, -7], [-10, 8], [-10, 9], [10]]
    if opened:
        rows[1:2] = [[-4, 2], [-4, 3]]
    return rows


def chart(opened):
    # One master and one private key per lock. With two positions,
    # four private keys fit, but five cannot all exclude one another.
    locks = 4 if opened else 5
    grants = [list(range(locks)), *[[i] for i in range(locks)]]
    # A repeated column in the middle must preserve the original
    # indices of keys that follow it.
    grants.insert(2, grants[1])
    width = 6
    primary = width*len(grants)
    n = primary+width*locks
    rows = [[i, i+1, i+2] for i in range(1, primary+1, 3)]
    for i in range(1, primary+1, 3):
        rows.extend([[-i, -i-1], [-i, -i-2], [-i-1, -i-2]])
    denied, implications = [], []
    for lock in range(locks):
        for j in range(1, width+1):
            flag = primary+lock*width+j
            keys = [k*width+j for k, allowed in enumerate(grants) if lock in allowed]
            rows.extend([[-k, flag] for k in keys])
            rows.append([-flag, *keys])
        for k, allowed in enumerate(grants):
            if lock in allowed:
                continue
            denied.append(list(range(n+1, n+width+1)))
            for j in range(1, width+1):
                n += 1
                implications.extend([[-n, k*width+j], [-n, -primary-lock*width-j]])
    rows.extend(denied)
    rows.extend(implications)
    for k in range(len(grants)):
        for j in range(1, width-2, 3):
            x = k*width+j
            rows.extend([[-x, -x-5], [-x-2, -x-3]])
    return rows


def product_miter(opened, booth, width=4, bit=None, word=False):
    # Compare two independently built products. The second accumulates
    # in reverse order, optionally using signed radix-four digits.
    rows = []
    n = width*2
    x = list(range(1, width+1))
    y = list(range(width+1, n+1))
    stop = bit if bit is not None else n-1

    def both(a, b):
        nonlocal n
        n += 1
        rows.extend([[-n, a], [-n, b], [n, -a, -b]])
        return n

    def xor(a, b):
        nonlocal n
        n += 1
        rows.extend([[-n, -a, -b], [-n, a, b], [n, -a, b], [n, a, -b]])
        return n

    def accumulate(columns, reverse):
        for k in range(stop+1):
            xs = columns[k]
            if reverse:
                xs.reverse()
            while len(xs) > 1:
                a, b = xs.pop(), xs.pop()
                c, s = both(a, b), xor(a, b)
                if xs and reverse:
                    d = xs.pop()
                    c, s = -both(-c, -both(s, d)), xor(s, d)
                columns[k+1].append(c)
                xs.insert(0, s)
        return [xs[0] for xs in columns[:stop+1]] if word else [columns[stop][0]]

    def ordinary():
        columns = [[] for _ in range(2*width+1)]
        for i, a in enumerate(x):
            for j, b in enumerate(y):
                columns[i+j].append(both(a, b))
        return columns

    first = accumulate(ordinary(), False)
    if booth:
        zero = both(x[0], -x[0])
        columns = [[] for _ in range(2*width+1)]
        yy = [zero] + y + [zero, zero]
        xx = [zero] + x + [zero]*width
        for j in range(0, width+1, 2):
            r, p, q = yy[j:j+3]
            one = xor(p, r)
            two = both(-one, xor(q, p))
            columns[j].append(q)
            for k in range(j, stop+1):
                mag = xor(both(one, xx[k-j+1]), both(two, xx[k-j]))
                columns[k].append(xor(q, mag))
    else:
        columns = ordinary()
    second = accumulate(columns, True)
    if opened:
        second[-1] = -second[-1]
    equal = []
    for a, b in zip(first, second):
        n += 1
        rows.extend([[n, -a, -b], [n, a, b]])
        equal.append(n)
    while len(equal) > 1:
        n += 1
        rows.append([n, -equal.pop(), -equal.pop()])
        equal.append(n)
    return rows + [[-n]]


def ordinary_product(opened):
    return product_miter(opened, False)


def recoded_product(opened):
    return product_miter(opened, True)


def small_product(opened):
    # A failed assumption can close the proof before the final query.
    return product_miter(opened, True, width=2, bit=1)


def word_product(opened):
    return product_miter(opened, True, word=True)


def circuit(open_case):
    # Two opposite orders compute the same parity across two batches.
    rows = []
    z = 7
    for order in (range(1, 8), range(7, 0, -1)):
        x = order[0]
        for y in order[1:]:
            z += 1
            rows.extend([[-z, x, y], [-z, -x, -y], [z, -x, y], [z, x, -y]])
            x = z
    return rows + [[13], [19 if open_case else -19]]


def closure_fixture(open_case, kind):
    # Two full covers force opposite values on gates with identical
    # inputs. Dropping one pattern lets both outputs be false.
    rows = []
    for z in range(4, 12):
        if kind == "xor":
            rows.extend([[-z, 1, 2], [-z, -1, -2], [z, -1, 2], [z, 1, -2]])
        elif kind == "mux":
            rows.extend([[-1, -2, z], [-1, 2, -z], [1, -3, z], [1, 3, -z]])
        else:
            rows.extend([[-1, -2, z], [1, -z], [2, -z]])
    for signs in product((1, -1), repeat=3):
        if not open_case or signs != (1, 1, 1):
            rows.append([4] + [x*v for x, v in zip(signs, (12, 13, 14))])
        rows.append([-5] + [x*v for x, v in zip(signs, (15, 16, 17))])
    return rows


def closure(open_case):
    return closure_fixture(open_case, "and")


def conflicting_closure(open_case):
    # Merging identical gates makes (5 | 6) a unit. The rewrite
    # itself sees the contradiction, before any quotient search.
    rows = []
    for z in (5, 6):
        rows.extend([[-1, -2, z], [1, -z], [2, -z]])
    rows.append([5, 6])
    if not open_case:
        rows.append([-5])
    for z in (7, 8):
        rows.extend([[-z, 3, 4], [-z, -3, -4], [z, -3, 4], [z, 3, -4]])
    return rows


def incremental_closure(open_case):
    # The first rewrite shortens the ternaries to complementary
    # binaries. Resolving on 3 forces 4, 5 and 6 on the next pass.
    rows = [[7, -4, -5], [-7, 4], [-7, 5], [8, 4, -6], [-8, -4], [-8, 6], [1], [-1, 2]]
    for z in (4, 5, 6):
        rows += [[-1, 3, z], [-1, -3, z]] * 2
    if not open_case:
        rows.append([-4, -5, -6])
    return rows


def swept_closure(open_case):
    # 18 and 19 cancel. The shortened XOR must propagate before
    # sweeping can prove 24 == 26 by reassociation. Either sign of
    # wire 27 also forces 30 during root probing.
    rows = closure(open_case) + [[-18, 19], [18, -19]]
    for z, pins in ((23, (18, 19, 20, 21)), (24, (23, 22)), (25, (21, 22)), (26, (25, 20))):
        for signs in product((-1, 1), repeat=len(pins)):
            rows.append([z if signs.count(-1) % 2 else -z] + [v*k for v, k in zip(pins, signs)])
    rows += [[-27, 28], [27, 29], [-28, 30], [-29, 30]]
    # Also exercise a mux with complementary branches and an AND
    # where replacing 35 by 32 leaves a duplicate input.
    rows += [[-31, -32, 33], [-31, 32, -33], [31, 32, 33], [31, -32, -33]]
    return rows + [[34, -31, -32, -35], [31, -34], [32, -34], [35, -34], [-35, 32], [35, -32]]


def mux_closure(open_case):
    return closure_fixture(open_case, "mux")


def xor_closure(open_case):
    return closure_fixture(open_case, "xor")


def trace(open_case, factored=False):
    rows = []
    n = 26

    def both(a, b):
        nonlocal n
        n += 1
        rows.extend([[-n, a], [-n, b], [n, -a, -b]])
        return n

    env = both(1, 2)
    for j in range(8):
        enable = j + 11
        for k in range(8):
            x = k + 3
            if factored:
                hi = both(2, k + 19)
                lo = both(2, both(-1, k + 19))
                y = both(-both(enable, -hi), -both(-enable, -lo))
            else:
                y = both(enable, k + 19)
            eq = both(-both(x, -y), -both(-x, y))
            word = both(word, eq) if k else eq
        one = both(3, enable if open_case and j == 3 else -enable)
        two = both(4, -enable)
        check = both(both(env, word), -both(-one, -two))
        root = both(root, -check) if j else -check
    return rows + [[-root]]


def factored_trace(open_case):
    # Asserting the disjunction only needs the negative direction
    # of the final AND. The other gates retain both polarities.
    rows = trace(open_case, factored=True)
    return rows[:-4] + rows[-2:]


def cases(open_case):
    # The assertion on wire seven excludes both branches of wire six.
    return [[1], [-2, 2, 4], [-4, 2], [-4, -2], [2, 3, 5], [-5, -2], [-5, -3],
            [5, -1, 6], [-6, -5], [-6, 1], [2, 3, 7], [-7, -2], [-7, -3],
            [-2 if open_case else 7], [4, 6, 8], [-8, -4], [-8, -6], [-8]]


def projected_cases(open_case):
    # The first branch excludes every pair of values on wires 2 and 3
    # and needs a CDCL proof after substitution. The second requires
    # a false factor of the asserted gate 13.
    rows = [[1]]

    def conjunction(v, a, b):
        rows.extend([[-a, -b, v], [-v, a], [-v, b]])

    for v, (a, b) in enumerate(((2, 3), (2, -3), (-2, 3), (2 if open_case else -2, -3)), 6):
        conjunction(v, a, b)
    conjunction(10, -6, -7)
    conjunction(11, -8, -9)
    conjunction(12, 10, 11)
    conjunction(13, -4, -5)
    conjunction(14, -13, 1)
    rows.append([13])
    conjunction(15, -12, -14)
    return rows + [[-15]]


def tables(open_case, complete=False):
    # A chain per forbidden tuple, followed by a constraint on bit one.
    rows = []
    link = 7
    for mask in range(32):
        if mask == (4 if open_case else (-1 if complete else 31)):
            continue
        a, b, c, d, e = [-v if mask & (1 << (v-1)) else v for v in range(1, 6)]
        rows.extend([[a, b, link], [-link, c, link+1], [-link-1, d, e]])
        link += 2
    return rows + [[-1, 6], [-1, -6]]


def full_tables(open_case):
    return tables(open_case, complete=True)


def resolution(open_case, complete=False):
    # All three copies share their auxiliary literal for each mask.
    rows = []
    for mask in range(64 if complete and not open_case else 63):
        link = 19+mask
        for start in (1, 7, 13):
            xs = [-(start+i) if mask & (1 << i) else start+i for i in range(6)]
            rows.extend([xs[:3] + [link], [-link] + xs[3:]])
    return rows if open_case or complete else rows + [list(range(-18, 0))]


def full_resolution(open_case):
    return resolution(open_case, complete=True)


def split(open_case):
    # Column two selects a half. The bottom cross pairs are only
    # forbidden on their respective paths. Duplicating a witness
    # instead of covering both makes the formula satisfiable.
    rows = [[1, 2], [3, 4], [5, 6], [7, 8]]
    rows += [[-x, -y] for x in (2, 4) for y in (6, 8)]
    return rows + [[-1, -3, 2, 4, 6, 8], [-1, -3, -6], [-1, -3, -6 if open_case else -8],
                   [-5, -7, -2], [-5, -7, -4]]


def overlap(open_case):
    return [[-1, -2], [-3, -4], [1, 3], [1, 4], [2, 3]] + ([] if open_case else [[2, 4]])


def branches(open_case):
    # Eight possible failures with a shared cause. The last alternative
    # is satisfiable when one implication is removed. Pad the output
    # index to exercise automatic dispatch for wide circuits.
    rows = []
    for wire in range(2, 10):
        rows.append([-wire, 1])
        if not open_case or wire != 9:
            rows.append([-wire, -1])
    rows.append([10, 2, 3])
    rows.extend([11 + i, -10 - i, 4 + i] for i in range(5))
    return rows + [[16385, -15, 9], [-16385]]


def exercise_prefix(binary, checker, folder):
    # Propagation along a chain emits several chunks before CDCL handles
    # the remaining pigeonhole formula. Stdout keeps the prefix in memory.
    cnf, proof = folder / "prefix.cnf", folder / "prefix.drat"
    env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
    env["WASSAT_DRAT_ARM"] = "heavy"
    cmd = [binary, cnf, "--sequential", "--drat"]
    n = 95000
    for opened in (False, True):
        rows = hall(opened)
        with cnf.open("w") as stream:
            stream.write(f"p cnf {n} {len(rows) + n - 12}\n13 0\n")
            for i in range(14, n + 1):
                stream.write(f"-{i - 1} {i} 0\n")
            for row in rows:
                stream.write(" ".join(map(str, row)) + " 0\n")
        result = subprocess.run([*cmd, proof], env=env, capture_output=True, timeout=20)
        if opened:
            assert result.returncode == 10 and not proof.exists(), result
        else:
            reference = subprocess.run([*cmd, "-"], env=env, capture_output=True, timeout=20)
            assert result.returncode == reference.returncode == 20, result
            assert len(reference.stdout) > 2 * 1024**2 and reference.stdout == proof.read_bytes()
            replay = subprocess.run([checker, cnf, proof], text=True, capture_output=True, timeout=20)
            assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), replay


def exercise(binary, checker, folder, fixture, arm=None):
    cnf, proof = folder / "test.cnf", folder / "test.drat"
    env = {k: v for k, v in os.environ.items() if not k.startswith("WASSAT_")}
    if arm or fixture is branches:
        if fixture is branches:
            env["WASSAT_LONG_SEARCH"] = "1"
        else:
            env["WASSAT_DRAT_ARM"] = arm
        cmd = [binary, cnf, "--sequential", "--drat", proof]
    else:
        modes = {reversed_color: "color", subset_layers: "independent",
                 balance: "matching", partial_hall: "hall",
                 triple_capacity: "hall", wide_resource: "resource",
                 binary_hall: "hall", empty_binary_domain: "hall", round_robin: "roster",
                 shared_slots: "slot", tight_slots: "slot", projected_cases: "cases",
                 full_resolution: "resolution", full_tables: "tables", sum_counts: "sum",
                 factored_trace: "trace", recoded_product: "product", ordinary_product: "product",
                 word_product: "product", small_product: "product",
                 sparse_ramsey: "ramsey", empty_obligation: "obligation", dead_guard: "obligation",
                 paired_cover: "paired-cover",
                 mux_closure: "closure", xor_closure: "closure", swept_closure: "closure",
                 conflicting_closure: "closure", incremental_closure: "closure"}
        if fixture is swept_closure:
            env.update(WASSAT_GATE_PROBE="1", WASSAT_GATE_SWEEP="1")
        name = modes.get(fixture, fixture.__name__)
        cmd = [binary, "certify", cnf, f"--{name}-drat", proof]
    for opened in (False, True):
        rows = fixture(opened)
        n = max(abs(x) for row in rows for x in row)
        cnf.write_text(f"p cnf {n} {len(rows)}\n" +
                       "".join(" ".join(map(str, row)) + " 0\n" for row in rows))
        r = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=20)
        if fixture in (color, reversed_color, paired_cover, obligation, empty_obligation, dead_guard,
                       circuit, ramsey, sparse_ramsey,
                       closure, xor_closure, mux_closure, swept_closure, conflicting_closure, incremental_closure):
            archive = proof.with_suffix(".drat.gz")
            compressed = subprocess.run([*cmd[:-1], archive], env=env, capture_output=True, timeout=20)
            assert compressed.returncode == r.returncode, compressed
            if opened:
                assert not archive.exists()
            else:
                assert gzip.decompress(archive.read_bytes()) == proof.read_bytes()
                assert proof.read_text().splitlines().count("0") == 1
        if opened:
            # Reuse the destination to catch stale proofs on declined inputs.
            assert r.returncode == (10 if arm or fixture is branches else 0) and not proof.exists(), (cmd, r)
        else:
            assert r.returncode == 20 and "s UNSATISFIABLE" in r.stdout.splitlines(), (cmd, r)
            if fixture is branches:
                assert "c lane: branches" in r.stdout.splitlines(), (cmd, r)
            if fixture is small_product:
                lines = proof.read_text().splitlines()
                assert lines[-1] == "0" and lines.count("0") == 1
            replay = subprocess.run([checker, cnf, proof], text=True, capture_output=True, timeout=20)
            assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), (cmd, replay)
            if fixture in (swept_closure, conflicting_closure, incremental_closure):
                # Backward trimming can discard intermediate gate derivations.
                replay = subprocess.run([checker, cnf, proof, "-f", "-U"], text=True, capture_output=True, timeout=20)
                assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), (cmd, replay)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wassat", type=Path)
    parser.add_argument("drat_trim", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="wassat-drat-") as tmp:
        fixtures = (matching, hall, partial_hall, binary_hall, empty_binary_domain, triple_capacity,
                    round_robin, slot, shared_slots, tight_slots,
                    window, mux, threshold, residue, resource, wide_resource, balance,
                    tables, full_tables, resolution, full_resolution, trace, factored_trace, cases, projected_cases,
                    twins, block, mixed, bdd, adder, chart, fold, synthesis,
                    ordinary_product, recoded_product, word_product, small_product,
                    sum_counts, mdd, quota, circuit, closure, mux_closure, xor_closure, swept_closure,
                    conflicting_closure, incremental_closure,
                    overlap, split, branches, color, reversed_color, ramsey, sparse_ramsey,
                    path, independent, subset_layers, mycielski,
                    paired_cover, local, obligation, empty_obligation, dead_guard, teacher)
        for fixture in fixtures:
            exercise(args.wassat.resolve(), args.drat_trim.resolve(), Path(tmp), fixture)
        modes = ("scout", "light", "heavy", "staged")
        for mode in modes:
            exercise(args.wassat.resolve(), args.drat_trim.resolve(), Path(tmp), hall, mode)
        exercise_prefix(args.wassat.resolve(), args.drat_trim.resolve(), Path(tmp))
    count = len(fixtures) + len(modes) + 1
    print(f"{count} verified DRAT proofs and {count} open controls")
