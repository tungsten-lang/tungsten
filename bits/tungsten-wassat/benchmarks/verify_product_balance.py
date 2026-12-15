#!/usr/bin/env python3
"""Check a Boolean product cancellation certificate against the original CNF.

Run WASSAT_PRODUCT_DUMP=1 wassat file.cnf --fast > proof.txt, then
python3 verify_product_balance.py file.cnf proof.txt. Only the primary
input choices and the weighted rows are read from the solver. No solver
library, floating point arithmetic or published verdict is used.
"""

from collections import Counter, defaultdict
from functools import lru_cache
from itertools import product
from pathlib import Path
import sys


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def clauses(path):
    header = None
    result, row = [], []
    for line in path.read_text().splitlines():
        fields = line.split()
        if not fields or fields[0] == "c":
            continue
        if fields[0] == "p":
            require(header is None and fields[:2] == ["p", "cnf"], "bad header")
            header = tuple(map(int, fields[2:]))
            continue
        for x in map(int, fields):
            if x:
                row.append(x)
            else:
                result.append(tuple(row))
                row = []
    nv, nc = header
    require(not row and nc == len(result), "bad clause count or terminator")
    require(all(c and all(0 < abs(x) <= nv for x in c) for c in result), "invalid clause")
    return result


def decode(cnf, primary):
    # Eliminate a wire only when both directions of its equality occur.
    pairs = {frozenset(c) for c in cnf if len(c) == 2}
    names = {}
    for pair in pairs:
        require(len(pair) == 2, "repeated binary literal")
        x, y = sorted(pair, key=abs)
        if frozenset((-x, -y)) in pairs:
            require(abs(x) < abs(y), "self alias")
            alias = x if y < 0 else -x
            require(names.setdefault(abs(y), alias) == alias, "multiple aliases")
    require(all(abs(x) not in names for x in names.values()), "alias chain")

    def resolve(x):
        return names.get(abs(x), abs(x)) * (1 if x > 0 else -1)

    rows = [tuple(map(resolve, c)) for c in cnf]
    unit, = [c[0] for c in rows if len(c) == 1]
    known = {frozenset(c) for c in rows}
    gates, triples = {}, set()
    for c in rows:
        if len(c) < 3:
            continue
        variables = tuple(sorted(map(abs, c)))
        require(len(set(variables)) == len(c), "aliased gate operands")
        if len(c) == 3:
            triples.add(variables)
        for x in c:
            args = tuple(-y for y in c if y != x)
            if all(frozenset((-x, y)) in known for y in args):
                gates[abs(x)] = ("and", x < 0, args)

    # A parity equation holds if all four assignments of the opposite
    # parity falsify clauses. Any one of the three wires can be its output.
    parity = []
    for vs in triples:
        forbidden = Counter()
        for assignment in product((False, True), repeat=3):
            c = frozenset(-x if b else x for x, b in zip(vs, assignment))
            if c in known:
                forbidden[sum(assignment) % 2] += 1
        for bit, count in forbidden.items():
            if count == 4:
                parity.append((vs, bit == 0))
    while True:
        size = len(gates)
        for vs, negate in parity:
            missing = {x for x in vs if x not in primary and x not in gates}
            if len(missing) == 1:
                x, = missing
                gates[x] = ("xor", negate, tuple(y for y in vs if y != x))
        if len(gates) == size:
            break
    require(not primary.intersection(gates), "primary also has a definition")
    kind, neg, roots = gates[abs(unit)]
    require(kind == "and" and neg == (unit < 0), "unit does not assert a conjunction")
    goal = max(roots, key=lambda x: len(gates[abs(x)][2]))
    kind, neg, flags = gates[abs(goal)]
    require(kind == "and" and neg == (goal > 0), "missing negated conjunction")
    return gates, set(roots) - {goal}, set(flags)


def check_row(root, gates, primary, flags):
    # Split conjunctions into their direct inputs and their gate inputs.
    # A variable in an XOR is never combined with its neighbours.
    program, pending, terms = {}, set(), {}

    def visit(v):
        if v in program:
            return
        require(v not in pending, "cyclic circuit")
        pending.add(v)
        if v in primary:
            op, neg, args = "and", False, (v,)
        else:
            op, neg, args = gates[v]
        direct = frozenset(x for x in args if op == "and" and abs(x) in primary)
        children = tuple(x for x in args if x not in direct)
        for child in children:
            visit(abs(child))
        if direct:
            terms[direct] = None
        program[v] = (op, neg, direct, children)
        pending.remove(v)

    visit(abs(root))
    atoms = [p for p in terms if not any(q < p for q in terms)]
    require(0 < len(atoms) <= 192, "invalid product count")
    # Ordinary two-terminal ordered decision diagrams. Independent
    # assignments to the products include every real input assignment.
    nodes = [(len(atoms), 0, 0), (len(atoms), 1, 1)]

    @lru_cache(None)
    def node(i, lo, hi):
        if lo == hi:
            return lo
        nodes.append((i, lo, hi))
        return len(nodes) - 1

    @lru_cache(None)
    def combine(op, x, y):
        if x < 2 and y < 2:
            return x & y if op == "and" else x ^ y
        i, lo, hi = nodes[x]
        j, left, right = nodes[y]
        if i < j:
            left = right = y
        if j < i:
            lo = hi = x
        return node(min(i, j), combine(op, lo, left), combine(op, hi, right))

    wires = {}

    def read(x):
        v = wires[abs(x)]
        return v if x > 0 else combine("xor", v, 1)

    for v, (op, neg, direct, children) in program.items():
        result = int(op == "and")
        if direct:
            factors = [i for i, t in enumerate(atoms) if t <= direct]
            require(frozenset().union(*(atoms[i] for i in factors)) == direct, "uncovered input")
            for i in factors:
                result = combine("and", result, node(i, 0, 1))
        for child in children:
            result = combine(op, result, read(child))
        wires[v] = combine("xor", result, int(neg))

    assertion = read(root)
    weights = []
    for j in range(len(atoms)):
        u = assertion
        while u >= 2:
            i, lo, hi = nodes[u]
            u = hi if i == j else lo
        weights.append(1 if u else -1)

    # Independently minimize the signed sum over all satisfying paths.
    # Skipped levels can freely take a negative contribution. To prove
    # strictness require a minimum of one when any covered flag is false.
    prefix = [0]
    for weight in weights:
        prefix.append(prefix[-1] + min(weight, 0))

    @lru_cache(None)
    def minimum(u):
        if u < 2:
            return 0 if u else 1000000
        i, lo, hi = nodes[u]
        return min(minimum(lo) + prefix[nodes[lo][0]],
                   minimum(hi) + prefix[nodes[hi][0]] + weights[i]) - prefix[i+1]

    def bound(u):
        return minimum(u) + prefix[nodes[u][0]]

    require(bound(assertion) >= 0, f"invalid inequality at {root}")
    covered = {x for x in flags if abs(x) in program}
    if covered:
        equal = 1
        for x in covered:
            equal = combine("and", equal, read(x))
        violation = combine("and", assertion, combine("xor", equal, 1))
        require(bound(violation) > 0, f"missing strictness at {root}")
    for fn in (node, combine, minimum):
        fn.cache_clear()
    return dict(zip(atoms, weights)), covered


def verify(path, proof):
    primary, multipliers = set(), defaultdict(list)
    for line in proof.read_text().splitlines():
        if line.startswith("c balance inputs "):
            require(not primary, "repeated primary list")
            primary.update(map(int, line.split()[3:]))
        if line.startswith("c balance row "):
            x, weight, *factor = map(int, line.split()[3:])
            require(weight > 0 and all(abs(t) in primary for t in factor), "bad multiplier")
            multipliers[x].append((weight, frozenset(factor)))
    gates, roots, flags = decode(clauses(path), primary)
    require(primary and multipliers and set(multipliers) <= roots, "missing or unasserted rows")
    total = Counter()
    count = 0
    for root, rows in multipliers.items():
        unit_weight = any(not factor for weight, factor in rows)
        terms, covered = check_row(root, gates, primary, flags if unit_weight else set())
        flags -= covered
        for weight, factor in rows:
            count += 1
            for t, sign in terms.items():
                total[t | factor] += weight * sign
    require(not flags, "strict condition not covered")
    require(not any(total.values()), "nonzero product coefficient")
    return len(multipliers), count, len(total)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: verify_product_balance.py input.cnf solver-output")
    rows, count, products = verify(*map(Path, sys.argv[1:]))
    print(f"Verified UNSAT with {rows} inequalities, {count} weights, {products} products")
