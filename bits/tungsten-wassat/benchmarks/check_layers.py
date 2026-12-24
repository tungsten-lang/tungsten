"""Check a subset-layer refutation by replaying the CNF and counting shadows."""

import argparse
from functools import lru_cache
from itertools import combinations
from math import comb
from pathlib import Path

from check_mdd import clauses


@lru_cache(None)
def check_extensions():
    """Exhaust the normalized 17-block packings on nine points.

    The eight triples at a maximum-degree point cover the pairs on eight
    points except for a perfect matching. Remove those triples from the
    available triples, then pack nine more blocks. Try *all* possible
    extensions at each leaf, including blocks earlier in the ordering.
    """
    pairs = set(combinations(range(8), 2)) - {(0, 1), (2, 3), (4, 5), (6, 7)}
    triples = {t: set(combinations(t, 2)) for t in combinations(range(8), 3)}
    blocks = [set(combinations(b, 3)) for b in combinations(range(8), 4)]

    def stars(left, used):
        if not left:
            yield used
            return
        edge = min(left)
        for t, edges in triples.items():
            if edge in edges and edges <= left:
                yield from stars(left - edges, used | {t})

    def complete(used, candidates, needed):
        if not needed:
            if not any(b.isdisjoint(used) for b in blocks):
                raise ValueError("a packing cannot be extended")
            return 1
        count = 0
        for i in range(len(candidates) - needed + 1):
            block = candidates[i]
            tail = [b for b in candidates[i + 1:] if b.isdisjoint(block)]
            count += complete(used | block, tail, needed - 1)
        return count

    return sum(complete(star, [b for b in blocks if b.isdisjoint(star)], 9)
               for star in stars(pairs, set()))


@lru_cache(None)
def layer_bound(n):
    """Upper bounds for consecutive windows of an independent family.

    A coordinate section is itself an independent family on one fewer bit.
    Sum the upper bounds for its consecutive windows over each orientation
    of the deleted coordinate. No search heuristic is needed for this step.
    """
    if not 1 <= n <= 10:
        raise ValueError("dimension out of range")
    prior = layer_bound(n - 1) if n > 1 else {(0, 1): 1}
    extend = (n == 10 and prior[4, 1] <= 18 and prior[3, 2] <= 13
              and prior[4, 3] <= 30 and check_extensions() > 0)

    def feasible(k, a, b, c):
        # a,b,c count sets of sizes k,k+1,k+2. The sets of size k+1
        # covered from above are disjoint. A chosen k-set leaves an
        # uncovered extension whenever the matching on its complement
        # has odd order. Distinct chosen k-sets cannot share an extension.
        d = n - k
        if extend and k == 3 and (c >= 35 or (c == 34 and 3*a + 4*b + 5*c >= 298)):
            # Complete the five-sets to 36 (see sc2024-followup.md).
            # Each of the 30 uncovered four-sets fits at most one
            # selected triple or four-set. Each added block can spoil
            # at most one selected four-set.
            if a + b > 30 + (36 - c):
                return False
        if b + (k + 2) * c + (d % 2) * a > comb(n, k + 1):
            return False
        # Count pairs occupied at each k-set. A selected singleton
        # extension costs a matching edge when d is even.
        return comb(k + 2, 2) * c + (1 - d % 2) * (k + 1) * b <= comb(n, k) * (d // 2)

    best = {}
    paths = {(): 0}
    for i in range(n + 1):
        following = {}
        cap = 1 if i in (0, n) else comb(n, i) // (1 + max(i, n - i))
        for suffix, score in paths.items():
            for x in range(cap + 1):
                window = (*suffix, x)
                if i and (suffix[-1] + i * x > comb(n, i - 1)
                          or x + (n - i + 1) * suffix[-1] > comb(n, i)):
                    continue
                if i >= 2 and not (feasible(i - 2, *window) and feasible(n - i, *reversed(window))):
                    continue
                for width in range(1, len(window) + 1):
                    start = i - width + 1
                    values = window[-width:]
                    high = sum(j * v for j, v in enumerate(values, start))
                    if start and high > n * prior[i - 1, width]:
                        break
                    if i < n and n * sum(values) - high > n * prior[i, width]:
                        break
                else:
                    key = window[-2:]
                    following[key] = max(following.get(key, 0), score + x)
                    for width in range(1, len(window) + 1):
                        best[i, width] = max(best.get((i, width), 0), sum(window[-width:]))
        paths = following
    best["total"] = max(paths.values())
    return best


def verify(formula, n):
    bound = layer_bound(n)["total"]
    size = 1 << n
    # Forbid a deletion or exchange. Check the actual clauses, including
    # the two polarities of every transition used on a reachable path.
    edges, forbidden, transitions = set(), set(), {}
    for row in formula:
        if len(row) == 1 and row[0] < 0:
            forbidden.add(-row[0])
        if len(row) == 2:
            x, y = row
            if -size <= x < 0 and -size <= y < 0:
                edges.add(frozenset((-x - 1, -y - 1)))
            if abs(x) == 1 and y > size:
                transitions[0, x] = y
        if len(row) == 3:
            source, test, dest = row
            if size < -source < dest and 1 <= abs(test) <= size:
                transitions[-source, test] = dest
    for x, y in combinations(range(size), 2):
        if (x & ~y).bit_count() <= 1 and (y & ~x).bit_count() <= 1:
            if frozenset((x, y)) not in edges:
                raise ValueError("missing exclusion")

    # Propagate minimum costs from the first input, stopping a path
    # when its cost already exceeds the proven independence bound.
    costs = {0: 0}
    for v in range(1, size + 1):
        following = {}
        for source, weight in costs.items():
            for bit in (0, 1):
                amount = weight + bit
                if amount > bound:
                    continue
                child = transitions.get((source, -v if bit else v))
                if child is None:
                    raise ValueError(f"missing transition from {source} on {v}")
                if child not in forbidden:
                    following[child] = min(following.get(child, size), amount)
        if not following:
            return bound
        costs = following
    raise ValueError("a path survives the bound")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("dimension", type=int)
    args = parser.parse_args()
    print("VERIFIED UNSAT with upper bound", verify(clauses(args.cnf), args.dimension))
