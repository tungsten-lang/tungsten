"""Check an obstruction by disjoint paths between alternating corners.

Each edge has exactly two ends of one color, in adjacent grid cells.
The odd-degree cells must be joined by a path of that color (each
component has an even number of odd vertices). The two paths cannot
avoid a shared vertex in this planar embedding. At every shared cell
the CNF forbids every pair of incident edges of opposite colors.
"""

from collections import defaultdict
from itertools import product


def check(nv, clauses, proof, replay):
    vertices = []
    excluded = {frozenset((-a, -b)) for row in clauses if len(row) == 2
                for a, b in [row] if max(a, b) < 0}
    i = 0
    while i+1 < len(clauses):
        if all(len(c) == 2 and max(c) < 0 for c in clauses[i:i+2]):
            break
        width = max(map(len, clauses[i:i+2]))
        if not 2 <= width <= 4:
            raise ValueError("invalid width")
        block = clauses[i:i+(1 << (width-1))]
        i += len(block)
        scope = {abs(x) for row in block for x in row}
        if len(scope) != width:
            raise ValueError("invalid edge set")
        # At a four-way junction the CNF can also forbid degree four.
        parities = set()
        for signs in product((1, -1), repeat=width):
            values = {x*s for x, s in zip(scope, signs)}
            if all(values.intersection(row) for row in block):
                parities.add(signs.count(1) % 2)
        if len(parities) != 1:
            raise ValueError("missing parity clause")
        vertices.append((scope, bool(parities.pop())))

    odd = [i for i, (_, endpoint) in enumerate(vertices) if endpoint]
    if len(odd) != 4:
        raise ValueError("expected four endpoints")
    if not replay:
        height = (odd[1]+3)//2
        proof["dimensions"] = [(len(vertices)+4)//(2*height), height]
    width, height = proof["dimensions"]
    if (type(width) is not int or type(height) is not int or min(width, height) < 2
            or width*height*2 != len(vertices)+4):
        raise ValueError("invalid grid")

    corners = {(0, 0): 0, (width-1, height-1): 0, (width-1, 0): 1, (0, height-1): 1}
    endpoints = defaultdict(list)
    rows = iter(vertices)
    for cell in product(range(width), range(height)):
        colors = [corners[cell]] if cell in corners else [0, 1]
        incident = []
        for color in colors:
            scope, is_odd = next(rows)
            if is_odd != (cell in corners):
                raise ValueError("wrong endpoint")
            for x in scope:
                endpoints[x].append((color, *cell))
            incident.append(scope)
        if len(incident) == 2 and any(frozenset(pair) not in excluded for pair in product(*incident)):
            raise ValueError("paths may intersect")
    for ends in endpoints.values():
        (a, x, y), (b, u, v) = ends
        if a != b or abs(x-u)+abs(y-v) != 1:
            raise ValueError("non-grid edge")
    return f"alternating terminals in a {width} by {height} grid"
