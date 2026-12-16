"""Check a left-inverse contradiction by a change of basis over GF(2)."""

from collections import defaultdict
from itertools import combinations
from math import isqrt


def equations(clauses):
    """Index full parity tables. A clause forbids one signed bit pattern."""
    tables = defaultdict(set)
    for c in clauses:
        if len(c) in (2, 3) and len(set(map(abs, c))) == len(c):
            xs = tuple(sorted(map(abs, c)))
            tables[xs, (1 + sum(x < 0 for x in c)) % 2].add(frozenset(c))
    for (xs, bit), rows in tables.items():
        if len(rows) == 1 << (len(xs)-1):
            yield xs, bit


def products(clauses):
    """Index all o = (a AND b) forced by three clauses or subclauses."""
    rows = {frozenset(c) for c in clauses}
    implies = defaultdict(set)
    for c in clauses:
        if len(c) == 2:
            x, y = c
            implies[-x].add(y)
            implies[-y].add(x)
    factors, implied = set(), []
    for out, inputs in implies.items():
        for x, y in combinations(sorted(inputs), 2):
            if len({abs(out), abs(x), abs(y)}) != 3:
                continue
            row = (out, -x, -y)
            if frozenset(row) in rows:
                factors.update((x, y))
                yield out, (x, y)
            elif any(frozenset(c) in rows for c in combinations(row, 2)):
                implied.append((out, (x, y)))
    # A shortened gate can also describe a factor in terms of another
    # gate. Keep only the orientation consistent with the full gates.
    for out, pair in implied:
        if out not in factors and -out not in factors and factors.issuperset(pair):
            yield out, pair


def discover(n, clauses, wide):
    # Intersections of the two products' diagonal dot products identify
    # A[i,k] * B[k,i]. The factors occur on opposite sides of a bipartite graph.
    gates = dict(products(clauses))
    polys = {abs(x): ({x}, int(x < 0)) for x in gates}
    eqs = list(equations(clauses))
    while True:
        size = len(polys)
        for xs, bit in eqs:
            if len(xs) != 3 or sum(x in polys for x in xs) != 2:
                continue
            a, b, c = sorted(xs, key=polys.__contains__)
            polys[a] = polys[b][0] ^ polys[c][0], bit ^ polys[b][1] ^ polys[c][1]
        if size == len(polys):
            break
    left, right = [], []
    for xs, bit in eqs:
        if len(xs) == 2 and all(x in polys for x in xs):
            a, b = (polys[x] for x in xs)
            if bit ^ a[1] ^ b[1]:
                left.append(a[0] ^ b[0])
    for x in wide:
        terms, bit = polys[abs(x)]
        if bit ^ (x < 0):
            right.append(terms)
    if len(left) != n or len(right) != n:
        raise ValueError("missing diagonal")
    colors = {}
    for a, b in gates.values():
        if a in colors:
            continue
        colors[a] = 0
        while True:
            size = len(colors)
            for x, y in gates.values():
                if x in colors:
                    colors.setdefault(y, 1 - colors[x])
                if y in colors:
                    colors.setdefault(x, 1 - colors[y])
            if size == len(colors):
                break
    A, B = [[0]*n for _ in left], [[0]*n for _ in right]
    for i, u in enumerate(left):
        for j, v in enumerate(right):
            z, = u & v
            A[i][j], B[j][i] = sorted(gates[z], key=colors.get)
    return A, B


def check(nv, clauses, proof, replay):
    wide, = [row for row in clauses if len(row) > 3]
    n = isqrt(len(wide))
    if n*n != len(wide) or n > 32 or nv > 10000:
        raise ValueError("invalid dimension")
    if not replay:
        proof["A"], proof["B"] = discover(n, clauses, wide)
    A, B = proof["A"], proof["B"]
    for matrix in (A, B):
        if len(matrix) != n or any(len(row) != n for row in matrix):
            raise ValueError("invalid matrix")
        if any(type(x) is not int or not 1 <= abs(x) <= nv for row in matrix for x in row):
            raise ValueError("invalid entry")

    # Replay does not need the discovery order or the recovered diagonal.
    # Reduce claimed equalities modulo the full GF(2) span of input clauses.
    pivots = {}

    def reduce(row):
        while row.bit_length() in pivots:
            row ^= pivots[row.bit_length()]
        return row

    for xs, bit in equations(clauses):
        row = reduce(bit | sum(1 << x for x in xs))
        if row:
            pivots[row.bit_length()] = row
    gates = {tuple(sorted(pair)): z for z, pair in products(clauses)}

    def encode(x):
        return (1 << abs(x)) | int(x < 0)

    def entry(left, right, i, j):
        row = int(i == j)
        for k in range(n):
            z = gates[tuple(sorted((left[i][k], right[k][j])))]
            row ^= encode(z)
        return row

    consequences = []
    for i in range(n):
        for j in range(n):
            if reduce(entry(A, B, i, j)):
                raise ValueError("left product not proved")
            # AB = I for square matrices implies BA = I over any field.
            consequences.append(entry(B, A, i, j))
    for row in consequences:
        row = reduce(row)
        if row:
            pivots[row.bit_length()] = row
    if any(reduce(encode(x)) for x in wide):
        raise ValueError("unrefuted disjunct")
    return f"{n} by {n} inverse identity over GF(2)"
