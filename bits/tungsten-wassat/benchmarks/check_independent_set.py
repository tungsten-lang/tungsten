"""Independently check a sequential counter against binary exclusions.

Run with the original DIMACS file and the number of leading choice variables.
The lower and upper bounds use disjoint subsets of the input. Ignoring other
clauses can only make the contradiction harder to find.
"""
import argparse


def read(path, choices):
    graph = [0] * choices
    transitions = [{} for _ in range(choices + 1)]
    forbidden = set()
    with open(path, encoding="ascii") as source:
        tag, kind, variables, clauses = next(source).split()
        limit = int(variables)
        if (tag, kind) != ("p", "cnf") or not 1 <= choices <= limit:
            raise ValueError("invalid header or choice range")
        rows = 0
        for line in source:
            row = list(map(int, line.split()))
            if not row or row.pop() != 0 or any(not 1 <= abs(x) <= limit for x in row):
                raise ValueError("expected one DIMACS clause per line")
            rows += 1
            if len(row) == 1 and row[0] < 0:
                forbidden.add(-row[0])
            elif len(row) == 2:
                x, y = row
                if -choices <= x < 0 and -choices <= y < 0 and x != y:
                    graph[-x - 1] |= 1 << (-y - 1)
                    graph[-y - 1] |= 1 << (-x - 1)
                if abs(x) == 1 and y > choices:
                    transitions[1][0, x < 0] = y
            elif len(row) == 3:
                x, y, z = row
                if x < -choices and abs(y) <= choices and z > -x:
                    transitions[abs(y)][-x, y < 0] = z
        if rows != int(clauses):
            raise ValueError("clause count mismatch")
    return graph, transitions, forbidden


def lower_bound(transitions, forbidden):
    # State zero is unconditionally true. At position i a clause
    # (-state, -i, next) forces next when i is true, and (-state, i, next)
    # does so when it is false. Each position is charged at most once.
    costs = {0: 0}
    best = len(transitions)
    for arcs in transitions[1:]:
        following = {}
        for state, cost in costs.items():
            for selected in (False, True):
                dest = arcs.get((state, selected))
                total = cost + selected
                if dest is None:
                    # No implication here. Allow the rest of the path to be free.
                    best = min(best, total)
                elif dest not in forbidden:
                    following[dest] = min(following.get(dest, total), total)
        costs = following
    return min([best, *costs.values()])


def independence(graph, component):
    best = 0

    def search(candidates, size):
        nonlocal best
        best = max(best, size)
        if size + candidates.bit_count() <= best:
            return
        # Cover the candidates by disjoint cliques. Each adds at most one
        # choice. In reverse order the prefix bound remains valid as each
        # candidate is removed from the rest of the search.
        pending = candidates
        order = []
        bound = 0
        while pending:
            bound += 1
            available = pending
            while available:
                bit = available & -available
                node = bit.bit_length() - 1
                pending ^= bit
                order.append((bound, bit, node))
                available &= graph[node]
        for bound, bit, node in reversed(order):
            if size + bound <= best:
                break
            candidates ^= bit
            search(candidates & ~graph[node], size + 1)

    search(component, 0)
    return best


def upper_bound(graph):
    remaining = (1 << len(graph)) - 1
    total = 0
    while remaining:
        component = 0
        todo = remaining & -remaining
        while todo:
            bit = todo & -todo
            component |= bit
            todo = (todo | graph[bit.bit_length() - 1]) & ~component
        total += independence(graph, component)
        remaining &= ~component
    return total


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("formula")
    parser.add_argument("choices", type=int)
    args = parser.parse_args()
    graph, transitions, forbidden = read(args.formula, args.choices)
    need = lower_bound(transitions, forbidden)
    room = upper_bound(graph)
    print(f"c required {need} capacity {room}")
    if need <= room:
        raise SystemExit("inconclusive")
    print("s VERIFIED UNSAT")
