#!/usr/bin/env python3
"""Replay a sorting partition against the original CNF and check its suffix proofs.

Compile sorting_partition.w and redirect its stdout to a partition file.
The labels and test sets in it are untrusted. Only the original clauses,
unit propagation, the permutation checks below, and the independent proof
checker are used for acceptance. See docs/sc2026-coverage.md.
"""

import argparse
from collections import defaultdict, deque
from itertools import combinations
from pathlib import Path
import subprocess


def require(condition, message):
    if not condition:
        raise ValueError(message)


def ordered(width):
    return {(1 << width) - (1 << i) for i in range(width + 1)}


def partition(path):
    with path.open() as f:
        n, depth, width, offset = map(int, next(f).split())
        require(3 <= width <= min(11, n) and n <= 20 and 3 <= depth <= 10, "invalid dimensions")
        require(0 <= offset <= n - width, "invalid interval")
        edges = list(map(int, next(f).split()))
        labels = [0] + list(map(int, next(f).split()))
        tests = set(map(int, next(f).split()))
        cases = [set(map(int, line.split())) for line in f]
    require(len(edges) == depth * n * n and 0 < len(cases) <= 256, "incomplete partition")
    require(tests and not tests & ordered(width), "expected unsorted tests")
    require(all(0 <= x < 1 << width for x in tests), "test outside interval")
    require(all(case and min(case) >= 0 and max(case) < 1 << width for case in cases), "invalid case")
    layers = []
    used = set()
    for t in range(depth):
        start = t * n * n
        layer = [edges[start + i * n:start + (i + 1) * n] for i in range(n)]
        for i, row in enumerate(layer):
            require(not row[i], "self-comparison")
            for j, v in enumerate(row):
                require(0 <= v < len(labels) and v == layer[j][i], "invalid selector")
                if i < j and v:
                    require(v not in used, "repeated selector")
                    used.add(v)
        layers.append(layer)
    return layers, labels, width, offset, tests, cases


def fragments(path, labels, layers, active):
    """Use clause labels only for subsampling. Verify all pair exclusions on disk."""
    missing = {tuple(sorted((-a, -b))) for layer in layers for row in layer
               for a, b in combinations(filter(bool, row), 2)}
    groups = defaultdict(list)
    with path.open("rb") as f:
        clauses = 0
        count = None
        for line in f:
            if not line.strip() or line.startswith(b"c"):
                continue
            if line.startswith(b"p"):
                name, kind, nv, nc = line.split()
                require(count is None and name == b"p" and kind == b"cnf", "invalid header")
                require(int(nv) == len(labels) - 1, "label count does not match DIMACS")
                count = int(nc)
                continue
            row = list(map(int, line.split()))
            require(count is not None and row.pop() == 0, "expected one clause per line")
            require(all(0 < abs(v) < len(labels) for v in row), "invalid literal")
            clauses += 1
            if len(row) == 2:
                missing.discard(tuple(sorted(row)))
            owner = next((labels[abs(v)] for v in row if labels[abs(v)]), 0)
            if owner in active or owner == 0:
                groups[owner].append(tuple(row))
        require(clauses == count and not missing, "incomplete DIMACS or missing selector exclusion")
    return groups


def implications(rows):
    """Index the other literals of a clause under each falsifying assignment."""
    table = defaultdict(list)
    for row in rows:
        for p, lit in enumerate(row):
            table[-lit].append(row[:p] + row[p + 1:])
    return table


def propagate(index, seeds):
    # One bit per scenario. A bit in truth[v] records a derivation of v.
    # Visit each literal only with newly derived bits.
    truth = dict(seeds)
    todo = deque(seeds.items())
    dead = 0
    while todo:
        v, lanes = todo.popleft()
        bits = lanes & ~dead
        if not bits:
            continue
        dead |= bits & truth.get(-v, 0)
        for rest in index.get(v, ()):
            if len(rest) == 1:
                target = rest[0]
                new = bits & ~truth.get(target, 0)
                if new:
                    truth[target] = new | truth.get(target, 0)
                    todo.append((target, new))
                continue
            # Count zero or one remaining unfalsified literal in parallel.
            zero, one = bits, 0
            for u in rest:
                false = truth.get(-u, 0)
                one = (one & false) | (zero & ~false)
                zero &= false
                if not (one | zero):
                    break
            dead |= zero
            if one:
                for target in rest:
                    new = one & ~(truth.get(-target, 0) | truth.get(target, 0))
                    if new:
                        truth[target] = new | truth.get(target, 0)
                        todo.append((target, new))
    return truth, dead


def check_pattern(x, layers, shared, rows):
    """Inductively prove the forced outputs, checking alternatives in parallel."""
    n = len(layers[0])
    lo = (x & -x).bit_length() - 1
    hi = ((1 << n) - 1 - x).bit_length()
    wires = range(lo, hi)
    known = {(i, (x >> i) & 1): [] for i in wires}
    local = implications(rows)
    for v, more in local.items():
        shared[v].extend(more)
    for layer in layers:
        seeds = defaultdict(int)
        outcomes = defaultdict(int)
        bit = 1

        def event(inputs, selectors, outputs):
            nonlocal bit
            if any(state not in known for state in inputs):
                return
            for state in inputs:
                for literal in known[state]:
                    seeds[literal] |= bit
            for literal in selectors:
                seeds[literal] |= bit
            for state in outputs:
                outcomes[state] |= bit
            bit <<= 1

        for i in wires:
            idle = [-s for s in layer[i] if s]
            for a in (0, 1):
                event([(i, a)], idle, [(i, a)])
                for j, selector in enumerate(layer[i]):
                    if not selector:
                        continue
                    if j not in wires:
                        event([(i, a)], [selector], [(i, a)])
                    elif i < j:
                        for b in (0, 1):
                            event([(i, a), (j, b)], [selector], [(i, a & b), (j, a | b)])
        truth, dead = propagate(shared, seeds)
        known = {}
        for state, mask in outcomes.items():
            live = mask & ~dead
            if live:
                known[state] = [lit for lit, lanes in truth.items() if live & lanes == live]
    for v, more in local.items():
        del shared[v][-len(more):]
    zeros = n - x.bit_count()
    require(all((i, int(i < zeros)) not in known for i in wires), f"unproved transition on {x}")


def check_projection(path, layers, labels, width, offset, tests):
    suffix = (1 << len(layers[0])) - (1 << (offset + width))
    active = {suffix | (x << offset) for x in tests}
    groups = fragments(path, labels, layers, active)
    selectors = {v for layer in layers for row in layer for v in row if v}
    extra = defaultdict(list)
    for row in groups.pop(0, []):
        key = next((abs(v) for v in row if abs(v) not in selectors), 0)
        extra[key].append(row)
    shared = implications(extra.pop(0, []))
    for x in sorted(active):
        rows = groups[x]
        used = {abs(v) for row in rows for v in row} | selectors
        for k in used:
            rows.extend(row for row in extra.get(k, ()) if all(abs(v) in used for v in row))
        check_pattern(x, layers, shared, rows)
    print(f"Checked {len(active)} input patterns on the original clauses", flush=True)


def check_ranks(words, width):
    require(ordered(width) <= words, "missing sorted word")
    for k in range(width):
        remaining = {x for x in words if x.bit_count() in (k, k + 1)}
        stack = [remaining.pop()]
        while stack:
            x = stack.pop()
            for i in range(width):
                y = x ^ (1 << i)
                if y in remaining:
                    stack.append(y)
                    remaining.remove(y)
        require(not remaining, "disconnected adjacent ranks")


def packed(words):
    return sum(1 << x for x in words)


def matching_images(rest, image, cols):
    """Apply disjoint comparators in parallel to all rows of a truth table."""
    if not rest:
        yield image
        return
    i, *others = rest
    yield from matching_images(others, image, cols)
    for k, j in enumerate(others):
        inverted = image & cols[i] & ~cols[j]
        result = (image ^ inverted) | (inverted << ((1 << j) - (1 << i)))
        yield from matching_images(others[:k] + others[k + 1:], result, cols)


def embeds(source, target, cols):
    """Try every consistent wire bijection. The final subset test is exact."""
    words, counts, columns = source
    goal, capacity, limits = target
    if any(a > b for a, b in zip(counts, capacity)):
        return False
    slack = [b - a for a, b in zip(counts, capacity)]
    domains = []
    for high in limits:
        options = [i for i, low in enumerate(columns)
                   if all(0 <= b - a <= s for a, b, s in zip(low, high, slack))]
        if not options:
            return False
        domains.append(options)
    order = sorted(range(len(cols)), key=lambda j: len(domains[j]))
    # Allow either bit on unassigned columns of the target for early pruning.
    allowed = [goal] * len(cols)
    for k in reversed(range(1, len(cols))):
        j = order[k]
        a = allowed[k]
        allowed[k - 1] = a | ((a & cols[j]) >> (1 << j)) | ((a & ~cols[j]) << (1 << j))

    def visit(k, data, positions):
        if k == len(cols):
            return data & ~goal == 0
        j = order[k]
        for i in domains[j]:
            if i not in positions:
                continue
            p = positions.index(i)
            a, b = sorted((j, p))
            diff = (1 << b) - (1 << a)
            up = data & cols[a] & ~cols[b]
            down = data & cols[b] & ~cols[a]
            swapped = (data ^ up ^ down) | (up << diff) | (down >> diff)
            if swapped & ~allowed[k]:
                continue
            rest = positions.copy()
            rest[p], rest[j] = rest[j], None
            if visit(k + 1, swapped, rest):
                return True
        return False

    return visit(0, words, list(range(len(cols))))


def check_cover(width, tests, cases):
    universe = range(1 << width)
    cols = [packed(x for x in universe if x & (1 << i)) for i in range(width)]
    ranks = [packed(x for x in universe if x.bit_count() == k) for k in range(1, width)]

    def describe(data):
        levels = [data & r for r in ranks]
        return (data, [r.bit_count() for r in levels],
                [[(c & r).bit_count() for r in levels] for c in cols])

    for case in cases:
        check_ranks(case, width)
    sources = [describe(packed(case)) for case in sorted(cases, key=len)]
    count = 0
    base = packed(tests | ordered(width))
    for image in matching_images(range(width), base, cols):
        target = describe(image)
        require(any(embeds(source, target, cols) for source in sources),
                f"uncovered matching at index {count}")
        count += 1
    print(f"Checked {count} first layers against {len(cases)} cases", flush=True)


def suffix_cnf(words, n, depth):
    """Construct a necessary suffix formula, reserving literal 1 for true."""
    check_ranks(words, n)
    variables = 1
    rows = [(1,)]
    edges = {}
    flags = {}

    def fresh():
        nonlocal variables
        variables += 1
        return variables

    def add(*clause):
        if 1 not in clause:
            rows.append(tuple(x for x in clause if x != -1))

    def edge(t, i, j):
        return edges.get((t, min(i, j), max(i, j)), -1)

    def incident(t, i):
        return [edge(t, i, j) for j in range(n) if edge(t, i, j) > 0]

    def flag(terms):
        key = tuple(v for v in terms if v > 0)
        if len(key) <= 1:
            return key[0] if key else -1
        if key not in flags:
            flags[key] = q = fresh()
            add(-q, *key)
            for v in key:
                add(q, -v)
        return flags[key]

    last = depth - 1
    for t in range(depth):
        for i, j in combinations(range(n), 2):
            if (t == last and j - i > 1) or (t == last - 1 and j - i > 3):
                continue
            if t == 0 and not any(x >> i & 1 and not x >> j & 1 for x in words):
                continue
            edges[t, i, j] = fresh()
        for i in range(n):
            for a, b in combinations(incident(t, i), 2):
                add(-a, -b)

    for i in range(n - 1):
        # A single adjacent inversion can only be fixed by that pair.
        if (1 << n) - (1 << (i + 2)) + (1 << i) in words:
            add(*(edge(t, i, i + 1) for t in range(depth)))
        add(*incident(last, i), *incident(last, i + 1))

    # See sorting_suffix.w for the proof of the two-cut condition and
    # the normalizations by sliding and removing redundant comparators.
    for (t, i, j), v in edges.items():
        if t == last - 1 and j - i == 2:
            add(-v, edge(last, i, i + 1), edge(last, i + 1, j))
        if t == last - 1 and j - i == 3:
            add(-v, edge(last, i, i + 1))
            add(-v, edge(last, j - 1, j))
        if t >= last - 1:
            continue
        if j - i > 1:
            add(-v, *(flag(incident(k, a)) for k in range(t + 1, depth) for a in (i, j)))
        if t > 0:
            add(-v, flag(incident(t - 1, i)), flag(incident(t - 1, j)))
            add(-v, -edge(t - 1, i, j))
        if j - i > 2:
            for a, b in combinations(range(i, j), 2):
                add(-v, *(x for (k, p, q), x in edges.items()
                          if k > t and (p <= a < q or p <= b < q)))

    for x in sorted(words - ordered(n)):
        lo = (x & -x).bit_length() - 1
        hi = ((1 << n) - 1 - x).bit_length()
        zeros = n - x.bit_count()
        old = [1 if x >> i & 1 else -1 for i in range(n)]
        for t in range(depth):
            new = old.copy()
            for i in range(lo, hi):
                new[i] = fresh() if t < last else (1 if i >= zeros else -1)
                left = flag(edge(t, i, j) for j in range(lo, i))
                right = flag(edge(t, i, j) for j in range(i + 1, hi))
                add(-old[i], new[i], right)
                add(old[i], -new[i], left)
            for i, j in combinations(range(lo, hi), 2):
                s = edge(t, i, j)
                if s > 0:
                    add(-s, -new[i], old[j])
                    add(-s, -old[i], -old[j], new[i])
                    add(-s, new[j], -old[i])
                    add(-s, old[i], old[j], -new[j])
            old = new

    lines = [f"p cnf {variables} {len(rows)}"]
    lines.extend(" ".join(map(str, (*row, 0))) for row in rows)
    return "\n".join(lines) + "\n"


def main():
    bits = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path)
    parser.add_argument("partition", type=Path)
    parser.add_argument("output", type=Path, help="new directory for the reconstructed CNFs and proofs")
    parser.add_argument("--wassat", default=bits / "tungsten-wassat/bin/wassat")
    parser.add_argument("--wrat", default=bits / "tungsten-wrat/bin/wrat")
    parser.add_argument("--emit-only", action="store_true", help="check partition and write CNFs without solving")
    args = parser.parse_args()
    layers, labels, width, offset, tests, cases = partition(args.partition)
    args.output.mkdir()
    check_projection(args.original, layers, labels, width, offset, tests)
    check_cover(width, tests, cases)
    for i, words in enumerate(cases):
        cnf = args.output / f"case-{i}.cnf"
        cnf.write_text(suffix_cnf(words, width, len(layers) - 1))
        if args.emit_only:
            continue
        proof = cnf.with_suffix(".drat")
        run = subprocess.run([args.wassat, cnf, "--drat", proof], stdout=subprocess.DEVNULL)
        require(run.returncode == 20, f"case {i} was not refuted")
        check = subprocess.run([args.wrat, cnf, proof], text=True, capture_output=True)
        require(check.returncode == 0 and "s VERIFIED" in check.stdout.splitlines(),
                f"proof rejected for case {i}")
        print(f"Verified case {i + 1}/{len(cases)}", flush=True)
    if args.emit_only:
        print(f"Wrote {len(cases)} suffix CNFs. No verdict.")
    else:
        print(f"Verified UNSAT via {len(cases)} suffix refutations")


if __name__ == "__main__":
    main()
