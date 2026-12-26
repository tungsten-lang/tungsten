#!/usr/bin/env python3
"""Independently check counting contradictions against a DIMACS input.

The requested family is only a parsing hint. Each check reconstructs a
sufficient subset of the input clauses. Extra clauses can only strengthen
the contradiction. Failure to find a bound leaves the input undecided.
"""

import argparse
from collections import Counter, defaultdict, deque
from itertools import combinations, product
from math import comb, gcd, isqrt
from pathlib import Path

from check_output import parse_cnf


def require(condition, message):
    if not condition:
        raise ValueError(message)


def word_domains(nvars, clauses):
    """Search the actual forbidden tuples, without inferring a common graph."""
    width = min(map(len, clauses), default=0)
    require(1 <= width <= 6, "unsupported word width")
    groups = sorted({tuple(sorted(map(abs, row))) for row in clauses if len(row) == width})
    index = {v: (i, 1 << j) for i, group in enumerate(groups) for j, v in enumerate(group)}
    count = len(groups)
    require(len(index) == count * width == nvars and 2 <= count <= 64, "invalid word partition")
    full = (1 << (1 << width)) - 1
    domains = [full] * count
    allowed = [[[full] * count for _ in range(1 << width)] for _ in groups]
    for row in clauses:
        values = defaultdict(int)
        for x in row:
            group, bit = index[abs(x)]
            values[group] |= bit if x < 0 else 0
        require(len(values) in (1, 2) and len(set(map(abs, row))) == len(row) == width * len(values),
                "expected complete unary or binary tuples")
        if len(values) == 1:
            a, x = values.popitem()
            domains[a] &= ~(1 << x)
        else:
            (a, x), (b, y) = values.items()
            allowed[a][x][b] &= ~(1 << y)
            allowed[b][y][a] &= ~(1 << x)
    return width, domains, allowed


def check_words(nvars, clauses, trace=None):
    width, domains, allowed = word_domains(nvars, clauses)

    def bits(mask):
        while mask:
            bit = mask & -mask
            yield bit.bit_length() - 1
            mask -= bit

    # Try smaller domains first. Break ties by the number of surviving
    # pairs. Each recursive call removes just the tuples a clause forbids.
    sizes = [sum((mask & domains[b]).bit_count() for x in bits(domains[a])
                 for b, mask in enumerate(table[x])) for a, table in enumerate(allowed)]

    def possible(remaining):
        if not remaining:
            return True
        a, domain = min(remaining, key=lambda item: item[1].bit_count())
        if trace is not None:
            trace.write(bytes([a]))
        rest = [(b, mask) for b, mask in remaining if b != a]
        for x in bits(domain):
            table = allowed[a][x]
            child = []
            for b, mask in rest:
                viable = mask & table[b]
                if not viable:
                    break
                child.append((b, viable))
            else:
                if possible(child):
                    return True
        return False

    order = sorted(enumerate(domains), key=lambda item: sizes[item[0]])
    require(not possible(order), "word assignment exists")
    return f"exhausted {len(domains)} words of {width} bits"


def check_cover(nvars, clauses):
    """Charge clique demands to the inputs of a sequential at-most counter."""
    edges = defaultdict(set)
    present = set()
    for row in clauses:
        present.add(tuple(sorted(row)))
        if len(row) == 2 and min(row) > 0 and row[0] != row[1]:
            u, v = row
            edges[u].add(v)
            edges[v].add(u)
    n = len(edges)
    require(n >= 3 and max(edges) == n, "expected consecutive graph inputs")
    k, rem = divmod(nvars - n, n - 1)
    require(not rem and 0 < k < n, "invalid counter dimensions")

    def threshold(i, j):
        return n + (i - 1) * k + j

    # The j-th threshold must be true after at least j true inputs.
    # The reverse implications and unreachable thresholds are unnecessary.
    for i in range(1, n):
        require((-i, threshold(i, 1)) in present, "missing first threshold")
        if i > 1:
            for j in range(1, min(i - 1, k) + 1):
                prev = threshold(i - 1, j)
                require((-prev, threshold(i, j)) in present, "missing carry")
                if j < k:
                    require((-prev, -i, threshold(i, j + 1)) in present, "missing increment")
    for i in range(k + 1, n + 1):
        require((-threshold(i - 1, k), -i) in present, "missing overflow exclusion")

    # An edge with mutually adjacent common neighbors exposes a clique.
    cliques = set()
    for u in edges:
        for v in edges[u]:
            if v > u:
                group = frozenset({u, v} | (edges[u] & edges[v]))
                if all(group - {x} <= edges[x] for x in group):
                    cliques.add(group)
    incidence = Counter(v for group in cliques for v in group)
    demand = sum(len(group) - 1 for group in cliques)
    capacity = k * max(incidence.values(), default=0)
    require(demand > capacity, "clique demand does not exceed the counter bound")
    return f"{len(cliques)} cliques, demand {demand} exceeds capacity {capacity}"


def components(vertices, neighbors):
    remaining = set(vertices)
    while remaining:
        group = {remaining.pop()}
        queue = list(group)
        for v in queue:
            new = remaining.intersection(neighbors[v])
            remaining.difference_update(new)
            group.update(new)
            queue.extend(new)
        yield group


def plane_rounds(clauses):
    """Recover label tables and the literal witnessing each agreement."""
    by_support = defaultdict(list)
    for row in clauses:
        if len(row) == 7 and len(set(map(abs, row))) == 7:
            by_support[frozenset(map(abs, row))].append(frozenset(row))

    # Three bits always compared together propose a word. For each
    # comparator one literal stays fixed as the two words vary.
    signatures = defaultdict(set)
    comparisons = []
    for support, rows in by_support.items():
        common = frozenset.intersection(*rows)
        require(len(common) == 1 and len(rows) == 8, "incomplete comparator")
        flag, = common
        bits = support - {abs(flag)}
        for v in bits:
            signatures[v].add(len(comparisons))
        comparisons.append((bits, flag, rows))
    words = defaultdict(set)
    for v, signature in signatures.items():
        words[frozenset(signature)].add(v)
    require(len(words) == 216 and all(len(w) == 3 for w in words.values()), "invalid word count")
    owner = {v: i for i, w in enumerate(words.values()) for v in w}
    neighbors = defaultdict(set)
    matches = {}
    for bits, flag, rows in comparisons:
        pair = frozenset(owner[v] for v in bits)
        require(len(pair) == 2 and pair not in matches, "invalid word comparison")
        a, b = pair
        neighbors[a].add(b)
        neighbors[b].add(a)
        matches[pair] = flag, rows

    # Use triangles to propose rounds and other edges to align players.
    # Verify the whole grid and all necessary exclusions below.
    same_round = {i: {j for j in adj if neighbors[j] & adj} for i, adj in neighbors.items()}
    rounds = list(components(neighbors, same_round))
    players = list(components(neighbors, {i: adj - same_round[i] for i, adj in neighbors.items()}))
    require(len(rounds) == 6 and len(players) == 36, "invalid plane dimensions")
    bits_of = list(words.values())
    code_bits = [bits | {-v for v in bits} for bits in bits_of]
    for group in rounds:
        require(all(len(group & p) == 1 for p in players), "missing player")
        line = [next(iter(group & p)) for p in players]
        # Choose an arbitrary anchor. Its 8 assignments label assignments
        # of each other word. Check every label on every pair explicitly.
        anchor = line[0]
        codes = {anchor: [frozenset(code) for code in product(*[(v, -v) for v in bits_of[anchor]])]}
        for v in line[1:]:
            pair = frozenset((anchor, v))
            require(pair in matches, "missing anchor comparison")
            flag, rows = matches[pair]
            images = {row & code_bits[anchor]: row - {flag} - code_bits[anchor] for row in rows}
            require(len(images) == len(set(images.values())) == 8, "invalid code bijection")
            codes[v] = [images[c] for c in codes[anchor]]
        pairs = [frozenset(pair) for pair in combinations(line, 2)]
        require(all(pair in matches for pair in pairs), "missing pair comparison")
        yield {"labels": [[sorted(c) for c in codes[v]] for v in line],
               "agreements": [matches[pair][0] for pair in pairs]}


def check_plane(nvars, clauses, certificate=None, *, replay=False):
    """Prove a necessary affine plane of order six directly from equality clauses."""
    rounds = certificate["rounds"] if replay else list(plane_rounds(clauses))
    if not replay and certificate is not None:
        certificate["rounds"] = rounds
    require(len(rounds) == 6, "missing round")
    implications = defaultdict(set)
    units = set()
    for row in clauses:
        if len(row) == 2:
            a, b = row
            implications[-a].add(b)
            implications[-b].add(a)
        elif len(row) == 1:
            units.add(row[0])

    def closure(literals):
        seen = set(literals)
        queue = list(seen)
        for x in queue:
            queue.extend(implications[x] - seen)
            seen.update(implications[x])
        return seen

    rows = {frozenset(row) for row in clauses if len(row) == 7}
    local = {frozenset(row) for row in clauses if 1 <= len(row) <= 3}
    flags = defaultdict(list)
    for group in rounds:
        labels, events = group["labels"], group["agreements"]
        require(len(labels) == 36 and len(events) == comb(36, 2), "bad round size")
        codes = [[frozenset(code) for code in row] for row in labels]
        for table in codes:
            require(len(table) == len(set(table)) == 8, "wrong label count")
            bits = set(map(abs, table[0]))
            require(len(bits) == 3 and min(bits) > 0 and max(bits) <= nvars and
                    all(len(c) == 3 and set(map(abs, c)) == bits for c in table), "incomplete labels")
        possible = {i for table in codes for i, code in enumerate(table)
                    if not any(frozenset(part) in local for k in (1, 2, 3) for part in combinations(code, k))}
        require(len(possible) <= 6, "too many group labels")
        for (a, b), flag in zip(combinations(range(36), 2), events):
            for i in possible:
                require(codes[a][i] | codes[b][i] | {flag} in rows, "missing agreement clause")
            flags[a, b].append(flag)

    forced = closure(units)
    fixed = defaultdict(set)
    for (a, b), events in flags.items():
        live = [x for x in events if -x not in forced]
        for x, y in combinations(live, 2):
            require(-y in closure([x]), "pair can meet twice")
        if not live:
            fixed[a].add(b)
            fixed[b].add(a)
    for group in components(range(36), fixed):
        require(len(group) == 6 and all(group - {a} <= fixed[a] for a in group), "missing fixed class")
    # Including this fixed partition, 7 rounds each consume at least
    # 6*C(6,2) pairs. Equality forces an affine plane. Its projective
    # completion has incidence matrix A with AA^T = 6I + J. Modulo 3,
    # rank(A) >= 22 since det(A)^2 = 49*6^42. Differences of rows
    # therefore span a totally isotropic subspace of dimension >= 21
    # in the 42-dimensional sum-zero space. Its Gram determinant is
    # 43 = 1 mod 3, but a basis starting with 21 such vectors gives
    # determinant (-1)^21 times a nonzero square, i.e. 2 mod 3.
    return "seven partitions imply an impossible plane of order six"


def rectangle_grid(nvars, clauses):
    """Recover the grid, then check each choice and each forbidden rectangle."""
    # Binary exclusions reveal the polarity of each choice. Reconstruct
    # cells from positive rows and colors from the rectangle components.
    signs = {-lit for row in clauses if len(row) == 2 for lit in row}
    require(len(signs) == nvars and not any(-x in signs for x in signs), "ambiguous polarity")
    cells = [row for row in clauses if row and all(x in signs for x in row)]
    require(cells and sum(map(len, cells)) == nvars, "missing cell clauses")
    k = len(cells[0])
    require(k >= 2 and all(len(row) == k for row in cells), "inconsistent palette")
    cell = {x: i for i, row in enumerate(cells) for x in row}
    require(cell.keys() == signs, "cells do not partition choices")
    rects = {frozenset(-x for x in row) for row in clauses
             if len(row) == 4 and all(-x in signs for x in row)}
    same = defaultdict(set)
    counts = Counter()
    for group in rects:
        for u in group:
            same[u].update(group)
        counts.update(combinations(sorted(cell[x] for x in group), 2))
    colors = {x: c for c, group in enumerate(components(signs, same)) for x in group}
    grid = [{colors[x]: x for x in row} for row in cells]
    require(all(row.keys() == set(range(k)) for row in grid), "inconsistent colors")

    # Diagonal pairs belong to one rectangle per color. Pairs sharing
    # a line belong to more. Only the final explicit rectangle tests
    # depend on the inferred coordinates.
    lines = defaultdict(set)
    for (a, b), count in counts.items():
        if count > k:
            lines[a].add(b)
            lines[b].add(a)
    axes = list(components(lines[0], lines))
    require(len(axes) == 2, "missing grid axes")
    rows, cols = ([0, *sorted(axis)] for axis in axes)
    require(len(rows) * len(cols) == len(cells), "wrong grid size")
    points = {}
    for i, j in product(rows, cols):
        if not i or not j:
            points[i, j] = i or j
        else:
            corner = (lines[i] & lines[j]) - {0}
            require(len(corner) == 1, "ambiguous grid intersection")
            points[i, j] = corner.pop()
    require(len(set(points.values())) == len(cells), "duplicate grid cell")
    for ij, ab in product(combinations(rows, 2), combinations(cols, 2)):
        corners = [grid[points[x]] for x in product(ij, ab)]
        for color in range(k):
            require(frozenset(c[color] for c in corners) in rects, "missing forbidden rectangle")
    return [[grid[points[i, j]] for j in cols] for i in rows]


def check_rectangle(nvars, clauses):
    grid = rectangle_grid(nvars, clauses)
    rows, cols = grid, grid[0]
    k = len(grid[0][0])

    # In a line of length m, equal color classes minimize equal-color
    # pairs. A parallel line cannot reuse the same pair in that color.
    for m, parallel in ((len(rows), len(cols)), (len(cols), len(rows))):
        q, r = divmod(m, k)
        demand = parallel * (k * comb(q, 2) + r * q)
        capacity = k * comb(m, 2)
        if demand > capacity:
            return f"{parallel} lines of {m}, {demand} pairs exceed capacity {capacity}"
        if demand == capacity:
            # Equality forces balanced lines and consumes every pair.
            # At one fixed position each color must meet all m-1 others.
            # Each occurrence meets at most ceil(m/k)-1 of them.
            per = (m - 1) // k
            need = (m - 2 + per) // per
            if k * need > parallel:
                return f"equality requires {k} colors at least {need} times in {parallel} cells"
    raise ValueError("no rectangle counting contradiction")


def disagreement_counter(nvars, clauses):
    """Prove the bound on error bits from the asserted final counter flag."""
    binaries = [row for row in clauses if len(row) == 2]
    require(binaries, "missing counter")
    first, flag = sorted(-x for x in binaries[0])
    n = first - 2
    m = 2 * n
    require(2 <= n <= 48 and flag > 3 * n, "invalid sample count")
    candidates = [t for t in range(min(9, m)) if (t + 1) * (m - t) == nvars - flag + 2]
    require(candidates, "unknown counter size")
    limit = candidates[0]
    rows = {tuple(sorted(row)) for row in clauses}
    prev = {}
    for j in range(limit + 1):
        current = {}
        for i in range(j, m + j - limit):
            x = n + 1 + i
            if i == 0:
                current[0] = -x
                continue
            # flag means at most j errors through sample i. Under that
            # flag the previous prefix has at most j, or j-1 if x is set.
            if i > j:
                require((-flag, current[i - 1]) in rows, "missing prefix bound")
            clause = [-flag, -x]
            if j:
                clause.append(prev[i - 1])
            require(tuple(sorted(clause)) in rows, "missing conditional prefix bound")
            current[i] = flag
            flag += 1
        prev = current
    require(prev[m - 1] == nvars and (nvars,) in rows, "missing final bound")
    return n, limit


def syndromes(columns, bound):
    yield 0
    for size in range(1, bound + 1):
        for values in combinations(columns, size):
            value = 0
            for x in values:
                value ^= x
            yield value


def parity_premises(n, clauses, max_width=4):
    groups = defaultdict(set)
    for row in clauses:
        if 2 <= len(row) <= max_width:
            support = frozenset(map(abs, row))
            if len(support) == len(row):
                groups[support].add(frozenset(-x for x in row if x < 0))

    # A complete parity class of falsifying patterns proves one XOR.
    # Put the error coordinates below all other variables in the basis.
    for support, patterns in groups.items():
        if len(patterns) != 1 << (len(support) - 1):
            continue
        parities = {len(pattern) % 2 for pattern in patterns}
        if len(parities) != 1:
            continue
        equation = 1 - parities.pop()
        for v in support:
            bit = v - n if n < v <= 3 * n else v + 2 * n
            equation |= 1 << bit
        yield equation


def eliminate(premises, width):
    """Return error checks with the XOR of premise indices proving each one."""
    basis = {}
    for i, equation in enumerate(premises):
        used = 1 << i
        while equation > 1:
            pivot = equation.bit_length() - 1
            if pivot not in basis:
                basis[pivot] = equation, used
                break
            equation ^= basis[pivot][0]
            used ^= basis[pivot][1]
        if equation == 1:
            return [(equation, used)]
    return [pair for bit, pair in basis.items() if bit <= width]


def paired_disjunctions(clauses):
    """Recover clauses over y_i = (x_{2i-1} or x_{2i}) by distribution."""
    variants = defaultdict(set)
    for row in clauses:
        if not 2 <= len(row) <= 16:
            continue
        positive = {x for x in row if x > 0}
        negative = {-x for x in row if x < 0}
        pos = frozenset((x+1)//2 for x in positive)
        neg = frozenset((x+1)//2 for x in negative)
        if len(positive) == 2*len(pos) and len(negative) == len(neg) and pos.isdisjoint(neg):
            variants[pos, neg].add(frozenset(negative))
    # A negative occurrence needs both ways of choosing one member
    # of its pair, in every combination with the other negative pairs.
    for (pos, neg), choices in variants.items():
        if len(choices) == 1 << len(neg):
            yield [*pos, *(-v for v in neg)]


def check_tseitin(nvars, clauses):
    """An inconsistent subset of exact parity constraints suffices."""
    require(nvars <= 8192, "too many variables for parity replay")
    for kind, rows in (("original", clauses), ("paired OR", paired_disjunctions(clauses))):
        equations = list(parity_premises(0, rows, max_width=8))
        for value, used in eliminate(equations, 0):
            if value == 1:
                return f"{used.bit_count()} {kind} parity equations sum to a contradiction"
    raise ValueError("no parity contradiction")


def check_parity(nvars, clauses, certificate=None, *, replay=False):
    """Eliminate every variable except the errors and split by error weight."""
    n, limit = disagreement_counter(nvars, clauses)
    premises = list(parity_premises(n, clauses))
    if replay:
        checks = []
        for target, indices in certificate["xor"]:
            total = 0
            for index in indices:
                require(0 <= index < len(premises), "unknown XOR premise")
                total ^= premises[index]
            require(total == target and 0 < total < 2**(2*n+1), "invalid XOR derivation")
            checks.append(total)
    else:
        derived = eliminate(premises, 2*n)
        checks = [row for row, _ in derived]
        if certificate is not None:
            certificate["xor"] = [[row, [i for i in range(len(premises)) if (used >> i) & 1]]
                                  for row, used in derived]
    if 1 in checks:
        return "contradictory parity equations"
    require(checks, "missing error equations")
    columns = [sum(((row >> bit) & 1) << i for i, row in enumerate(checks))
               for bit in range(2 * n + 1)]
    # A word of weight <= limit can be split into two subsets with these
    # size bounds. Their syndromes must XOR to the constant column.
    small = set(syndromes(columns[1:], limit // 2))
    for other in syndromes(columns[1:], limit - limit // 2):
        require(columns[0] ^ other not in small, "low-weight syndrome is possible")
    return f"{len(checks)} parity checks exclude up to {limit} errors"


def timetable_minimum(clauses, end):
    """Walk back an asserted prefix threshold and check both reverse implications."""
    last = clauses[end][0]
    k = last - max(clauses[end - 1])
    require(2 <= k <= 16, "unsupported minimum")
    slots = []
    while end >= k and len(clauses[end - k]) == 3:
        require(end >= 2 * k - 1, "truncated counter")
        first = last - k + 1
        inputs = set(clauses[end - k]) - {-first, first - k}
        require(len(inputs) == 1 and min(inputs) > 0, "missing counter input")
        x = inputs.pop()
        for i in range(k):
            flag = first + i
            require(set(clauses[end - k + i]) == {-flag, flag - k, x}, "missing input implication")
            if i:
                require(set(clauses[end - 2 * k + i]) == {-flag, flag - k - 1}, "missing carry implication")
        slots.append(x)
        last -= k
        end -= 2 * k - 1
    require(end >= k and last >= k, "missing initial counter")
    start = sorted(clauses[end - k])
    require(len(start) == 2 and start[0] == -(last - k + 1) and start[1] > 0, "bad first input")
    require(all(clauses[end - i - 1] == [-last + i] for i in range(k - 1)), "bad initial flags")
    slots.append(start[1])
    require(len(slots) >= k and len(set(slots)) == len(slots), "invalid slot list")
    return k, tuple(reversed(slots))


def timetable_group(nvars, clauses):
    """Pack mandatory events into columns of mutually incompatible choices."""
    courses = []
    ends = []
    owner = {}
    for i, row in enumerate(clauses):
        if len(row) != 1 or row[0] <= 0 or not i or len(clauses[i - 1]) != 3 or -row[0] not in clauses[i - 1]:
            continue
        need, slots = timetable_minimum(clauses, i)
        require(all(x not in owner for x in slots), "shared slot variable")
        owner.update(dict.fromkeys(slots, len(courses)))
        courses.append((need, slots))
        ends.append(row[0])
    require(courses, "no lower bounds")
    rows = [r for r in clauses if 2 <= len(r) <= 16 and min(r) > 0 and not owner.keys() & set(r)]
    choices = set().union(*rows)
    implies = defaultdict(list)
    events = defaultdict(dict)
    for row in clauses:
        if len(row) == 2:
            a, b = row
            implies[-a].append(b)
            implies[-b].append(a)
        if len(row) not in (2, 3):
            continue
        neg = [-x for x in row if x < 0]
        if len(neg) != 2:
            continue
        a, b = neg
        if b in choices:
            a, b = b, a
        if a in choices and b in owner:
            # Zero marks a direct exclusion of this choice at this time.
            events[a].setdefault(b, []).append(0 if len(row) == 2 else max(row))

    def closure(heads):
        seen = set(heads)
        queue = list(seen)
        for x in queue:
            for y in implies.get(x, ()):
                if y not in seen:
                    seen.add(y)
                    queue.append(y)
        return seen

    # A course must choose at least one alternative. Use just one such
    # clause per course. Column positions are guesses until every pair
    # of events at the same slot has contradictory consequences.
    domains = {}
    for row in rows:
        groups = {owner[x] for q in row for x in events[q]}
        if len(groups) == 1:
            g = groups.pop()
            if all(len(events[q]) == len(courses[g][1]) for q in row):
                domains[g] = row
    effects = {q: {i: closure(events[q][x]) for i, x in enumerate(courses[g][1]) if 0 not in events[q][x]}
               for g, row in domains.items() for q in row}

    def exclusive(a, b):
        left, right = effects[a], effects[b]
        return all(any(-x in right[i] for x in left[i]) for i in left.keys() & right.keys())

    while domains:
        root = min(domains)
        columns = [[q] for q in domains.pop(root)]
        demand, slots = courses[root]
        selected = [root]
        for g, row in list(domains.items()):
            if len(row) != len(columns) or len(courses[g][1]) != len(slots):
                continue
            if all(exclusive(a, b) for a, col in zip(row, columns) for b in col):
                for a, col in zip(row, columns):
                    col.append(a)
                demand += courses[g][0]
                selected.append(g)
                del domains[g]
        capacity = len(slots) * len(columns)
        if demand > capacity:
            return [(*courses[g], ends[g]) for g in selected], columns
    raise ValueError("no overfull timetable")


def check_timetable(nvars, clauses):
    courses, columns = timetable_group(nvars, clauses)
    demand = sum(k for k, _, _ in courses)
    return f"{len(courses)} courses require {demand} events in {len(columns)} x {len(courses[0][1])} cells"


def square_gate(output, rows):
    """Exhaust the local truth table independently of literal order."""
    inputs = tuple(sorted({abs(x) for row in rows for x in row} - {output}))
    require(1 <= len(inputs) <= 3, "unsupported square gate")
    table = []
    for bits in product((0, 1), repeat=len(inputs)):
        allowed = []
        for y in (0, 1):
            state = dict(zip(inputs + (output,), bits + (y,)))
            if all(any(state[abs(x)] == (x > 0) for x in row) for row in rows):
                allowed.append(y)
        require(len(allowed) == 1, "incomplete gate")
        table.append(str(allowed[0]))
    return "".join(table), inputs


def check_square(nvars, clauses, certificate=None, *, replay=False):
    """Expand the output difference over the integers and take a gcd."""
    zero = {-row[0] for row in clauses if len(row) == 1 and row[0] < 0}
    rows = [row for row in clauses if len(row) > 1]
    pairs = []
    while len(rows) >= 2 and len(rows[-1]) == 2:
        a, b = rows[-1]
        if a <= 0 or b >= 0 or rows[-2] != [-a, -b]:
            break
        pairs.append((a, -b))
        del rows[-2:]
    width, odd = divmod(len(pairs), 2)
    require(2 <= width <= 40 and not odd, "missing square comparison")
    groups = defaultdict(list)
    for row in rows:
        groups[max(map(abs, row))].append(row)
    gates = {v: square_gate(v, group) for v, group in groups.items()}

    weights = Counter()
    terms = Counter()
    constant = 0
    for i, (a, b) in enumerate(reversed(pairs)):
        weights[a] += 1 << i
        weights[b] -= 1 << i
    carries = {"0110": "0001", "1001": "0111", "01101001": "00010111"}
    # A proof supplies an elimination order. Each operation is checked
    # against the truth table, and no nonmultiple may remain at the end.
    order = certificate["eliminate"] if replay else range(nvars, width, -1)
    steps = []
    for v in order:
        require(width < v <= nvars, "invalid elimination wire")
        if replay:
            require(weights[v] and (v in zero or v in gates), "spurious elimination")
        if v in zero:
            if weights[v]:
                steps.append(v)
            weights.pop(v, None)
            continue
        if v not in gates or not weights[v]:
            continue
        steps.append(v)
        z = weights.pop(v)
        table, inputs = gates[v]
        if table == "01":
            weights[inputs[0]] += z
        elif table == "10":
            constant += z
            weights[inputs[0]] -= z
        elif table == "0001":
            terms[inputs] += z
        else:
            require(table in carries and gates.get(v-1) == (carries[table], inputs),
                    "missing matching carry")
            constant += z if table == "1001" else 0
            for x in inputs:
                weights[x] += z
            weights[v-1] -= 2*z

    # Check the exact square, including diagonal terms, before reduction.
    for i in range(width):
        require(weights.pop(i+1, 0) == 4**i, "wrong diagonal")
        for j in range(i+1, width):
            require(terms.pop((i+1, j+1), 0) == 2**(i+j+1), "wrong cross term")
    require(not any(terms.values()), "unexplained product")
    p = gcd(*weights.values())
    require(3 <= p < 2**40 and all(p % d for d in range(2, isqrt(p)+1)), "expected a prime gcd")
    target = -constant % p
    if replay:
        require((certificate["prime"], certificate["residue"]) == (p, target), "wrong residue")
    elif certificate is not None:
        certificate.update(eliminate=steps, prime=p, residue=target)
    require(pow(target, (p-1)//2, p) == p-1, "square residue not excluded")
    return f"{target} is not a square modulo {p} ({width} input bits)"


def check_tensor(nvars, clauses, certificate=None, *, replay=False):
    """Reconstruct product equations by support, then eliminate columns over GF(2)."""
    pairs = {frozenset(row) for row in clauses if len(row) == 2}
    gates, xors = {}, defaultdict(set)
    for row in clauses:
        if len(row) == 4:
            outputs = [v for v in row if v > 0]
            factors = sorted(-v for v in row if v < 0)
            require(len(outputs) == 1 and len(factors) == 3, "expected a product")
            v, = outputs
            require(all(frozenset((-v, x)) in pairs for x in factors), "incomplete product")
            gates[v] = factors
        elif len(row) == 3:
            key = tuple(sorted(map(abs, row)))
            require(len(set(key)) == 3, "repeated XOR variable")
            xors[key].add(tuple(x for x in key if -x in row))

    # Connected XOR equations sum to one output. A variable contributes
    # to the boundary exactly when it occurs an odd number of times.
    neighbors = defaultdict(set)
    equations = defaultdict(list)
    for key, negative in xors.items():
        for v in key:
            neighbors[v].update(key)
        parities = {len(t) % 2 for t in negative}
        require(len(negative) == 4 and len(parities) == 1, "incomplete XOR")
        equations[key[0]].append((key, 1 - parities.pop()))
    axes = [set(), set(), set()]
    tensor = {}
    widths = set()
    for part in components(neighbors, neighbors):
        boundary = set()
        value = 0
        for v in part:
            for key, rhs in equations[v]:
                boundary.symmetric_difference_update(key)
                value ^= rhs
        require(boundary and boundary <= gates.keys(), "unexplained parity wire")
        # Any term and factor ordering suffices if every axis vector
        # repeats exactly throughout the complete rectangular array.
        point = tuple(zip(*sorted(gates[v] for v in boundary)))
        widths.add(len(boundary))
        require(point not in tensor, "duplicate cell")
        tensor[point] = value
        for labels, x in zip(axes, point):
            labels.add(x)
    require(len(widths) == 1, "inconsistent term count")
    terms = widths.pop()
    a, b, c = map(sorted, axes)
    require(len(tensor) == len(a)*len(b)*len(c), "incomplete tensor")
    columns = [sum(tensor[x, y, z] << i for i, (x, y) in enumerate(product(a, b))) for z in c]
    if replay:
        # A left inverse on more than 'terms' columns proves the
        # rank obstruction by dot products alone.
        indices, dual = certificate["columns"], certificate["dual"]
        require(len(indices) == len(dual) > terms, "insufficient minor")
        for i, index in enumerate(indices):
            require(0 <= index < len(columns), "invalid column")
            for j, row in enumerate(dual):
                require((columns[index] & row).bit_count() % 2 == (i == j), "invalid left inverse")
        return f"rank at least {len(indices)} exceeds {terms} terms"
    basis = {}
    indices = []
    for i, column in enumerate(columns):
        while column:
            top = column.bit_length()
            if top not in basis:
                basis[top] = column
                indices.append(i)
                break
            column ^= basis[top]
    require(len(basis) > terms, "insufficient matrix rank")
    if certificate is not None:
        # Reduce the independent columns to unit vectors by row
        # operations on the augmented matrix [columns | I].
        m = len(indices)
        rows = [sum(((columns[j] >> r) & 1) << i for i, j in enumerate(indices)) | (1 << (m+r))
                for r in range(len(a)*len(b))]
        for i in range(m):
            k = next(j for j in range(i, len(rows)) if rows[j] & (1 << i))
            rows[i], rows[k] = rows[k], rows[i]
            for j, row in enumerate(rows):
                if i != j and row & (1 << i):
                    rows[j] ^= rows[i]
        certificate.update(columns=indices, dual=[row >> m for row in rows[:m]])
    return f"{len(a)} by {len(b)} by {len(c)} tensor, matrix rank {len(basis)} exceeds {terms} terms"


def transition_groups(nvars, clauses):
    """Trace necessary events over the actual layers and prove their capacity."""
    units = {row[0] for row in clauses if len(row) == 1}
    state = 0
    while state + 1 in units or -state - 1 in units:
        state += 1
    require(1 < state < nvars, "missing initial state")
    # The most frequent displacement between a negative head and an
    # earlier positive fact proposes the step size. No repeated layout
    # is assumed. Each fact and exclusion is checked at each time.
    shifts = Counter(-row[0] - row[-1] for row in clauses
                     if len(row) >= 4 and row[0] < -state and 0 < row[-1] <= state)
    require(shifts, "missing transitions")
    stride = shifts.most_common(1)[0][0]
    require(stride > state and (nvars - state) % stride == 0, "incomplete horizon")
    steps = (nvars - state) // stride
    graph = defaultdict(list)
    sources = defaultdict(dict)
    for row in clauses:
        if len(row) == 2:
            a, b = row
            graph[-a].append(b)
            graph[-b].append(a)
        elif len(row) >= 4 and row[0] < 0 and row[-1] > 0 and -row[0] == row[-1] + stride:
            t, i = divmod(row[-1] - 1, stride)
            i += 1
            if i <= state and -i in units and all(t * stride + state < x <= (t + 1) * stride
                                                 for x in row[1:-1]):
                sources[i][t] = set(row[1:-1])
    facts = {i for i, times in sources.items() if set(times) == set(range(steps))}
    needed = {i for i in facts if i + steps * stride in units}
    pending = sorted(needed)
    for i in pending:
        # A first achievement needs some producer. Each common
        # precondition must have been achieved at an earlier time.
        common = facts - needed
        for t, actions in sources[i].items():
            for a in actions:
                common.intersection_update(x - t * stride for x in graph[a])
        needed.update(common)
        pending.extend(sorted(common))
    require(len(needed) > steps, "insufficient demand")
    return pending, sources, steps, stride, state, units, graph


def check_transitions(nvars, clauses):
    needed, sources, steps, stride, state, units, graph = transition_groups(nvars, clauses)

    for t in range(steps):
        groups = [sources[i][t] for i in needed]
        actions = sorted(set().union(*groups))
        require(len(actions) == sum(map(len, groups)), "an action serves two facts")
        # Propagate all singleton assumptions together as bitsets. A
        # unit is true under every assumption. Restricting the graph
        # to this step can only weaken the exclusions.
        full = (1 << len(actions)) - 1
        seen = defaultdict(int, {a: 1 << i for i, a in enumerate(actions)})
        lo, hi = t * stride, (t + 1) * stride + state
        for x in units:
            if lo < abs(x) <= hi:
                seen[x] = full
        queue = deque(seen)
        queued = set(queue)
        while queue:
            x = queue.popleft()
            queued.remove(x)
            for y in graph.get(x, ()):
                if lo < abs(y) <= hi and seen[x] & ~seen[y]:
                    seen[y] |= seen[x]
                    if y not in queued:
                        queue.append(y)
                        queued.add(y)
        failed = 0
        for x, mask in seen.items():
            if x > 0:
                failed |= mask & seen.get(-x, 0)
        for i, a in enumerate(actions):
            bit = 1 << i
            require(failed & bit or (seen[-a] | failed | bit) == full, f"missing exclusion at step {t}")
    return f"{len(needed)} required events in {steps} exclusive steps"


CHECKS = {"tensor": check_tensor, "square": check_square, "timetable": check_timetable,
          "transitions": check_transitions, "tseitin": check_tseitin,
          "cover": check_cover, "rectangle": check_rectangle, "parity": check_parity,
          "words": check_words, "plane": check_plane}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("family", choices=CHECKS)
    parser.add_argument("cnf", type=Path)
    args = parser.parse_args()
    print(f"s VERIFIED UNSAT ({CHECKS[args.family](*parse_cnf(args.cnf))})")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError) as error:
        raise SystemExit(f"bound rejected: {error}")
