#!/usr/bin/env python3
"""Check the neighborhood obstruction for a 12-regular (4,5) graph on 25 vertices."""

from itertools import combinations
from pathlib import Path
import sys

from check_output import parse_cnf


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


def premises(rows):
    """Verify all clique constraints and the exact degree of every vertex."""
    axioms = {tuple(sorted(row)) for row in rows}

    def clause(*xs):
        require(tuple(sorted(xs)) in axioms, f"missing clause {xs}")

    # The counter blocks propose the wires. Recover their names from
    # implications so a renumbering of the DIMACS variables is harmless.
    # Check the required axioms independently of clause and literal order.
    stride = 26 + 22*51 + 47
    require(len(rows) >= 25*stride, "missing counters")
    edges = {}
    for v in range(25):
        start = len(rows)-(25-v)*stride
        block = rows[start:start+stride]

        def wire(i, sign):
            candidates = [sign*x for x in block[i] if sign*x > 0]
            require(len(candidates) == 1, "bad counter wire")
            return candidates[0]

        wires = [wire(0, -1)] + [wire(i+1, -1) for i in range(26, stride, 51)]
        for j, x in zip((j for j in range(25) if j != v), wires, strict=True):
            pair = tuple(sorted((v, j)))
            require(edges.setdefault(pair, x) == x, "inconsistent incidence")

        prev = [wire(0, 1)] + [wire(2*k+1, -1) for k in range(1, 13)]
        clause(-wires[0], prev[0])
        clause(wires[0], -prev[0])
        for y in prev[1:]:
            clause(-y)
        for i, x in enumerate(wires[1:-1]):
            # The new threshold is old[k] OR (x AND old[k-1]).
            base = 26+51*i
            cur = [wire(base, 1)] + [wire(base+4*k-1, 1) for k in range(1, 13)]
            for k, (old, new) in enumerate(zip(prev, cur)):
                clause(-old, new)
                clause(-new, x, old)
                if k:
                    clause(-x, -prev[k-1], new)
                    clause(-new, prev[k-1])
                else:
                    clause(-x, new)
            prev = cur
        clause(prev[10])
        clause(-prev[12])
        clause(wires[-1], prev[11])
        clause(-wires[-1], -prev[11])

    require(len(set(edges.values())) == 300, "aliased edges")
    for k, sign in ((4, -1), (5, 1)):
        for vertices in combinations(range(25), k):
            clause(*(sign*edges[pair] for pair in combinations(vertices, 2)))


def bits(mask):
    while mask:
        bit = mask & -mask
        yield bit.bit_length()-1
        mask ^= bit


def neighborhoods():
    """Enumerate the required representatives, permitting extra isomorphic copies.

    A neighborhood is triangle-free with independence number at most four.
    Its degrees are 3 or 4 by R(3,4) <= 9. For an edge with three common
    neighbors, any common neighbor can meet at most four vertices in each
    endpoint neighborhood and four outside their union. It needs all twelve.
    Hence neighbors of degree-three vertices have degree four. The former
    are independent, so their number is even and at most four.
    """
    adj = [0]*12

    def independent(mask, k):
        while mask.bit_count() >= k:
            bit = mask & -mask
            mask ^= bit
            if k == 1 or independent(mask & ~adj[bit.bit_length()-1], k-1):
                return True
        return False

    def visit(i, degrees):
        if i == 12:
            yield tuple(adj)
            return
        need = degrees[i]-adj[i].bit_count()
        possible = [j for j in range(i+1, 12)
                    if degrees[j] == 4 and adj[j].bit_count() < 4 and not adj[j] & adj[i]]
        for more in combinations(possible, need):
            # The lexicographically maximal upper triangle (within degree
            # classes) is a prefix on columns equal in every preceding row.
            if any(k < j and adj[k] == adj[j] and k not in more for j in more for k in possible):
                continue
            for j in more:
                adj[i] |= 1 << j
                adj[j] |= 1 << i
            if not independent((2 << i)-1, 5):
                yield from visit(i+1, degrees)
            for j in more:
                adj[i] ^= 1 << j
                adj[j] ^= 1 << i

    for low in (0, 2, 4):
        yield from visit(0, [3]*low+[4]*(12-low))


def possibilities(g):
    # For a nonneighbor y of the root x put S=N(x) intersect N(y).
    # R(3,4) <= 9 on the neighbors of y outside N(x), and R(4,3) <= 9
    # on the q-1 vertices adjacent to neither, give 4 <= |S|=q <= 9.
    for q in range(9, 3, -1):
        for group in combinations(range(12), q):
            s = sum(1 << v for v in group)
            # A vertex of S needs this many neighbors outside both
            # neighborhoods. They cannot contain a triangle or independent
            # triple, so R(3,3) <= 6 limits the number to five.
            joint = {v: (g[v] & s).bit_count() for v in group}
            if any(g[v].bit_count() == 4 and joint[v] == 0 for v in group):
                continue  # universal lemma checked below, applied in N(v)
            need = {v: 6-g[v].bit_count()+joint[v] for v in group}
            if max(need.values()) > 5:
                continue
            # Adjacent members already have common neighbors x and y.
            if all(need[u]+need[v] <= q+1 for u, v in combinations(group, 2) if g[u] >> v & 1):
                yield s


def matches(g):
    options = sorted(possibilities(g), key=lambda x: (-x.bit_count(), x))

    def visit(first, remaining, chosen):
        left = 12-len(chosen)
        if left == 0:
            yield tuple(chosen)
            return
        total = sum(remaining)
        must = sum(1 << i for i, x in enumerate(remaining) if x == left)
        forbidden = sum(1 << i for i, x in enumerate(remaining) if x == 0)
        for i in range(first, len(options)):
            s = options[i]
            if s.bit_count()*left < total:
                break
            if s & forbidden or s & must != must:
                continue
            rest = [x-((s >> j) & 1) for j, x in enumerate(remaining)]
            yield from visit(i, rest, chosen+[s])

    yield from visit(0, [11-x.bit_count() for x in g], [])


def check(proof):
    lines = iter(proof.splitlines())
    require(next(lines, "") == "regular 1", "bad proof header")
    graphs = {}
    for line in lines:
        kind, *args = line.split()
        row = tuple(map(int, args))
        require(len(row) == 12 and all(0 <= m < 4096 for m in row), "bad masks")
        if kind == "neighbors":
            require(row not in graphs, "repeated neighborhood")
            g = row
            graphs[g] = set()
        else:
            require(kind == "incidence" and graphs and row not in graphs[g], "bad incidence")
            graphs[g].add(row)
    require(set(neighborhoods()) == set(graphs) and graphs, "incomplete neighborhood cover")
    for g in graphs:
        for v, adj in enumerate(g):
            if adj.bit_count() == 4:
                require(all(u == v or (adj >> u & 1) or adj & g[u] for u in range(12)),
                        "failed common neighbor lemma")
    for g, given in graphs.items():
        require(set(matches(g)) == given, "incomplete degree completion cover")
        for row in given:
            # Each edge has at most four common neighbors including x.
            require(any(sum((s >> i) & (s >> j) & 1 for s in row) >= 4
                        for i, a in enumerate(g) for j in bits(a)), "unrefuted completion")
    return len(graphs), sum(map(len, graphs.values()))


if __name__ == "__main__":
    premises(parse_cnf(Path(sys.argv[1]))[1])
    count, completions = check(Path(sys.argv[2]).read_text())
    print(f"s VERIFIED UNSAT ({count} neighborhoods, {completions} degree matches)")
