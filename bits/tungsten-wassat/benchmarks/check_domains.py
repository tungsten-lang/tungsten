"""Exhaust a logarithmic all-different CSP using its original pair clauses."""

import argparse
from collections import defaultdict
from itertools import combinations
from pathlib import Path

from check_mdd import clauses


def decode(formula, width=5):
    """Name domain values consistently, then check every required inequality."""
    forbidden = defaultdict(set)
    pairs = []
    for row in formula:
        if len(row) == width:
            variables = tuple(sorted(map(abs, row)))
            if len(set(variables)) != width:
                raise ValueError("repeated bit")
            forbidden[variables].add(frozenset(-x for x in row if x < 0))
        elif len(row) == 2 * width:
            pairs.append(row)
    owner = {}
    domains = []
    for i, (variables, excluded) in enumerate(sorted(forbidden.items())):
        for x in variables:
            if x in owner:
                raise ValueError("overlapping bit groups")
            owner[x] = i
        domains.append({frozenset(c) for k in range(width + 1)
                        for c in combinations(variables, k)} - excluded)
    if not domains or not domains[0] or any(len(d) != len(domains[0]) for d in domains):
        raise ValueError("invalid domains")
    blocked = defaultdict(set)
    for row in pairs:
        bits = {abs(x) for x in row}
        if len(bits) != 2 * width or not bits <= owner.keys():
            raise ValueError("invalid pair")
        i, j = sorted({owner[x] for x in bits})
        a, b = (frozenset(-x for x in row if x < 0 and owner[-x] == group) for group in (i, j))
        if a in domains[i] and b in domains[j]:
            blocked[i, j].add((a, b))
            blocked[j, i].add((b, a))

    # Any spanning tree of complete forbidden matchings yields a proposed
    # naming. Check injectivity on all pairs before inverting the domains.
    size = len(domains[0])
    labels = {0: dict(zip(sorted(domains[0], key=sorted), range(size)))}
    queue = [0]
    for i in queue:
        for j in range(len(domains)):
            edges = blocked[i, j]
            if j in labels or len(edges) != size:
                continue
            naming = {b: labels[i][a] for a, b in edges}
            if len(naming) == size and len(set(naming.values())) == size:
                labels[j] = naming
                queue.append(j)
    if len(labels) != len(domains):
        raise ValueError("disconnected domain matching")
    full = (1 << len(domains)) - 1
    allow = [[[full ^ (1 << i)] * size for i in range(len(domains))] for _ in range(size)]
    for (i, j), edges in blocked.items():
        for a, b in edges:
            allow[labels[i][a]][i][labels[j][b]] &= ~(1 << j)
    if any(allow[h][i][h] for h in range(size) for i in labels):
        raise ValueError("missing injectivity exclusion")
    return allow


def verify(formula, width=5):
    # Directly apply the forbidden pairs. No assumption that they came
    # from a graph, or that two different pairs have the same restrictions.
    allow = decode(formula, width)
    size, groups = len(allow), len(allow[0])
    pressure = [sum(x.bit_count() for row in matrix for x in row) for matrix in allow]
    visited = 0

    def search(active, need):
        nonlocal visited
        if not need:
            return True
        if len(active) < need:
            return False
        visited += 1
        h, options = min(active, key=lambda item: (item[1].bit_count(), pressure[item[0]]))
        rest = [(u, d) for u, d in active if u != h]
        while options:
            i = options.bit_length() - 1
            options ^= 1 << i
            row = allow[h][i]
            if search([(u, d & row[u]) for u, d in rest if d & row[u]], need - 1):
                return True
        return len(rest) >= need and search(rest, need)

    if search([(h, (1 << groups) - 1) for h in range(size)], groups):
        raise ValueError("compatible assignment found")
    return visited


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    args = parser.parse_args()
    print("VERIFIED UNSAT, search nodes", verify(clauses(args.cnf)))
