"""Check interval-graph packing by two certified scales and exhaustive tiling.

Each row of occupied sites is a nonempty interval. Within an axis, any
chain of disjoint intervals must avoid all forbidden cliques. Replacing
an interval's start by the longest scaled chain strictly to its left
preserves every separation and fits the board. Hence a model implies
a packing of the proposed rectangles, with orientations fixed.
"""

from collections import Counter
from functools import cache
from itertools import combinations, product
from math import comb, prod


def read_rows(path):
    with path.open() as stream:
        header = next(line for line in stream if not line.startswith("c")).split()
        if len(header) != 4 or header[:2] != ["p", "cnf"]:
            raise ValueError("invalid header")
        nv, nc = map(int, header[2:])
        for _ in range(nc):
            *row, end = map(int, next(stream).split())
            if end or not row or any(not 1 <= abs(x) <= nv for x in row):
                raise ValueError("bad clause")
            yield tuple(row)


def decode(path):
    rows = read_rows(path)
    for i in range(24*23+1):
        row = next(rows)
        n = len(row)
        if 3 <= n <= 24 and i == n*(n-1) and row[0] == i+1:
            break
    else:
        raise ValueError("no occupancy matrix")

    def expect(*wanted):
        if next(rows) != wanted:
            raise ValueError("missing interval constraint")

    pairs = list(combinations(range(n), 2))
    m = len(pairs)
    start = 2*m+1
    bases = range(start, start+2*n*n, n)
    if row != tuple(range(start, start+n)):
        raise ValueError("bad first interval")
    for v in bases[1:]:
        expect(*range(v, v+n))
    for v in bases:
        for a in range(v, v+n):
            for b in range(a+2, v+n):
                expect(-a, -b, a+1)
    for edge in range(1, m+1):
        expect(-edge, -m-edge)

    denied = [set(), set()]
    row = next(rows)
    while row[0] > 0:
        axis = int(row[0] > m)
        edges = {x-1-axis*m for x in row}
        if min(edges) < 0 or max(edges) >= m:
            raise ValueError("mixed axes")
        items = frozenset(v for e in edges for v in pairs[e])
        if len(edges) != comb(len(items), 2):
            raise ValueError("incomplete clique")
        denied[axis].add(items)
        row = next(rows)

    # A disjunction of joint-occupancy witnesses defines each edge.
    first = start + 2*n*n
    for e in range(2*m):
        a, b = pairs[e % m]
        x, y = bases[(e//m)*n+a], bases[(e//m)*n+b]
        for j in range(n):
            w = first + e*n + j
            if w == first:
                if row != (-w, x+j):
                    raise ValueError("missing witness")
            else:
                expect(-w, x+j)
            expect(-w, y+j)
            expect(-x-j, -y-j, w)
    for e in range(2*m):
        witnesses = range(first+e*n, first+(e+1)*n)
        for w in witnesses:
            expect(-w, e+1)
        expect(*witnesses, -e-1)
    return n, denied


def patterns(n, forbidden):
    # A count vector is forbidden directly only when every distinct
    # subset with those counts is ruled out. Supersets inherit this.
    degree = Counter(v for c in forbidden for v in c)
    labels = sorted({degree[v] for v in range(n)})
    index = [labels.index(degree[v]) for v in range(n)]
    if len(labels) > 10:
        raise ValueError("too many scale classes")
    capacities = [index.count(i) for i in range(len(labels))]
    hits = Counter()
    for row in forbidden:
        counts = [0]*len(labels)
        for v in row:
            counts[index[v]] += 1
        hits[tuple(counts)] += 1
    denied = set()
    scores = [0]*len(labels)
    allowed = []
    for t in product(*(range(c+1) for c in capacities)):
        copies = prod(comb(c, k) for c, k in zip(capacities, t))
        if hits[t] == copies or any(k and t[:i]+(k-1,)+t[i+1:] in denied for i, k in enumerate(t)):
            denied.add(t)
            for i, k in enumerate(t):
                scores[i] += copies*k//capacities[i]
        else:
            allowed.append(t)
    order = sorted(range(len(labels)), key=scores.__getitem__)
    groups = [order.index(i) for i in index]
    def reorder(ts):
        return [tuple(t[i] for i in order) for t in ts]
    return groups, reorder(allowed), reorder(denied)


def scale(groups, allowed, denied):
    size = max(groups)+1
    candidates = set(allowed)
    maximal = [t for t in allowed if not any(t[:i]+(k+1,)+t[i+1:] in candidates
                                            for i, k in enumerate(t))]
    minimal = [t for t in denied if all(t[:i]+(k-1,)+t[i+1:] in candidates
                                        for i, k in enumerate(t) if k)]
    for width in range(size, 33):
        for lengths in combinations(range(1, width+1), size):
            if (all(sum(x*k for x, k in zip(lengths, t)) <= width for t in maximal)
                    and all(sum(x*k for x, k in zip(lengths, t)) > width for t in minimal)):
                return [width, list(lengths)]
    raise ValueError("could not infer scale")


def tile(width, height, pieces):
    if sum(a*b for a, b in pieces) != width*height:
        raise ValueError("requires exact area")
    pieces.sort(key=lambda r: (r[0] > 1, r[0]*r[1], r), reverse=True)
    board = [(1 << width)-1]*height
    minimum = min(h for _, h in pieces)

    @cache
    def fill(depth, runs):
        if depth == len(pieces):
            return not runs
        length = pieces[depth][1]
        for i, run in enumerate(runs):
            if i and runs[i-1] == run:
                continue
            if run >= length:
                rest = runs[:i]+runs[i+1:]
                if run > length:
                    rest = tuple(sorted((*rest, run-length)))
                if fill(depth+1, rest):
                    return True
        return False

    def place(d, lower):
        if d == len(pieces):
            return True
        a, b = pieces[d]
        if a == 1:
            runs = []
            for x in range(width):
                length = 0
                for row in (*board, 0):
                    if row & (1 << x):
                        length += 1
                    elif length:
                        if length < minimum:
                            return False
                        runs.append(length)
                        length = 0
            return fill(d, tuple(sorted(runs)))
        # Reflect coordinates so the first piece is in the upper left
        # quarter. Order equal rectangles by their top left corners.
        for y in range(lower//width, (height-b if d else (height-b)//2)+1):
            free = board[y]
            for j in range(y+1, y+b):
                free &= board[j]
            if minimum > 1:
                if y:
                    free &= ~(board[y-1] & ~(board[y-2] if y>=2 else 0))
                if y+b < height:
                    free &= ~(board[y+b] & ~(board[y+b+1] if y+b+1 < height else 0))
            starts = free
            for j in range(1, a):
                starts &= free >> j
            if not d:
                starts &= (1 << ((width-a)//2+1))-1
            if y == lower//width:
                starts &= -1 << (lower % width)
            while starts:
                bit = starts & -starts
                starts ^= bit
                mask = bit*((1 << a)-1)
                for j in range(y, y+b):
                    board[j] ^= mask
                same = d+1 < len(pieces) and pieces[d+1] == (a, b)
                if place(d+1, y*width + bit.bit_length() if same else 0):
                    return True
                for j in range(y, y+b):
                    board[j] ^= mask
        return False

    return place(0, 0)


def check(path, proof, replay):
    n, forbidden = decode(path)
    dimensions, sides = [], []
    for key, denied in zip(("horizontal", "vertical"), forbidden):
        groups, allowed, excluded = patterns(n, denied)
        if not replay:
            proof[key] = scale(groups, allowed, excluded)
        limit, lengths = proof[key]
        if (type(limit) is not int or not 1 <= limit <= 32 or len(lengths) != max(groups)+1 or
                any(type(x) is not int or not 1 <= x <= limit for x in lengths) or
                any(sum(x*k for x, k in zip(lengths, t)) > limit for t in allowed)):
            raise ValueError("invalid interval scale")
        dimensions.append(limit)
        sides.append([lengths[i] for i in groups])
    if tile(*dimensions, list(zip(*sides))):
        raise ValueError("packing exists")
    return f"no tiling by {n} rectangles"
