"""Check an integer packing bound against the original DIMACS clauses."""

import argparse
from pathlib import Path


def clauses(path):
    row = []
    with path.open() as stream:
        for line in stream:
            if line.lstrip().startswith(("p", "c")):
                continue
            for v in map(int, line.split()):
                if v:
                    row.append(v)
                else:
                    yield tuple(row)
                    row = []
    if row:
        raise ValueError("unterminated clause")


def verify(formula, weights):
    """Every positive row needs one choice. Bound their total weight from above.

    At a true decision node u, the two clauses (-u x lo) and (-u -x hi)
    force a true child, depending on x. Charge the weight of x as a loss
    on the low branch. Strict ordering prevents charging any choice twice
    on one path. Unvisited choices are allowed their full weight.
    """
    units, jobs, arcs = set(), [], {}
    for row in formula:
        if len(row) == 1:
            units.add(row[0])
        elif row and min(row) > 0:
            jobs.append(row)
        elif len(row) == 3:
            x, neg, child = sorted(row, key=abs)
            if abs(x) < -neg < child:
                arcs[-neg, x] = child
    if len(weights) != len(jobs) or not weights or min(weights) < 0:
        raise ValueError("expected one nonnegative weight per job")
    cost, order = {}, {}
    for j, row in enumerate(jobs):
        for v in row:
            if v in cost:
                raise ValueError("overlapping jobs")
            cost[v], order[v] = weights[j], j

    nodes = {u: (x, lo, arcs[u, -x]) for (u, x), lo in arcs.items() if x in cost and (u, -x) in arcs}
    remaining = set(cost)
    capacity = 0
    for root in units.intersection(nodes):
        todo, seen, choices = [root], set(), set()
        while todo:
            u = todo.pop()
            if u in seen or u not in nodes:
                continue
            seen.add(u)
            x, lo, hi = nodes[u]
            choices.add(x)
            for child in (lo, hi):
                if child in nodes and order[nodes[child][0]] <= order[x]:
                    raise ValueError("unordered decision path")
                todo.append(child)
        if not choices <= remaining:
            raise ValueError("overlapping machines")
        remaining -= choices
        total = sum(cost[x] for x in choices)
        loss = {}

        def minimum(child):
            if -child in units:
                return total + 1
            return loss.get(child, 0)

        for u in sorted(seen, reverse=True):
            x, lo, hi = nodes[u]
            loss[u] = min(cost[x] + minimum(lo), minimum(hi))
        capacity += total - loss[root]
    capacity += sum(cost[x] for x in remaining if -x not in units)
    demand = sum(weights)
    if capacity >= demand:
        raise ValueError(f"insufficient bound ({capacity} >= {demand})")
    return capacity, demand


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("weights", type=Path, help="text file of space-separated integers in job order")
    args = parser.parse_args()
    cap, need = verify(clauses(args.cnf), list(map(int, args.weights.read_text().split())))
    print(f"VERIFIED UNSAT ({cap} < {need})")
