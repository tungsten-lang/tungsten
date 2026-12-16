#!/usr/bin/env python3
"""Check a word reachability refutation directly from consecutive DIMACS gates."""

import argparse
from functools import lru_cache
from itertools import groupby, permutations, product
from pathlib import Path

from check_bounds import require
from check_output import dimacs_header, dimacs_literals


def clauses(path):
    with path.open(encoding="ascii") as stream:
        row = []
        for x in dimacs_literals(stream, *dimacs_header(stream)):
            if x:
                row.append(x)
            else:
                require(0 < len(row) <= 4, "bad clause size")
                yield row
                row = []


@lru_cache(None)
def identify(arity, cnf):
    """Enumerate satisfying rows and match a Boolean operation on signed inputs."""
    rows = set()
    for values in product((False, True), repeat=arity+1):
        if all(any(values[abs(x)-1] == (x > 0) for x in c) for c in cnf):
            rows.add(values)
    if arity == 2:
        for p, q in product((1, -1), (2, -2)):
            for op in ("and", "xor"):
                def func(a, b):
                    x, y = a == (p > 0), b == (q > 0)
                    return x and y if op == "and" else x != y
                if rows == {(x, y, func(x, y)) for x, y in product((False, True), repeat=2)}:
                    return op, (p, q)
    if arity == 3:
        for s, a, b in permutations((1, 2, 3)):
            for p, q in product((-1, 1), repeat=2):
                def select(bits):
                    return (bits[a-1] == (p > 0)) if bits[s-1] else (bits[b-1] == (q > 0))
                if rows == {x + (select(x),) for x in product((False, True), repeat=3)}:
                    return "ite", (s, p*a, q*b)
    raise ValueError("incomplete or unsupported gate")


def unpack(path):
    gates, units = {}, []
    for v, block in groupby(clauses(path), lambda c: max(map(abs, c)) if len(c) > 1 else 0):
        if not v:
            units.extend(c[0] for c in block)
            continue
        require(v not in gates, "nonconsecutive definition")
        block = list(block)
        wires = sorted({abs(x) for c in block for x in c})
        require(3 <= len(wires) <= 4, "unexpected gate arity")
        index = {x: i+1 for i, x in enumerate(wires)}
        cnf = tuple(tuple(index[abs(x)] if x > 0 else -index[-x] for x in c) for c in block)
        op, args = identify(len(wires)-1, cnf)
        gates[v] = op, tuple(wires[abs(x)-1] * (1 if x > 0 else -1) for x in args)
    with path.open(encoding="ascii") as stream:
        nv, _ = dimacs_header(stream)
    return gates, units, [v for v in range(1, nv+1) if v not in gates]


def factors(gates, v):
    todo = [v]
    for x in todo:
        if x in gates and gates[x][0] == "and":
            todo.extend(gates[x][1])
            require(len(todo) < 8192, "excessive product")
        else:
            yield x


def extract(gates, units, primary):
    n, rem = divmod(len(units), 4)
    require(rem == 0 and 3 <= n <= 24 and len(primary) == 20*n+1, "unexpected input size")
    slots = [primary[i:i+12] for i in range(1, 1+12*(n-1), 12)]
    knobs = [primary[i:i+8] for i in range(1+12*(n-1), 1+12*(n-1)+8*n, 8)]
    values = set()
    for unit in units[1:n]:
        options = set()
        for term in factors(gates, -unit):
            bits = sorted(factors(gates, -term), key=abs)
            require(list(map(abs, bits)) in slots, "expected slot equality")
            options.add(sum(1 << i for i, b in enumerate(reversed(bits)) if b > 0))
        require(len(options) == 1, "ambiguous required word")
        values.update(options)
    require(len(values) == n-1, "duplicate required word")
    for bits, unit in zip((v[i:i+2] for v in knobs for i in (0, 4)), units[n:3*n]):
        require(sorted(factors(gates, -unit)) == bits, "missing upper bound on control")
    slots.append(primary[-12:])
    groups = slots + knobs
    deps = {v: frozenset([i]) for i, group in enumerate(groups) for v in group}
    deps[primary[0]] = frozenset([-1])
    for v in sorted(gates):
        deps[v] = frozenset().union(*(deps[abs(x)] for x in gates[v][1]))
    stages = [dict() for _ in range(4)]
    roots = [set() for _ in stages]
    seen = set()
    for i, unit in enumerate(units[3*n:]):
        words = deps[abs(unit)] & set(range(n))
        fresh = words - seen
        control = deps[abs(unit)] - words
        require(len(fresh) == len(control) == 1 and min(control) >= n, "unexpected stage")
        target, = fresh
        require(i or target == n-1, "initial constraint uses a permutation slot")
        for t in factors(gates, -unit):
            require(t < 0, "expected negative disjunct")
            earlier = sorted(deps[-t] & seen)
            require(len(earlier) <= 2, "too many operands")
            kind = 1+len(earlier) if i else 0
            nodes = stages[kind]
            inputs = groups[target] + groups[min(control)] + [x for j in earlier for x in groups[j]]
            memo = {v: j+1 for j, v in enumerate(inputs)}

            def visit(v):
                if v < 0:
                    return -visit(-v)
                if v not in memo:
                    op, args = gates[v]
                    key = op, tuple(map(visit, args))
                    memo[v] = nodes.setdefault(key, 45+len(nodes))
                return memo[v]

            roots[kind].add(visit(-t))
        seen.add(target)
    return sorted(values), [(list(nodes), ends) for nodes, ends in zip(stages, roots)]


# Pack many queries into a Python integer. Each 18-byte region contains
# one bit per pair of controls in lexicographic order.
MASK = (1 << 144)-1
CONTROLS = [sum(1 << (12*a+b) for a, b in product(range(12), repeat=2)
                if (16*a+b) & (1 << i)) for i in reversed(range(8))]


def permitted(program, queries):
    nodes, ends = program
    for base in range(0, len(queries), 256):
        batch = queries[base:base+256]
        copies = ((1 << (144*len(batch)))-1) // MASK
        data = [0] * (45 + len(nodes))
        for off, column in zip((1, 21, 33), zip(*batch)):
            for i in range(12):
                buf = b"".join(b"\xff"*18 if x & (2048 >> i) else bytes(18) for x in column)
                data[off+i] = int.from_bytes(buf, "little")
        data[13:21] = [x*copies for x in CONTROLS]
        for j, (op, args) in enumerate(nodes, 45):
            a, b = args[:2]
            x = data[a] if a > 0 else ~data[-a]
            y = data[b] if b > 0 else ~data[-b]
            if op == "and":
                data[j] = x & y
            elif op == "xor":
                data[j] = x ^ y
            else:
                c = args[2]
                z = data[c] if c > 0 else ~data[-c]
                data[j] = z ^ (x & (y ^ z))
        ok = 0
        for v in ends:
            ok |= data[v]
        for i, query in enumerate(batch):
            if (ok >> (144*i)) & MASK:
                yield query


def check_reach(values, programs, certificate=None):
    start, const, unary, binary = programs
    seeds = {x for x, in permitted(const, [(v,) for v in values])}
    available = {x: seeds.copy() for x, in permitted(start, [(v,) for v in range(4096)])}
    for x, r in permitted(unary, list(product(values, available))):
        available[r].add(x)

    # Saturate all starting states in parallel. Besides the precomputed
    # edges, try every combination of a newly reached slot and the start.
    outgoing = {x: set() for x in values}
    for x, a in permitted(unary, list(product(values, repeat=2))):
        outgoing[a].add(x)
    pairs = {(a, b): set() for a, b in product(values, repeat=2)}
    for x, a, b in permitted(binary, list(product(values, repeat=3))):
        if a != b:
            pairs[a, b].add(x)
    done = {r: set() for r in available}
    while available != done:
        requests = []
        owners = []
        for r, reach in available.items():
            for a in reach - done[r]:
                reach.update(outgoing[a])
                for b in done[r]:
                    reach.update(pairs[a, b], pairs[b, a])
                done[r].add(a)
                for x in values:
                    if x not in reach:
                        requests.extend([(x, a, r), (x, r, a)])
                        owners.extend([r, r])
        hits = set(permitted(binary, requests))
        for triple, r in zip(requests, owners):
            if triple in hits:
                available[r].add(triple[0])
    most = max(map(len, available.values()), default=0)
    require(most < len(values), "a start reaches all the required words")
    if certificate is not None:
        certificate.update(words=values, closed=[[x, sorted(r)] for x, r in sorted(available.items())])
    return f"{len(available)} admitted starts, at most {most} of {len(values)} required words"


def replay_reach(values, programs, certificate):
    """Check an inductive invariant, without computing the least fixed point."""
    start, const, unary, binary = programs
    require(certificate["words"] == values, "wrong required words")
    starts = [x for x, in permitted(start, [(v,) for v in range(4096)])]
    closed = certificate["closed"]
    require([r for r, _ in closed] == starts, "missing or extra start")
    seeds = {x for x, in permitted(const, [(v,) for v in values])}
    # Reachable values outside the initial slot have to be distinct,
    # since n-1 slots must hold n-1 distinct required words. Only
    # distinct slots can supply a binary operation.
    edges = set(permitted(unary, list(product(values, repeat=2))))
    pairs = set(permitted(binary, list(product(values, repeat=3))))
    singles, mixed = [], []
    for r, reach in closed:
        seen = set(reach)
        require(seeds <= seen < set(values), "not a proper invariant containing the constants")
        for x in set(values) - seen:
            singles.append((x, r))
            for a in seen:
                require((x, a) not in edges, "unclosed unary step")
                require(all((x, a, b) not in pairs for b in seen if b != a), "unclosed binary step")
                mixed.extend(((x, r, a), (x, a, r)))
    require(not any(permitted(unary, singles)), "unclosed initial step")
    require(not any(permitted(binary, mixed)), "unclosed mixed step")
    return f"{len(starts)} checked invariants for {len(values)} required words"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    args = parser.parse_args()
    try:
        print(f"s VERIFIED UNSAT ({check_reach(*extract(*unpack(args.cnf)))})")
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit(f"word closure rejected: {error}")
