"""Verify a treewidth obstruction from an elimination-order encoding.

The evidence is an edge-contraction sequence and a family of nonempty
vertex sets closed under every elimination of degree at most the bound.
"""

from itertools import chain, permutations


def decode(path):
    with path.open() as stream:
        tag, kind, nv, nc = stream.readline().split()
        if (tag, kind) != ("p", "cnf"):
            raise ValueError("missing header")
        nv, nc = int(nv), int(nc)

        def read():
            for _ in range(nc):
                *xs, zero = map(int, stream.readline().split())
                if zero or not xs or any(not 1 <= abs(x) <= nv for x in xs):
                    raise ValueError("malformed clause")
                yield sorted(xs)
            if stream.read().strip():
                raise ValueError("extra clauses")

        rows = read()
        first = next(rows)
        a, b, c = first
        n, base = 1+b-a, -b
        if not (3 <= n <= 256 and base > 0 and c == base+1):
            raise ValueError("invalid order variables")
        start = base + n*(n-1)//2
        vertices = range(n)
        order = [[0]*n for _ in vertices]
        for i in vertices:
            for j in range(i+1, n):
                order[i][j], order[j][i] = base, -base
                base += 1

        def arc(i, j):
            return start+i*n+j

        def expect(row, *xs):
            if sorted(xs) != row:
                raise ValueError(f"missing clause {xs}")

        # Transitivity, oriented edges and completion of later
        # neighbors to a clique imply a valid elimination ordering.
        rows = chain([first], rows)
        for i, j, k in permutations(vertices, 3):
            expect(next(rows), -order[i][j], -order[j][k], order[i][k])
        graph = {i: set() for i in vertices}
        row = next(rows)
        while len(row) == 2:
            i, j = divmod(row[0]-start, n)
            if i not in graph or i == j:
                raise ValueError("invalid edge")
            expect(row, arc(i, j), arc(j, i))
            graph[i].add(j)
            graph[j].add(i)
            row = next(rows)
        rows = chain([row], rows)
        for i, j, k in permutations(vertices, 3):
            expect(next(rows), -arc(k, i), -arc(k, j), arc(i, j), arc(j, i))
        for i, j in permutations(vertices, 2):
            expect(next(rows), -order[i][j], -arc(j, i))
        for i in vertices:
            for j in vertices:
                if i == j:
                    expect(next(rows), -arc(i, i))
                else:
                    expect(next(rows), -arc(i, j), -arc(j, i))
        row = next(rows)
        while len(row) == 1:
            row = next(rows)
        rows = chain([row], rows)
        counters = []

        def tighten(v, row):
            xs, start_bit, stride, width = counters[v]
            k = 1-row[0]-start_bit
            if not 1 <= k <= stride:
                raise ValueError("invalid threshold")
            for i, x in enumerate(xs[1:]):
                expect(row if not i else next(rows), -x, 1-start_bit-i*stride-k)
            counters[v] = xs, start_bit, stride, min(k, width)

        for v in vertices:
            # Bit (i,j) is forced if at least j+1 of the first i+1
            # outgoing arcs are present. Check a permutation of all arcs.
            initial = [next(rows) for _ in range(n-1)]
            xs = [-r[0] for r in initial]
            z = initial[0][1]
            stride = initial[1][1]-z
            if z < start+n*n or not 2 <= stride <= 32:
                raise ValueError("invalid sequential counter")
            for i, r in enumerate(initial):
                expect(r, -xs[i], z+i*stride)
            for j in range(1, stride):
                expect(next(rows), -z-j)
            for i in range(1, n-1):
                for j in range(stride):
                    expect(next(rows), -z-(i-1)*stride-j, z+i*stride+j)
            for i in range(1, n-1):
                for j in range(1, stride):
                    expect(next(rows), -xs[i], 1-z-(i-1)*stride-j, z+i*stride+j)
            for i in range(1, n):
                r = next(rows)
                if i == n-1:
                    xs.append(-r[1])
                expect(r, -xs[i], 1-z-i*stride)
            if sorted(xs) != [arc(v, j) for j in vertices]:
                raise ValueError("counter omits or duplicates an arc")
            counters.append((xs, z, stride, stride))
            tighten(v, next(rows))
        for first in rows:
            tighten(0, first)
            for v in range(1, n):
                tighten(v, next(rows))
        return graph, max(c[3] for c in counters)


def minor(graph, proof, replay):
    # Deletions and edge contractions cannot increase treewidth.
    rng = 1

    def choose(vertices, score):
        nonlocal rng
        best = min(map(score, vertices))
        ties = sorted(v for v in vertices if score(v) == best)
        rng = (rng * 1664525 + 1013904223) % (1 << 32)
        return ties[rng % len(ties)]

    if not replay:
        proof["steps"] = []
    steps = iter(proof["steps"])
    while len(graph) > 24:
        if replay:
            x, y = next(steps)
        else:
            x = choose(graph, lambda i: len(graph[i]))
            y = choose(graph[x], lambda j: len(graph[x] & graph[j])) if graph[x] else None
            proof["steps"].append([x, y])
        if y is not None and y not in graph[x]:
            raise ValueError("contraction is not an edge")
        for v in graph.pop(x):
            graph[v].remove(x)
            if y is not None and y != v:
                graph[y].add(v)
                graph[v].add(y)
    if replay and list(steps):
        raise ValueError("extra contraction")
    return [sum(1 << j for j, v in enumerate(graph) if v in row) for row in graph.values()]


def check(path, proof, replay):
    graph, k = decode(path)
    rows = minor(graph, proof, replay)
    full = (1 << len(rows))-1

    def eliminate(g, i):
        rest = ~(1 << i)
        return [(x | (g[i] if x >> i & 1 else 0)) & rest & ~(1 << j) if j != i else 0
                for j, x in enumerate(g)]

    if not replay:
        seen = set()

        def visit(mask, g):
            if not mask:
                raise ValueError("minor admits the requested width")
            if mask in seen:
                return
            seen.add(mask)
            for i, adj in enumerate(g):
                if mask >> i & 1 and adj.bit_count() <= k:
                    visit(mask ^ (1 << i), eliminate(g, i))

        visit(full, rows)
        proof["obstruction"] = sorted(seen)

    # Reconstruct each fill graph from paths through removed vertices.
    # This is independent of the order used to discover the obstruction.
    sets = set(proof["obstruction"])
    if full not in sets or not all(type(m) is int and 0 < m <= full for m in sets):
        raise ValueError("invalid obstruction")
    for mask in sets:
        for v, row in enumerate(rows):
            if mask >> v & 1:
                pending = row & ~mask
                while pending:
                    step = pending & -pending
                    adj = rows[step.bit_length()-1]
                    pending = (pending ^ step) | (adj & ~mask & ~row)
                    row |= adj
                degree = (row & mask & ~(1 << v)).bit_count()
                if degree <= k and mask ^ (1 << v) not in sets:
                    raise ValueError("unaccounted elimination")
    return f"width above {k} by {len(sets)} minor states"
