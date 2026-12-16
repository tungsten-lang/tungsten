"""Verify a bin partition obstruction with pair-triggered features.

Choose one occupied bin for each item. Discarding other memberships
preserves every negative triple and every implication used here. A
pair in a bin can force a feature, which may occur in at most one bin.
An item in a different bin can then force a strict precedence edge.
The certificate gives the feature columns and order variables. Replay
checks those premises and exhausts the resulting unlabeled partitions.
"""

from collections import defaultdict
from itertools import combinations, permutations


def require(value, message):
    if not value:
        raise ValueError(message)


def decode(nv, clauses, proof, replay):
    bins = len(clauses[0])
    require(2 <= bins <= 16, "invalid bin count")
    n = clauses[0][1]-1
    require(bins < n <= 25 and n*bins < nv, "invalid item count")
    for i in range(n):
        require(clauses[i] == [i+1+b*n for b in range(bins)], "missing item cover")
    rows = {tuple(sorted(c)) for c in clauses}

    def has(*xs):
        return tuple(sorted(xs)) in rows

    def item(b, i):
        return 1 + b*n + i

    def feature(b, z):
        return z + b*(n-1)

    candidates = defaultdict(set)
    banned = []
    implications = defaultdict(list)
    for row in sorted(rows):
        if len(row) == 2:
            x, y = row
            implications[-x].append(y)
            implications[-y].append(x)
        if len(row) != 3:
            continue
        x, y, z = row
        if -n <= x < y < z < 0 and all(has(x-b*n, y-b*n, z-b*n) for b in range(bins)):
            banned.append(sum(1 << (-v-1) for v in row))
        if -n <= x < y < 0 and z > n*bins:
            if all(has(x-b*n, y-b*n, feature(b, z)) for b in range(bins)):
                candidates[z].add((1 << (-x-1)) | (1 << (-y-1)))
    if not replay:
        proof["features"] = sorted(candidates)
    bases = proof["features"]
    require(bases and all(type(z) is int and z in candidates for z in bases), "bad feature")
    owner = {feature(b, z): b for b in range(bins) for z in bases}
    require(len(owner) == len(bases)*bins, "overlapping features")
    for z in bases:
        for b in range(bins):
            start = feature(b, z)
            seen = {start}
            todo = [start]
            for v in todo:
                for w in implications[v]:
                    if w not in seen:
                        todo.append(w)
                        seen.add(w)
            require(all(-feature(a, z) in seen for a in range(bins) if a != b),
                    "missing feature exclusion")

    if not replay:
        order = [[0]*bins for _ in range(bins)]
        for row in sorted(rows):
            if len(row) == 3:
                x, y, z = row
                if -x in owner and 1 <= -y <= n*bins and z > n*bins:
                    a, b = (-y-1)//n, owner[-x]
                    if a != b:
                        order[a][b] = z
        proof["order"] = order
    order = proof["order"]
    require(len(order) == bins and all(len(r) == bins for r in order), "wrong order size")
    pairs = list(permutations(range(bins), 2))
    for a, b in pairs:
        v = order[a][b]
        require(type(v) is int and 1 <= v <= nv and has(-v, -order[b][a]), "missing asymmetry")
    # A shortest directed cycle of length at least three has no shortcut
    # at any vertex. It suffices to have transitivity from every possible
    # starting vertex except one. Two-cycles are already excluded.
    exceptions = {a for a, b, c in permutations(range(bins), 3)
                  if not has(-order[a][b], -order[b][c], order[a][c])}
    require(len(exceptions) <= 1, "incomplete order")
    triggers = []
    for z in bases:
        triggers.append(sum(1 << i for i in range(n) if all(
            has(-item(a, i), -feature(b, z), order[a][b]) for a, b in pairs)))
    return n, bins, banned, [candidates[z] for z in bases], triggers


def possible(n, bins, banned, masks, triggers):
    # A group of size s saves s-1 bins relative to the all-singleton
    # partition. Enumerate every legal group of size at least two.
    endings = defaultdict(list)
    for triple in banned:
        endings[triple.bit_length()-1].append(triple)
    choices = defaultdict(list)

    def extend(group, first, start):
        for i in range(start, n):
            g = group | (1 << i)
            if any(g & t == t for t in endings[i]):
                continue
            features = predecessors = 0
            for r, pairs in enumerate(masks):
                if any(g & p == p for p in pairs):
                    features |= 1 << r
                    predecessors |= triggers[r]
            choices[first].append((g, features, predecessors))
            extend(g, first, i+1)

    for i in range(n):
        extend(1 << i, i, i+1)
    largest = max((g.bit_count() for groups in choices.values() for g, _, _ in groups), default=1)
    selected = []

    def search(start, used, claimed, saving):
        if saving >= n-bins:
            return True
        if saving+(bins-len(selected))*(largest-1) < n-bins:
            return False
        for i in range(start, n):
            if used >> i & 1:
                continue
            for group, features, predecessors in choices[i]:
                if group & used or features & claimed:
                    continue
                # Edges to older groups form a cycle precisely if
                # some successor can reach one of the new predecessors.
                to = 0
                for j, (_, incoming, _) in enumerate(selected):
                    if group & incoming:
                        to |= 1 << j
                reached = 0
                while to:
                    bit = to & -to
                    reached |= bit
                    other, _, edges = selected[bit.bit_length()-1]
                    if other & predecessors:
                        break
                    to = (to | edges) & ~reached
                else:
                    # Rebuild the small adjacency table including
                    # edges from older groups to this new group.
                    prior = selected.copy()
                    for j, (g, p, edges) in enumerate(prior):
                        if g & predecessors:
                            selected[j] = (g, p, edges | (1 << len(prior)))
                    selected.append((group, predecessors, reached))
                    if search(i+1, used | group, claimed | features, saving+group.bit_count()-1):
                        return True
                    selected[:] = prior
        return False

    return search(0, 0, 0, 0)


def check(nv, clauses, proof, replay):
    problem = decode(nv, clauses, proof, replay)
    require(not possible(*problem), "compatible partition exists")
    return f"{problem[0]} items cannot fit in {problem[1]} ordered bins"
