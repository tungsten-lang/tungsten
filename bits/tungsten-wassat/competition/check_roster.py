#!/usr/bin/env python3
"""Check order-encoded rosters by bounding hours at each preference cost."""

from array import array
from collections import Counter, defaultdict
from itertools import product
from pathlib import Path
import sys

from check_output import dimacs_header, dimacs_literals


def require(ok, msg):
    if not ok:
        raise ValueError(msg)


def axioms(path, domains, flags):
    """Chain variable d+i means rank(d) <= i. Retain only relevant clauses."""
    with path.open(encoding="ascii") as stream:
        nv, nc = dimacs_header(stream)
        chain = set()
        prefix = True
        clauses = set()
        pairs, triples = set(), array("i")
        row = []
        for lit in dimacs_literals(stream, nv, nc):
            if lit:
                row.append(lit)
                continue
            key = tuple(sorted(row))
            row.clear()
            if len(key) == 2:
                pairs.add(key)
            if len(key) == 3:
                triples.extend(key)
            if prefix:
                if len(key) == 2 and key[0] < 0 and key[1] == 1-key[0]:
                    chain.add(-key[0])
                    continue
                prefix = False
                owner = {}
                widths = {}
                for d in domains:
                    require(1 <= d <= nv and d-1 not in chain and d in chain, "bad domain")
                    v = d
                    while v in chain:
                        owner[v] = d
                        v += 1
                    owner[v] = d
                    widths[d] = v-d+1
                require(all(1 <= v <= nv and v not in owner for v in flags), "bad flag")
                selected = flags | owner.keys()
            if all(abs(x) in selected for x in key):
                clauses.add(key)
        require(not prefix, "missing constraints")
        return clauses, owner, widths, window_clauses(pairs, triples, flags)


def check_table(d, children, values, rows, owner, width):
    # A single positive output bounds the parent for a whole box of
    # child ranks. Propagate each bound downwards through that box.
    limits = tuple(width[c] for c in children)
    bounds = {}
    for row in rows:
        if row[-1] < d or owner.get(row[-1]) != d:
            continue
        key = list(limits)
        for lit in row[:-1]:
            child = owner.get(-lit)
            if child not in children:
                break
            i = children.index(child)
            key[i] = min(key[i], -lit-child)
        else:
            point = tuple(key)
            bounds[point] = min(bounds.get(point, width[d]), row[-1]-d)
    for point in product(*(range(w, -1, -1) for w in limits)):
        high = bounds.get(point, width[d])
        for i, v in enumerate(point):
            if v < limits[i]:
                high = min(high, bounds[point[:i]+(v+1,)+point[i+1:]])
        bounds[point] = high
        rhs = sum(values[c][v] for c, v in zip(children, point))
        require(values[d][high] <= rhs, f"invalid hour bound at {d}")


def check_leaf(d, bias, weights, rows, owner, width):
    # For every rank which would exceed the proposed bound, require the
    # Boolean assignments giving that rank to be covered by input clauses.
    flags = list(weights)
    size = 1 << len(flags)
    allowed = [(1 << size)-1 for _ in range(width[d]+1)]
    masks = {}
    for i, v in enumerate(flags):
        mask = sum(1 << j for j in range(size) if j & (1 << i))
        masks[v], masks[-v] = mask, ~mask
    for row in rows:
        if all(lit in masks or owner.get(abs(lit)) == d for lit in row):
            for rank in range(width[d]+1):
                satisfied = 0
                for lit in row:
                    if lit in masks:
                        satisfied |= masks[lit]
                    elif (rank <= abs(lit)-d) == (lit > 0):
                        satisfied = -1
                        break
                allowed[rank] &= satisfied
    for j in range(size):
        high = bias + sum(weights[v] for i, v in enumerate(flags) if j & (1 << i))
        require(all((m >> j) & 1 == 0 for m in allowed[max(0, high+1):]),
                f"invalid preference bound at {d}")


def window_clauses(pairs, triples, flags):
    # Identify equivalent literals only when both implications are present.
    parent = {}

    def find(x):
        while x in parent:
            x = parent[x]
        return x

    for a, b in pairs:
        if (-b, -a) in pairs:
            for x, y in [(-a, b), (a, -b)]:
                left, right = find(x), find(y)
                if left != right:
                    parent[left] = right
    roots = {find(-v) for v in flags}
    it = iter(triples)
    return find, {tuple(sorted(map(find, row))) for row in zip(it, it, it)
                  if find(row[0]) in roots}


def bound(days, clauses, width, values, costs, budget, equivalences):
    """DP state remembers two working days, the last maximum and cost so far."""
    def has(*xs):
        return tuple(sorted(xs)) in clauses

    unused = set(costs)

    def penalty(*xs):
        v = next((v for v in unused if costs[v] > 0 and has(-v, *xs)), None)
        require(v is not None, "missing distinct penalty")
        unused.remove(v)
        return costs[v]

    find, windows = equivalences
    states = {(False, False, False, 0): 0}
    for i, (d, w) in enumerate(days):
        require(values[d][0] == 0 and has(w, d), "missing off-day implication")
        if i:
            prev, y = days[i-1]
            require(has(d+width[d]-1, prev+width[prev]-1), "adjacent maxima allowed")
            pair = penalty(-y, -w)
        if i >= 2:
            x = days[i-2][1]
            require(tuple(sorted(map(find, (-x, -y, -w)))) in windows, "missing window")
            gap = penalty(-x, y, -w)
        following = {}
        for (a, b, last, spent), hours in states.items():
            for work, top, add in [(False, False, 0), (True, False, values[d][-2]),
                                   (True, True, values[d][-1])]:
                if (work and a and b) or (last and top):
                    continue
                cost = spent
                if work and b:
                    cost += pair
                if work and a and not b:
                    cost += gap
                if cost <= budget:
                    key = b, work, top, cost
                    following[key] = max(following.get(key, 0), hours+add)
        states = following
    return max(states.values())


def check(path, proof):
    lines = proof.read_text(encoding="ascii").splitlines()
    require(lines and lines[0] == "roster 1", "bad header")
    roots, days, nodes, flags = [], [], {}, set()
    for line in lines[1:]:
        op, *fields = line.split()
        d, *args = map(int, fields)
        if op == "root":
            require(len(args) == 3, "bad root")
            roots.append((d, args))
        elif op == "day":
            w, = args
            days.append((d, w))
            flags.add(w)
        else:
            require(op in ("hour", "sum", "bool") and d not in nodes, "bad node")
            nodes[d] = op, args
            if op == "bool":
                require(3 <= len(args) <= 25 and len(args) % 2, "bad weights")
                flags.update(args[1::2])
    (required, hours), (target, prefs) = roots
    clauses, owner, width, equivalences = axioms(path, nodes, flags)
    index = defaultdict(list)
    for row in clauses:
        for x in set(owner.get(abs(lit), abs(lit)) for lit in row):
            index[x].append(row)

    def threshold(a, x):
        return [-a-x] if x < width[a] else []

    def inequality(a, b, c, k, lower):
        # Every violation extends to a boundary point, where the clause
        # excluding the entire violating orthant must occur in the formula.
        require(len({a, b, c}) == 3, "repeated rank")
        require(k <= width[a]+width[b]+width[c] if lower else k >= -width[a]-width[b],
                "impossible bound")
        for x in range(width[a]+1):
            for y in range(width[b]+1):
                z = k-1-x-y if lower else x+y+k+1
                if 0 <= z <= width[c]:
                    last = threshold(c, z) if lower else ([c+z-1] if z else [])
                    row = threshold(a, x) + threshold(b, y) + last
                    require(tuple(sorted(row)) in clauses, "unproved rank sum")

    for k, variables in roots:
        inequality(*variables, k, True)
    values, branches, leaves = {}, {}, set()
    stack = hours.copy()
    while stack:
        d = stack.pop()
        op, (n, *args) = nodes.pop(d)
        require(op == "hour" and n in (0, 2, 3), "invalid hour tree")
        children, table = args[:n], args[n:]
        require(len(table) == width[d]+1 and table == sorted(table), "bad table")
        if d in hours:
            require(table == list(range(width[d]+1)), "wrong root scale")
        values[d] = table
        if children:
            branches[d] = children
            stack.extend(children)
        else:
            leaves.add(d)
    require(len(days) == len(leaves) and {d for d, _ in days} == leaves, "day coverage")
    for d, children in branches.items():
        check_table(d, children, values, index[d], owner, width)

    costs = Counter()
    budget = -target
    stack = prefs.copy()
    while stack:
        d = stack.pop()
        op, (bias, *args) = nodes.pop(d)
        budget += bias
        if op == "sum":
            a, b = args
            inequality(a, b, d, bias, False)
            stack.extend([a, b])
        else:
            require(op == "bool", "bad preference tree")
            weights = dict(zip(args[::2], args[1::2]))
            require(len(weights)*2 == len(args) and min(weights.values()) >= 0, "bad costs")
            check_leaf(d, bias, weights, (r for v in [d, *weights] for r in index[v]), owner, width)
            costs.update(weights)
    budget += sum(costs.values())
    require(not nodes and budget >= 0, "extra nodes or invalid budget")
    upper = bound(days, clauses, width, values, costs, budget, equivalences)
    require(upper < required, "insufficient hour bound")
    print(f"s VERIFIED UNSAT ({len(days)} days, cost <= {budget}, {upper} < {required} hours)")


if __name__ == "__main__":
    try:
        check(*map(Path, sys.argv[1:]))
    except (KeyError, IndexError, ValueError, OSError) as e:
        sys.exit(f"roster check failed: {e}")
