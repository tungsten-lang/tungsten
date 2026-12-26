#!/usr/bin/env python3
"""Check the elimination clauses, then search all four-covered forks."""

from itertools import combinations, permutations, product
import sys


def require(ok):
    if not ok:
        raise ValueError("missing or malformed elimination premise")


def graph(stream):
    line = next(stream)
    while line.startswith(b"c"):
        line = next(stream)
    p, cnf, variables, clauses = line.split()
    require((p, cnf) == (b"p", b"cnf"))
    nv, nc = int(variables), int(clauses)
    row = list(map(int, next(stream).split()))
    n = row[1]-row[0]+1
    require(6 <= n <= 256)
    vertices = range(n)
    pairs = list(combinations(vertices, 2))
    steps = list(permutations(vertices, 2))
    arc = 1+len(pairs)
    base = arc+n*n
    m = ((nv-base+1-len(steps))//n+10)//5
    require(6 <= m <= 192 and nv == base-1+len(steps)+n*(5*m-10))
    order = {}
    adj = {(i, j): arc+n*i+j for i, j in steps}

    def read():
        r = list(map(int, next(stream).split()))
        require(r[-1] == 0)
        return r[:-1]

    for rank, (i, j) in enumerate(pairs, 1):
        order[i, j], order[j, i] = rank, -rank
        require((read() if rank > 1 else row[:-1]) == [-adj[j, i], -adj[i, j]])
        require(read() == [-rank, -adj[j, i]] and read() == [rank, -adj[i, j]])
    for i, j, k in permutations(vertices, 3):
        require(read() == [-order[i, j], -order[j, k], order[i, k]])
        require(read() == [-adj[i, j], -adj[i, k], adj[j, k], adj[k, j]])

    forced = set()
    line = read()
    while len(line) == 2:
        r, y = line
        require(1 <= r <= len(pairs))
        i, j = pairs[r-1]
        require(y == adj[j, i] and read() == [-r, adj[i, j]])
        forced.add((i, j))
        line = read()
    # Skip the unrelated constraints between the edge list and the
    # bag-cover clauses. Count from the DIMACS header and check EOF.
    remaining = n*n+n*(9*m-28)
    used = 3*len(pairs)+2*n*(n-1)*(n-2)+2*len(forced)+1
    require(nc >= remaining+used)
    for _ in range(nc-remaining-used):
        next(stream)
    edges = []
    rows = []
    for i in vertices:
        endpoints = tuple(x-base-i*m for x in read())
        require(len(set(endpoints)) == len(endpoints) == 2 and min(endpoints) >= 0 and max(endpoints) < m)
        edges.append(endpoints)
        rows.append([read() for _ in range(n-1)])
    for i, j in pairs:
        if set(edges[i]) & set(edges[j]):
            require((i, j) in forced)
    for i, j in steps:
        require(rows[i][j-(j > i)] == [-adj[i, j], *(base+i*m+v for v in edges[j])])

    # Reconstruct the threshold recurrence by independently numbering
    # all prefix thresholds. Check the increment and overflow premises.
    wires = iter(range(nv-n*(4*m-10)+1, nv+1))
    init, overflow = [], []
    for i in vertices:
        prior = []
        for j in range(m):
            x = base+i*m+j
            if len(prior) == 4:
                overflow.append([-x, -prior[3]])
            if j == m-1:
                break
            new = [next(wires) for _ in range(min(j+1, 4))]
            init.append([-x, new[0]])
            for a, b in zip(prior, new):
                require(read() == [-a, b])
            for a, b in zip(prior, new[1:]):
                require(read() == [-a, b, -x])
            prior = new
    for r in init+overflow:
        require(read() == r)
    require(next(stream, None) is None)
    return edges


def impossible(edges):
    # Suppress degree two vertices in reverse order. Any fork cover
    # transfers across a contraction by identifying its two endpoints.
    nodes = {v: set() for e in edges for v in e}
    for a, b in edges:
        nodes[a].add(b)
        nodes[b].add(a)
    for _ in range(len(nodes)):
        v = max((x for x in nodes if len(nodes[x]) <= 2), default=None)
        if v is None:
            break
        neighbors = nodes.pop(v)
        for u in neighbors:
            nodes[u].discard(v)
            nodes[u].update(neighbors-{u})
    require(6 <= len(nodes) <= 40)
    root = max(nodes)
    forks = [set() for _ in nodes]
    for cover in combinations(nodes, 4):
        blocks = [frozenset([u]) for u in cover if u != root]
        unseen = set(nodes)-set(cover)
        while unseen:
            part = {unseen.pop()}
            pending = list(part)
            while pending:
                add = nodes[pending.pop()] & unseen
                unseen -= add
                pending.extend(add)
                part.update(add)
            if root not in part:
                blocks.append(frozenset(part))
        require(len(blocks) <= 12)
        for colors in product(range(3), repeat=len(blocks)):
            if 1 not in colors or 2 not in colors or colors.index(1) > colors.index(2):
                continue
            a, b = (frozenset().union(*(s for s, c in zip(blocks, colors) if c == j)) for j in (1, 2))
            if len(a)+len(b) > 4:
                forks[len(a)+len(b)].add((a, b))
    feasible = set()
    for layer in forks:
        for a, b in layer:
            if all(len(child) <= 4 or child in feasible for child in (a, b)):
                feasible.add(a | b)
    return frozenset(nodes)-{root} not in feasible


if __name__ == "__main__":
    with open(sys.argv[1], "rb") as source:
        edges = graph(source)
    if not impossible(edges):
        sys.exit("a covered tree remains possible")
    print("s VERIFIED UNSAT")
