"""Verify an elimination certificate for a conjunction of circuit assertions.

A proof step names two required assertions and an ordered list of input
bits. The conjunction must determine every named bit uniquely, for every
assignment of the remaining inputs. Replay projects the relation using
reduced ordered binary decision diagrams (BDDs), then substitutes the
resulting functions. The residual conjunction must reduce to false.
"""

from collections import defaultdict
from functools import lru_cache


def decode(nv, clauses):
    groups = defaultdict(list)
    unit, = [c[0] for c in clauses if len(c) == 1]
    for c in clauses:
        if len(c) > 1:
            groups[max(map(abs, c))].append(c)
    gates, support = {}, {}
    for v in range(1, nv+1):
        if not groups[v]:
            support[v] = {v}
            continue
        rows = {frozenset(row) for row in groups[v]}
        longest = max(rows, key=len)
        out, = [x for x in longest if abs(x) == v]
        args = sorted(-x for x in longest if x != out)
        if args and all(frozenset((-out, a)) in rows for a in args):
            op, flip = 0, out < 0
        else:
            # Four distinct forbidden assignments of one parity.
            inputs = {abs(x) for x in longest}
            if len(inputs) != 3 or len(rows) != 4 or any(
                    len(r) != 3 or {abs(x) for x in r} != inputs for r in rows):
                raise ValueError(f"unrecognized gate {v}")
            flip, = {1 ^ (sum(x < 0 for x in r) % 2) for r in rows}
            op, args = 1, sorted(inputs-{v})
        if max(map(abs, args)) >= v:
            raise ValueError("non-topological circuit")
        gates[v] = op, flip, args
        support[v] = set().union(*(support[abs(x)] for x in args))
    op, flip, assertions = gates[abs(unit)]
    if op or flip != (unit < 0):
        raise ValueError("root is not an asserted conjunction")
    return gates, support, assertions


def proposals(groups):
    target = max(groups, key=len)
    for xs, pair in groups.items():
        if len(pair) == 2 and not (set(xs) & set(target)) and len(xs) <= 16 and not len(xs) % 2:
            half = len(xs)//2
            yield pair, xs[half:]
            yield pair, xs[:half]
    for xs, pair in groups.items():
        dest = sorted(set(xs) & set(target))
        if len(pair) == 2 and 0 < len(dest) <= 8:
            yield pair, dest


def check(nv, clauses, proof, replay):
    gates, support, assertions = decode(nv, clauses)
    nodes, index = [(nv+1024, 0, 0)], {}
    groups = defaultdict(list)
    for x in assertions:
        groups[tuple(sorted(support[abs(x)]))].append(x)

    def node(v, a, b):
        if a == b:
            return a
        flip = a & 1
        key = v, a ^ flip, b ^ flip
        edge = index.get(key)
        if edge is None:
            if len(nodes) >= 12000000:
                raise ValueError("BDD size limit")
            edge = 2*len(nodes)
            index[key] = edge
            nodes.append(key)
        return edge ^ flip

    @lru_cache(maxsize=500000)
    def apply(op, a, b):
        if a > b:
            a, b = b, a
        if op:
            if a < 2 or a ^ b < 2:
                return a ^ b
        elif a == 0 or a ^ b == 1:
            return 0
        elif a == 1 or a == b:
            return b
        x, l, h = nodes[a >> 1]
        y, p, q = nodes[b >> 1]
        lo = apply(op, l ^ (a & 1) if x <= y else a, p ^ (b & 1) if y <= x else b)
        hi = apply(op, h ^ (a & 1) if x <= y else a, q ^ (b & 1) if y <= x else b)
        return node(min(x, y), lo, hi)

    values = {v: node(v, 0, 1) for v in support if v not in gates}

    @lru_cache(maxsize=None)
    def evaluate(x):
        if x < 0:
            return 1 ^ evaluate(-x)
        if x in values:
            return values[x]
        op, flip, args = gates[x]
        result = op ^ 1
        for a in args:
            result = apply(op, result, evaluate(a))
        return result ^ flip

    def project(relation, width):
        @lru_cache(maxsize=None)
        def walk(u):
            v, a, b = nodes[u >> 1]
            if v <= nv:
                left, right = walk(a ^ (u & 1)), walk(b ^ (u & 1))
                return tuple(node(v, l, h) for l, h in zip(left, right))
            # All other variables have been assigned. Exactly one
            # complete path through the output block must remain.
            answer = []
            for i in range(width):
                v, a, b = nodes[u >> 1]
                a ^= u & 1
                b ^= u & 1
                if v != nv+1+i or (not a) == (not b):
                    raise ValueError("non-functional replacement")
                answer.append(int(bool(b)))
                u = a or b
            if u != 1:
                raise ValueError("unfinished cube")
            return tuple(answer)

        try:
            return walk(relation)
        finally:
            walk.cache_clear()

    if not replay:
        proof["steps"] = []
    used = set()
    for pair, dest in (proof["steps"] if replay else proposals(groups)):
        if len(pair) != 2 or not set(pair) <= set(assertions) or not 1 <= len(dest) <= 8:
            raise ValueError("invalid relation")
        if len(set(dest)) != len(dest) or not set(dest) <= values.keys() or used.intersection(dest):
            if replay:
                raise ValueError("replacement depends on an earlier step")
            continue
        saved = values.copy()
        for i, x in enumerate(dest):
            values[x] = node(nv+1+i, 0, 1)
        evaluate.cache_clear()
        relation = apply(0, evaluate(pair[0]), evaluate(pair[1]))
        values.update(saved)
        try:
            replacements = project(relation, len(dest))
        except ValueError:
            if replay:
                raise
            continue
        values.update(zip(dest, replacements))
        for x in pair:
            used.update(support[abs(x)])
        if not replay:
            proof["steps"].append([pair, list(dest)])
    evaluate.cache_clear()
    result = 1
    for x in assertions:
        result = apply(0, result, evaluate(x))
        if result == 0:
            return f"{len(proof['steps'])} functional eliminations"
    raise ValueError("residual conjunction is satisfiable")
