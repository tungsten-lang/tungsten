"""Exhaust a cyclic relaxation of constraints on implication chains."""

import argparse
from collections import defaultdict
from pathlib import Path

from check_mdd import clauses


def positions(formula, period):
    # Form disjoint signed paths. We may drop any chain or implication.
    chains = {}
    for row in formula:
        if len(row) != 2:
            continue
        x, y = -row[0], row[1]
        a, b = chains.get(abs(x), [x]), chains.get(abs(y), [y])
        if a[-1] != x or b[0] != y or a is b or abs(x) == abs(y) or len(a) + len(b) >= period:
            continue
        joined = a + b
        for v in joined:
            chains[abs(v)] = joined
    starts = sorted(path[0] for v, path in chains.items() if abs(path[0]) == v and len(path) == period-1)
    return {abs(v): (j, t, v > 0) for j, x in enumerate(starts)
            for t, v in enumerate(chains[abs(x)])}


def differences(formula, period, pos):
    # Accumulate exclusions by absolute date. Only differences blocked
    # in every orientation can constrain the normalized search.
    full = (1 << period) - 1
    blocked = defaultdict(lambda: [0] * period)
    for row in formula:
        if not 2 <= len(row) <= 4 or any(abs(x) not in pos for x in row):
            continue
        false = {}
        for x in row:
            i, t, sign = pos[abs(x)]
            early = (2 << t) - 1
            false[i] = false.get(i, full) & (early ^ full if (x > 0) == sign else early)
        if len(false) == 2:
            i, j = sorted(false)
            masks = blocked[i, j]
            offsets = false[i]
            while offsets:
                t = offsets.bit_length() - 1
                offsets ^= 1 << t
                masks[t] |= false[j]
    graph = defaultdict(dict)
    for (i, j), masks in blocked.items():
        invalid = full
        for t, mask in enumerate(masks):
            invalid &= (mask >> t) | (mask << (period-t))
        if invalid:
            graph[i][j] = full ^ invalid
            graph[j][i] = sum(1 << ((-t) % period) for t in range(period) if not invalid & (1 << t))
    return graph


def feasible(graph, subset, period):
    root = min(subset, key=lambda u: sum(graph[u].get(v, 0).bit_count() for v in subset))
    full = (1 << period) - 1
    rotations = {(u, v): [((m << t) | (m >> (period-t))) & full for t in range(period)]
                 for u in subset for v, m in graph[u].items() if v in subset}

    def search(domains):
        if not domains:
            return True
        u = min(domains, key=lambda v: domains[v].bit_count())
        choices = domains.pop(u)
        while choices:
            t = choices.bit_length() - 1
            choices ^= 1 << t
            following = {}
            for v, values in domains.items():
                following[v] = values & rotations[u, v][t]
                if not following[v]:
                    break
            else:
                if search(following):
                    return True
        return False

    return search({v: graph[root][v] for v in subset if v != root})


def verify(rows, period):
    if not 3 <= period <= 120:
        raise ValueError("invalid period")
    formula = list(rows)
    graph = differences(formula, period, positions(formula, period))
    for seed in sorted(graph):
        group = {seed}
        pool = set(graph[seed])
        while pool and len(group) < 16:
            v = max(pool, key=lambda u: (len(pool.intersection(graph[u])), -u))
            group.add(v)
            pool.intersection_update(graph[v])
        if len(group) >= 6 and not feasible(graph, group, period):
            return len(group)
    raise ValueError("no inconsistent subset found")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("period", type=int)
    args = parser.parse_args()
    print("VERIFIED UNSAT, incompatible chains", verify(clauses(args.cnf), args.period))
