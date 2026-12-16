#!/usr/bin/env python3
"""Check a circular packing obstruction using only original DIMACS clauses."""

import argparse
from array import array
from collections import Counter
from itertools import combinations, permutations
from pathlib import Path

from check_output import dimacs_header, dimacs_literals


def require(ok, message):
    if not ok:
        raise ValueError(message)


def distances(adj, root, cutoff):
    seen = {root: 0}
    queue = [root]
    for u in queue:
        if seen[u] < cutoff:
            for v in adj[u]:
                if v not in seen:
                    seen[v] = seen[u] + 1
                    queue.append(v)
    return seen


def check_quarters(adj, gap):
    """Derive quarter colors by closing short cycles, then try all orders."""
    n = len(adj)
    q, rem = divmod(n, 4)
    slack = q - gap
    require(not rem and 0 <= 9*slack < q, "no quarter bound")
    edges = [(u, v) for u in range(n) for v in adj[u] if u < v]
    anchors = set()
    for u, v in edges:
        witnesses = {tuple(sorted((u, v, x, y))) for x, y in combinations(adj[u] & adj[v], 2)
                     if x in adj[y]}
        require(witnesses, "edge outside four-cliques")
        anchors.update(witnesses)
    require(anchors, "no anchor clique")

    # A step differs from an integral number of quarters by at most
    # 3*slack. Closing a walk with total error less than one quarter
    # fixes the sum of its step counts modulo four.
    known = [set() for _ in adj]
    queue = [0]
    seen = {0}
    for u in queue:
        for v in adj[u] - seen:
            known[u].add(v)
            known[v].add(u)
            queue.append(v)
            seen.add(v)
    require(len(seen) == n, "disconnected graph")
    cutoff = n if not slack else (q-1) // (3*slack) - 1
    while known != adj:
        changed = False
        for u in queue:
            if adj[u] != known[u]:
                reachable = distances(known, u, cutoff)
                for v in (adj[u] - known[u]).intersection(reachable):
                    known[u].add(v)
                    known[v].add(u)
                    changed = True
        require(changed, "unresolved cycle")

    anchor = max(anchors, key=lambda t: sum(len(adj[u]) for u in t))
    classes = {v: i for i, v in enumerate(anchor)}
    while len(classes) < n:
        before = len(classes)
        for u in range(n):
            if u not in classes:
                available = set(range(4)) - {classes[v] for v in adj[u] if v in classes}
                if len(available) == 1:
                    classes[u] = available.pop()
        require(len(classes) > before, "ambiguous coloring")

    def crowded(colors):
        forward = [{v for v in adj[u] if (colors[v] - colors[u]) % 4 == 1} for u in range(n)]
        backward = [{v for v in adj[u] if u in forward[v]} for u in range(n)]
        for u in range(n):
            a = distances(forward, u, n)
            b = distances(backward, u, n)
            counts = Counter()
            for d, c in sorted((max(a[v], b[v]), colors[v]) for v in a.keys() & b.keys()):
                counts[c] += 1
                if counts[c] > 1 + 2*d*slack:
                    return True
        return False

    for rest in permutations((1, 2, 3)):
        order = (0,) + rest
        require(crowded([order[classes[v]] for v in range(n)]), "a circular order survives")
    return edges, "all six orders of the four classes exceed capacity"


def proposal(adj, gap):
    """Guess a small edge set. All the separations must be proved later."""
    n = len(adj)
    size = n // gap + 1
    for u in sorted(range(n), key=lambda x: -len(adj[x])):
        clique = [u]
        rest = adj[u].copy()
        while len(clique) < size and len(clique) + len(rest) >= size:
            v = max(rest, key=lambda x: (len(rest & adj[x]), len(adj[x])))
            clique.append(v)
            rest.intersection_update(adj[v])
        if len(clique) == size:
            return list(combinations(clique, 2)), f"{size} gaps of at least {gap} exceed {n} labels"

    # Breadth first search with a parity bit. A walk of 2r steps
    # displaces a label by at most r * (n - 2*gap) around the circle.
    slack = n - 2 * gap
    for root in range(n):
        level = {(root, 0)}
        seen = set(level)
        even = 1
        edges = []
        depth = 0
        while level and 1 + depth * slack < n:
            depth += 1
            new = set()
            for u, parity in level:
                for v in adj[u]:
                    state = (v, 1 - parity)
                    if state not in seen:
                        seen.add(state)
                        new.add(state)
                        edges.append((min(u, v), max(u, v)))
            level = new
            if depth % 2 == 0:
                even += len(level)
                capacity = 1 + depth * slack
                if even > capacity:
                    return sorted(set(edges)), f"{even} vertices within {depth} steps occupy at most {capacity} labels"
    return check_quarters(adj, gap)


def read_rows(path):
    with path.open(encoding="ascii") as stream:
        nv, nc = dimacs_header(stream)
        require(0 < nv < 2**31, "unsupported variable count")
        positive = []
        arrows = array("I")
        negative = array("I")
        row = []
        for x in dimacs_literals(stream, nv, nc):
            if x:
                row.append(x)
                continue
            if len(row) == 2:
                a, b = row
                if a < 0 and b < 0:
                    negative.extend((-a, -b))
                elif a < 0 or b < 0:
                    arrows.extend((-min(row), max(row)))
            elif len(row) > 2 and (not positive or len(row) >= len(positive[0])) and min(row) > 0:
                if positive and len(row) > len(positive[0]):
                    positive.clear()
                positive.append(row)
            row = []
    return nv, positive, arrows, negative


def check_circular(path, gap, certificate=None, *, replay=False):
    nv, columns, arrows, negative = read_rows(path)
    n = len(columns)
    require(2 <= gap <= n // 2 and all(len(row) == n for row in columns), "invalid matrix or gap")

    # A bit in reaches[v] witnesses an original implication chain from
    # the corresponding primary cell of owner[v] to v. Discard mixed
    # owners. A partial pass may miss a chain, which only weakens the proof.
    owner = array("i", [-1]) * (nv + 1)
    reaches = [0] * (nv + 1)
    for col, cells in enumerate(columns):
        for u, x in enumerate(cells):
            require(owner[x] == -1, "duplicate cell")
            owner[x] = u
            reaches[x] = 1 << col
    for i in range(0, len(arrows), 2):
        a, b = arrows[i], arrows[i + 1]
        if owner[a] < 0:
            continue
        if owner[b] == -1:
            owner[b] = owner[a]
        if owner[a] == owner[b]:
            reaches[b] |= reaches[a]
        else:
            owner[b] = -2
            reaches[b] = 0
    graph = [set() for _ in range(n)]
    if replay:
        # Only the submitted subgraph may be used. Check its complete
        # separation below, even if a smaller obstruction suffices.
        edges = certificate["edges"]
        for u, v in edges:
            require(0 <= u < n and 0 <= v < n and u != v, "invalid edge")
            require(v not in graph[u], "duplicate edge")
            graph[u].add(v)
            graph[v].add(u)
        _, reason = proposal(graph, gap)
    else:
        for i in range(0, len(negative), 2):
            u, v = owner[negative[i]], owner[negative[i + 1]]
            if u >= 0 and v >= 0 and u != v:
                graph[u].add(v)
                graph[v].add(u)
        edges, reason = proposal(graph, gap)
        if certificate is not None:
            certificate.update(gap=gap, edges=edges)

    # Each block of n bits represents a different row. Use the first
    # for the row itself. Propagate forbidden labels backwards through
    # implications, independently of how the solver checks rectangles.
    offsets = [{u: 0} for u in range(n)]
    for u, v in edges:
        offsets[u][v] = n * len(offsets[u])
    blocked = [0] * (nv + 1)
    for i in range(0, len(negative), 2):
        a, b = negative[i], negative[i + 1]
        u, v = owner[a], owner[b]
        if u < 0 or v < 0:
            continue
        if v in offsets[u]:
            blocked[a] |= reaches[b] << offsets[u][v]
        if u in offsets[v]:
            blocked[b] |= reaches[a] << offsets[v][u]
    for i in range(len(arrows) - 2, -1, -2):
        a, b = arrows[i], arrows[i + 1]
        if owner[a] == owner[b] and owner[a] >= 0:
            blocked[a] |= blocked[b]

    # Each column needs one choice. Per-row capacity one forces all n
    # rows to occur exactly once. The remaining checks prove the gaps.
    for col, cells in enumerate(columns):
        close = sum(1 << ((col + i) % n) for i in range(1 - gap, gap))
        for u, x in enumerate(cells):
            require(owner[x] == u, "ambiguous cell")
            needed = ((1 << n) - 1) ^ (1 << col)
            for v, shift in offsets[u].items():
                if v != u:
                    needed |= close << shift
            require(blocked[x] & needed == needed, f"missing exclusion in row {u}, column {col}")
    return f"{reason}, checked {n} rows and {len(edges)} edges"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("--gap", type=int, required=True)
    args = parser.parse_args()
    try:
        print(f"s VERIFIED UNSAT ({check_circular(args.cnf, args.gap)})")
    except (OSError, ValueError) as error:
        raise SystemExit(f"circular bound rejected: {error}")
