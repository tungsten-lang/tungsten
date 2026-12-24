"""Verify a double round robin lower bound and replay its Horn counter."""

import argparse
from collections import defaultdict
from itertools import combinations, product
from pathlib import Path

from check_mdd import clauses


def check_games(rows, teams):
    """Every pair meets in each half. At most two teams per half alternate."""
    dates = 2 * (teams - 1)
    home = teams * (teams - 1) * dates + 1
    first = home + teams * dates

    def match(a, b, t):
        return 1 + (a * (teams - 1) + b - (b > a)) * dates + t

    for a, b in combinations(range(teams), 2):
        for start in (0, teams - 1):
            games = []
            for t in range(start, start + teams - 1):
                for i, j in ((a, b), (b, a)):
                    game = match(i, j, t)
                    games.append(game)
                    for side in (home + i*dates + t, -(home + j*dates + t)):
                        if tuple(sorted((-game, side))) not in rows:
                            raise ValueError("missing home or away implication")
            if tuple(sorted(games)) not in rows:
                raise ValueError("missing match requirement")

    for a in range(teams):
        for t in range(dates - 1):
            x = home + a*dates + t
            flag = first + a*(dates - 1) + t
            for s in (-1, 1):
                if tuple(sorted((s*x, s*(x + 1), flag))) not in rows:
                    raise ValueError("missing break flag")
    return range(first, first + teams * (dates - 1))


def merge(children, gates, limit):
    # One bit per possible distribution of true leaves. Evaluate all
    # distributions at once, then intersect by total to obtain guarantees.
    size = min(limit, sum(n for n, _ in children))
    splits = [s for s in product(*(range(n + 1) for n, _ in children)) if sum(s) <= size]
    at_least = [sum(1 << i for i, s in enumerate(splits) if sum(s) >= t) for t in range(1, size + 1)]
    bits = defaultdict(int)
    for j, (_, forced) in enumerate(children):
        for t in set(forced.values()):
            mask = sum(1 << i for i, s in enumerate(splits) if s[j] >= t)
            for v in forced:
                if forced[v] == t:
                    bits[v] |= mask
    for dest, inputs in gates:
        value = bits.get(inputs[0], 0)
        if value:
            for v in inputs[1:]:
                value &= bits.get(v, 0)
            bits[dest] |= value
    guaranteed = {}
    for v, mask in bits.items():
        for t, group in enumerate(at_least, 1):
            if mask & group == group:
                guaranteed[v] = t
                break
    return size, guaranteed


def verify(formula, teams):
    if not 4 <= teams <= 20:
        raise ValueError("invalid team count")
    rows = {tuple(sorted(row)) for row in formula}
    leaves = check_games(rows, teams)
    need = 2 * (teams - 2)
    gates = sorted((r[-1], tuple(-x for x in r[:-1])) for r in rows
                   if 2 <= len(r) <= 4 and r[-1] >= leaves.stop
                   and all(leaves.start <= -x < r[-1] for x in r[:-1]))
    parent = {xs[0]: v for v, xs in gates if len(xs) == 1}
    # Begin with independent leaves. A child is removed when merged,
    # ensuring that no break contributes twice.
    live = {v: (1, {v: 1}) for v in leaves}
    children = defaultdict(list)
    for v in sorted(parent):
        children[parent[v]].append(v)
    for dest, sources in sorted(children.items()):
        group = [live.pop(v) for v in sources if v in live]
        if len(group) > 3:
            raise ValueError("unsupported merge")
        if group:
            live[dest] = group[0] if len(group) == 1 else merge(group, gates, need)
    if len(live) != 1:
        raise ValueError("incomplete counter tree")
    size, forced = next(iter(live.values()))
    if size != need or not any((-v,) in rows for v in forced):
        raise ValueError("counter does not rule out the required breaks")
    return need


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("teams", type=int)
    args = parser.parse_args()
    print("VERIFIED UNSAT, required breaks", verify(clauses(args.cnf), args.teams))
