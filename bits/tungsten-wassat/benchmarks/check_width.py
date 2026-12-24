"""Replay a clique-width lower bound on a square-free graph."""

import argparse
from itertools import combinations
from pathlib import Path

from check_mdd import clauses


def decode(formula, n, k):
    if not 2 <= k < n <= 20:
        raise ValueError("invalid clique-width parameters")
    rows = set(formula)

    def require(*clause):
        if clause not in rows:
            raise ValueError(f"missing clause {clause}")

    pairs = list(combinations(range(n), 2))
    offset = {p: j for j, p in enumerate(pairs)}
    start = min(-row[0] for row in rows if len(row) == 1 and row[0] < 0)
    final = min(row[0] for row in rows if len(row) == 1 and row[0] > 0)
    steps, remainder = divmod(final - start, len(pairs))
    if remainder or not 1 <= steps < 32:
        raise ValueError("invalid layering")
    steps += 1

    def pair(s, i, j):
        return start + s*len(pairs) + offset[tuple(sorted((i, j)))]

    def rep(s, i):
        return start + 2*steps*len(pairs) + n*s + i

    def counter(s, i):
        return rep(steps, 0) + steps*len(pairs) + (n*s + i)*(k - 1)

    adj = [set() for _ in range(n)]
    for i, j in pairs:
        require(-pair(0, i, j))
        require(pair(steps - 1, i, j))
        if (pair(0, i, j), -pair(steps + 1, i, j)) in rows:
            adj[i].add(j)
            adj[j].add(i)
    if any(len(adj[i] & adj[j]) > 1 for i, j in pairs):
        raise ValueError("graph has a four-cycle")

    for s in range(steps):
        for i in range(n):
            require(*(pair(steps + s, u, i) for u in range(i)), rep(s, i))
        for i, j in pairs:
            same = pair(s, i, j)
            label = pair(steps + s, i, j)
            require(same, -label)
            if s:
                require(-pair(s - 1, i, j), same)
                for x, y in ((i, j), (j, i)):
                    for z in adj[x] - adj[y]:
                        require(pair(s - 1, x, z), -label)
            both = rep(steps, 0) + same - start
            require(-same, -rep(s, i), -rep(s, j), both)
            require(-both, -counter(s, i))
            require(-both, counter(s, j) + k - 2)
            for bit in range(k - 2):
                require(-both, counter(s, j) + bit, -counter(s, i) - bit - 1)
        for i, j, h in combinations(range(n), 3):
            for t in (s, s + steps):
                x, y, z = pair(t, i, j), pair(t, i, h), pair(t, j, h)
                require(-x, -y, z)
                require(-x, -z, y)
                require(-y, -z, x)
    return [sum(1 << u for u in neighbors) for neighbors in adj]


def possible(adj, k):
    """Try every binary refinement, bounding the labels at each union."""
    feasible = {}
    for s in range(1, 1 << len(adj)):
        private = singles = 0
        interior = []
        for v, neighbors in enumerate(adj):
            if s & (1 << v):
                external = neighbors & ~s
                if not external:
                    interior.append(neighbors)
                elif external.bit_count() == 1:
                    singles |= external
                else:
                    private += 1
        if private + singles.bit_count() + bool(interior) > k:
            continue
        if s.bit_count() > k:
            # Fix one vertex in the right side. For every interior
            # vertex test if it could share any opposite singleton.
            left = s ^ (s & -s)
            available = left
            while left:
                right = s ^ left
                if left in feasible and right in feasible:
                    a, b, c = feasible[left]
                    d, e, f = feasible[right]
                    extra = any(not x & e for x in c) or any(not y & b for y in f)
                    if a + d + (b | e).bit_count() + extra <= k:
                        break
                left = (left - 1) & available
            if not left:
                continue
        feasible[s] = private, singles, interior
    return (1 << len(adj)) - 1 in feasible


def verify(formula, n, k):
    if possible(decode(formula, n, k), k):
        raise ValueError("the lower bound does not refute this instance")
    return k + 1


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("vertices", type=int)
    parser.add_argument("labels", type=int)
    args = parser.parse_args()
    print("VERIFIED UNSAT, lower bound on labels", verify(clauses(args.cnf), args.vertices, args.labels))
