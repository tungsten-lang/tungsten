#!/usr/bin/env python3
"""Independently check an AND/inverter miter for signed multiplication overflow."""

import argparse
from collections import Counter, defaultdict
from itertools import permutations
from pathlib import Path

from check_bounds import require
from check_output import parse_cnf


def unpack(clauses):
    rows = [c for c in clauses if len(c) != 1]
    require(0 < len(rows) <= 900000 and len(rows) % 3 == 0, "expected AND triples")
    inputs = -rows[0][0] - 1
    require(8 <= inputs <= 256 and inputs % 2 == 0, "unsupported input count")
    gates = {}
    for i in range(0, len(rows), 3):
        a, b, c = rows[i:i+3]
        v = inputs + i//3 + 1
        require(len(a) == len(b) == 2 and a[0] == b[0] == -v, "missing implication")
        x, y = a[1], b[1]
        require(0 < abs(x) < v and 0 < abs(y) < v, "unordered gate")
        require(sorted(c) == sorted((v, -x, -y)), "missing converse")
        gates[v] = (x, y)
    require([-max(gates)] in clauses, "unasserted output")
    return inputs // 2, gates


def high_bits(n, gates):
    """Check the two implications that require sign extension."""
    p, q = (-x for x in gates[max(gates)])
    short, neg_full = gates[p]
    full = -neg_full
    require(gates[q] == (-short, full), "not a mismatch")
    r, s = (-x for x in gates[full])
    neg, last = gates[r]
    pos, top = gates[s]
    require(last == -top and top > 0, "missing top bit")
    neg, pos = -neg, -pos
    bits = [top]
    for _ in range(n-2):
        pos, x = gates[pos]
        neg, y = gates[neg]
        require(x == -y and x > 0, "inconsistent sign comparison")
        bits.append(x)
    b, a = gates[pos]
    require(a > 0 and b > 0 and gates[neg] == (-b, -a), "missing low comparison")
    mismatch, rest = gates[short]
    require(set(gates[-mismatch]) == {-neg, -pos}, "different sign bits")
    return [a, b] + bits[::-1], rest


def guard_words(n, gates, root):
    """Expand the guard into pairs. A bit's degree gives its column."""
    def comparison(v):
        p, q = gates[v]
        x, y = gates[-p]
        require(0 < x <= 2*n and 0 < y <= 2*n and x != y, "bad input pair")
        require(set(gates[-q]) == {-x, -y}, "not an XOR")
        return frozenset((x, y))

    def leaves(literal):
        todo = [literal]
        for item in todo:
            if item < 0:
                yield -item
            else:
                todo.extend(gates[item])
            require(len(todo) <= 2*n, "unbounded guard")

    adj = defaultdict(set)
    for v in leaves(root):
        a, b = gates[v]
        if a < 0:
            a, b = b, a
        u = comparison(a)
        for lit in leaves(-b):
            t = comparison(lit)
            adj[u].add(t)
            adj[t].add(u)
    require(len(adj) == 2*(n-2), "missing compared bit")
    queue = [next(iter(adj))]
    side = {queue[0]: 0}
    for v in queue:
        for w in adj[v]:
            if w not in side:
                side[w] = 1-side[v]
                queue.append(w)
            require(side[w] != side[v], "mixed comparison classes")
    require(len(side) == len(adj), "disconnected guard")
    words = []
    for bit in (0, 1):
        word = sorted((v for v in side if side[v] == bit), key=lambda v: len(adj[v]))
        require([len(adj[v]) for v in word] == list(range(1, n-1)), "missing guard threshold")
        common = frozenset.intersection(*word)
        require(len(common) == 1, "missing sign input")
        words.append([next(iter(v-common)) for v in word] + list(common))
    for u in adj:
        require(adj[u] == {v for v in adj if side[v] != side[u] and len(adj[v])+len(adj[u]) >= n-1},
                "wrong leading-bit tests")
    unused = set(range(1, 2*n+1)) - set(words[0]+words[1])
    require(len(unused) == 2, "overlapping operands")
    for x, y in permutations(words):
        for a, b in permutations(unused):
            yield [a] + x, [b] + y


def check_coefficients(n, gates, high, x, y):
    """Work over Python integers. Collect monomials after elimination."""
    products = {frozenset(args): v for v, args in gates.items() if all(0 < a <= 2*n for a in args)}
    mod = 1 << (2*n)
    weights = Counter()
    for i, v in enumerate(high, n-1):
        weights[v] += 1 << i
    # Supply arbitrary Boolean low bits. The coefficient check below
    # establishes that this completion is exactly the product.
    for i in range(1, n-1):
        b = products.get(frozenset((x[0], y[i])))
        if b is None or b+1 not in gates or gates[b+1][0] != b or gates[b+1][1] <= 0:
            return False
        weights[b] += 1 << i
        weights[gates[b+1][1]] += 1 << i
        weights[b+1] -= 2 << i

    def factors(v):
        if v not in gates:
            return {v}
        args = [v]
        result = set()
        for a in args:
            if a in gates:
                args.extend(gates[a])
            else:
                result.add(a)
            require(len(args) <= 16, "expected a short product")
        return result

    def matches(d, a, b):
        if set(gates[d]) == {a, b}:
            return True
        return (a > 0 and b > 0 and (a in gates[d] or b in gates[d])
                and factors(d) == factors(a) | factors(b))

    def excludes(u, v):
        return any(-v in gates.get(a, ()) for a in gates[u])

    terms = Counter()
    constant = 0
    for v in reversed(gates):
        z = weights.pop(v, 0)
        if z % mod == 0:
            continue
        if all(0 < i <= 2*n for i in gates[v]):
            terms[frozenset(gates[v])] += z
            continue
        p, q = (-i for i in gates[v])
        require(p in gates and q in gates, "unresolved wire")
        a, d = (p, q) if gates[p][0] < 0 else (q, p)
        first, second = (-i for i in gates[a])
        if first > 0 and matches(d, first, second):
            # XOR pays twice its carry.
            weights[first] += z
            if second < 0:
                constant += z
                weights[-second] -= z
            else:
                weights[second] += z
            weights[d] -= 2*z
            continue
        h, a = gates[p]
        if h in gates and a in gates and gates[h][0] == -q:
            d = -gates[h][1]
            first, second = (-i for i in gates[a])
            if d in gates and min(first, second) > 0 and matches(d, first, second) and excludes(q, a):
                # a = !first*!second. Both d and q exclude a, so p = a.
                weights[first] += z
                weights[second] += z
                weights[d] -= z
                weights[q] -= z
                continue
        require(excludes(p, q) or excludes(q, p), "unproved carry")
        constant += z
        weights[p] -= z
        weights[q] -= z

    # The low bit x0*y0 cancels. Every other coefficient must have
    # its signed place value. No other term can remain modulo 2^(2n).
    for i, a in enumerate(x):
        for j, b in enumerate(y):
            if i+j:
                sign = -1 if (i == n-1) != (j == n-1) else 1
                terms[frozenset((a, b))] -= sign << (i+j)
    return not (constant % mod or any(t % mod for t in weights.values()) or any(t % mod for t in terms.values()))


def check_signed(clauses, certificate=None, *, replay=False):
    n, gates = unpack(clauses)
    high, guard = high_bits(n, gates)
    operands = guard_words(n, gates, guard)
    if replay:
        x, y = certificate["x"], certificate["y"]
        require(certificate["high"] == high and (x, y) in operands, "invalid product wiring")
        require(check_coefficients(n, gates, high, x, y), "product identity failed")
    else:
        for x, y in operands:
            if check_coefficients(n, gates, high, x, y):
                if certificate is not None:
                    certificate.update(x=x, y=y, high=high)
                break
        else:
            raise ValueError("product identity failed")
    return f"{n}-bit signed overflow, {n*n} product coefficients"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    args = parser.parse_args()
    try:
        print(f"s VERIFIED UNSAT ({check_signed(parse_cnf(args.cnf)[1])})")
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit(f"signed product rejected: {error}")
