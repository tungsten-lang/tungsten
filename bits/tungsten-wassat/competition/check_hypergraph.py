"""Certify a cover bound from comparator truth tables and an even cut.

The comparator rows imply an upper bound on the number of selected
vertices. The complement must therefore contain a large independent
set. Each four-element edge meets either side of the proposed cut in
zero, two or four vertices. Once the first side is fixed, the crossing
edges become ordinary pair conflicts on the other side.
"""

from collections import Counter, defaultdict
from itertools import product


def comparator(clauses, i):
    """Propose input and output wires. Verify their bound separately."""
    first, second = clauses[i:i+2]
    if len(first) == 3:
        if first[0] < 0 and len(second) == 2 and len(clauses[i+4]) == 4:
            return 8, first, [clauses[i+4][0]]
        other = clauses[i+3]
        if len(other) == 3 and other[0] < 0:
            return 6, first[1:], [first[0], other[0]]
        return 3, first[1:], [first[0]]
    if len(first) != 2:
        raise ValueError("invalid comparator")
    if len(second) == len(clauses[i+2]) == 2 and len(clauses[i+3]) == 4:
        return 14, clauses[i+3][1:], [first[0], clauses[i+4][0], clauses[i+10][0]]
    if len(second) == 3 and second[0] < 0:
        return 4, first, [second[0]]
    return 1, first, []


def project(clauses):
    balance = Counter()
    i = limit = 0
    while i < len(clauses) and len(clauses[i]) != 4:
        count, before, after = comparator(clauses, i)
        wires = list(map(abs, before+after))
        block = clauses[i:i+count]
        if (len(set(wires)) != len(wires) or
                any(abs(x) not in wires for row in block for x in row)):
            raise ValueError("invalid wires")
        slack = 0
        for bits in product(range(2), repeat=len(wires)):
            values = {x if bit else -x for x, bit in zip(wires, bits)}
            if all(values.intersection(row) for row in block):
                slack = max(slack, sum(bits[:len(before)])-sum(bits[len(before):]))
        balance.update(wires[:len(before)])
        balance.subtract(wires[len(before):])
        limit += slack
        i += count
    # On each intermediate wire a negative coefficient can contribute
    # no less than that coefficient. Drop excess positive coefficients.
    limit -= sum(min(v, 0) for v in balance.values())
    sites = sorted(x for x, v in balance.items() if v > 0)
    index = {x: 1 << i for i, x in enumerate(sites)}
    if not 0 <= limit < len(sites) <= 64 or i == len(clauses):
        raise ValueError("invalid counting bound")
    edges = []
    for row in clauses[i:]:
        if len(row) != 4 or len(set(row)) != 4 or any(x not in index for x in row):
            raise ValueError("invalid edge")
        edges.append(sum(index[x] for x in row))
    return len(sites), len(sites)-limit, edges


def bits(mask):
    while mask:
        bit = mask & -mask
        yield bit
        mask ^= bit


def cut(n, edges):
    pivots = {}
    for row in edges:
        while row:
            v = row & -row
            if v not in pivots:
                pivots[v] = row
                break
            row ^= pivots[v]
    free = ((1 << n)-1) ^ sum(pivots)
    if free.bit_count() > 10:
        raise ValueError("too many free columns")
    choices = []
    subset = free
    while subset:
        side = subset
        for v in sorted(pivots, reverse=True):
            if (pivots[v] & side).bit_count() % 2:
                side |= v
        if side.bit_count() == n//2:
            choices.append((sum((e & side).bit_count() == 2 for e in edges), side))
        subset = (subset-1) & free
    return min(choices)[1]


def possible(side, other, must, need, edges):
    first, second = defaultdict(list), defaultdict(list)
    crossing = []
    for edge in edges:
        a, b = edge & side, edge & other
        if not b:
            v = 1 << (a.bit_length()-1)
            first[v].append(a ^ v)
        elif not a:
            for v in bits(b):
                second[v].append(b ^ v)
        else:
            x, y = bits(b)
            crossing.append((a, x, y))

    def finish(adj, chosen, candidates, left):
        if left <= 0:
            return True
        rem = candidates.bit_count()
        if rem < left:
            return False
        v = max(bits(candidates), key=lambda u: (adj[u] & candidates).bit_count())
        rest = candidates ^ v
        allowed = rest & ~adj[v]
        if rem == left and rest != allowed:
            return False
        for group in second[v]:
            missing = group & ~chosen
            if not missing:
                break
            if missing.bit_count() == 1:
                allowed &= ~missing
        else:
            if finish(adj, chosen | v, allowed, left-1):
                return True
        return rem > left and finish(adj, chosen, rest, left)

    def visit(chosen, candidates, minimum):
        if candidates.bit_count() < minimum:
            return False
        if not candidates:
            adj = defaultdict(int)
            for a, x, y in crossing:
                if a & chosen == a:
                    adj[x] |= y
                    adj[y] |= x
            return finish(adj, 0, other, need-chosen.bit_count())
        v = candidates & -candidates
        rest = candidates ^ v
        if visit(chosen, rest, minimum):
            return True
        if any(a & chosen == a for a in first[v]):
            return False
        return visit(chosen | v, rest, minimum-1)

    return visit(0, side, must)


def check(clauses, proof, replay):
    n, need, edges = project(clauses)
    if not replay:
        proof["side"] = cut(n, edges)
    side = proof["side"]
    if (type(side) is not int or not 0 < side < (1 << n)-1 or
            any((e & side).bit_count() % 2 for e in edges)):
        raise ValueError("invalid cut")
    other = ((1 << n)-1) ^ side
    # A set missed on the first turn has at most must-1 vertices
    # there, hence at least need-must+1 on the second side.
    must = need//2
    if (possible(side, other, must, need, edges) or
            possible(other, side, need-must+1, need, edges)):
        raise ValueError("independent set exists")
    return f"no independent set of {need} among {n} vertices"
