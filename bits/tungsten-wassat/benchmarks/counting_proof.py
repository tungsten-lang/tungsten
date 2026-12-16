#!/usr/bin/env python3
"""Export counting refutations in VeriPB 3.0, with the original CNF as formula."""

import argparse
from collections import Counter, defaultdict
from itertools import combinations
from math import comb
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "competition"))
from check_output import parse_cnf
from check_bounds import rectangle_grid, timetable_group, transition_groups


def literal(x):
    return f"x{x}" if x > 0 else f"~x{-x}"


class Proof:
    def __init__(self, out, variables, clauses):
        self.out = out
        self.fresh = variables
        self.last = clauses
        print("pseudo-Boolean proof version 3.0", file=out)

    def step(self, text):
        print(text, ";", file=self.out)
        self.last += 1
        return self.last

    def add(self, rows, divide=1):
        it = iter(rows)
        text = "pol " + str(next(it)) + "".join(f" {r} +" for r in it)
        if divide > 1:
            text += f" {divide} d"
        return self.step(text)

    def rup(self, *row):
        return self.step("rup " + " ".join(f"1 {literal(x)}" for x in row) + " >= 1")

    def conjunction(self, a, b):
        self.fresh += 1
        x = self.fresh
        self.step(f"red 1 {literal(a)} 1 {literal(b)} 2 ~x{x} >= 2 : x{x} -> 0")
        lower = self.step(f"red 1 {literal(-a)} 1 {literal(-b)} 1 x{x} >= 1 : x{x} -> 1")
        return x, lower

    def disjunction(self, xs):
        if len(xs) == 1:
            return xs[0], None
        self.fresh += 1
        x = self.fresh
        pos = " ".join(f"1 {literal(y)}" for y in xs)
        neg = " ".join(f"1 {literal(-y)}" for y in xs)
        self.step(f"red 1 ~x{x} {pos} >= 1 : x{x} -> 0")
        upper = self.step(f"red {len(xs)} x{x} {neg} >= {len(xs)} : x{x} -> 1")
        return x, upper

    def clique(self, xs, pair):
        # Every pair contains a true literal. For r old literals and
        # one new one, add (r-1) times the old lower bound to the r
        # incident clauses. Divide by r and round up to get at least r.
        if len(xs) == 1:
            return literal(xs[0])
        last = pair(xs[0], xs[1])
        for r in range(2, len(xs)):
            last = self.add([f"{last} {r-1} *", *(pair(x, xs[r]) for x in xs[:r])], r)
        return last

    def finish(self):
        print("output NONE ;\nconclusion UNSAT : -1 ;\nend pseudo-Boolean proof ;", file=self.out)


def cover(proof, nv, clauses):
    ids = {tuple(sorted(row)): i for i, row in enumerate(clauses, 1)}
    edges = defaultdict(set)
    for row in clauses:
        if len(row) == 2 and min(row) > 0:
            x, y = row
            edges[x].add(y)
            edges[y].add(x)
    n = len(edges)
    k, rem = divmod(nv - n, n - 1)
    if rem or not 0 < k < n or max(edges) != n:
        raise ValueError("expected a sequential at-most counter")

    def row(*xs):
        return ids[tuple(sorted(xs))]

    def bit(i, j):
        return n + (i - 1)*k + j

    # For input i, derive sum(new[:j]) >= x_i + sum(old[:j-1]).
    # At step j combine the previous step, the j-1 carry clauses
    # and the increment clause. Division by 2 rounds the odd slack up.
    # At j=k+1 the overflow exclusion plays the role of the increment.
    bounds = []
    for i in range(1, n):
        bound = row(-i, bit(i, 1))
        carry = None
        for j in range(2, min(i, k+1)+1):
            a = bit(i-1, j-1)
            copied = row(-a, bit(i, j-1))
            carry = copied if carry is None else proof.add([carry, copied])
            step = row(-a, -i, bit(i, j)) if j <= k else row(-a, -i)
            bound = proof.add([bound, carry, step], 2)
        bounds.append(bound)
    # The last overflow clause and the other k-1 trivial upper
    # bounds cancel every remaining threshold literal.
    bounds.append(row(-bit(n-1, k), -n))
    bounds.extend(literal(-bit(n-1, j)) for j in range(1, k))
    capacity = proof.add(bounds)

    groups = set()
    for u in edges:
        for v in edges[u]:
            group = {u, v} | (edges[u] & edges[v])
            if all(group - {x} <= edges[x] for x in group):
                groups.add(tuple(sorted(group)))
    uses = Counter(x for group in groups for x in group)
    factor = max(uses.values())
    if sum(len(g)-1 for g in groups) <= factor*k:
        raise ValueError("insufficient clique demand")
    lower = [proof.clique(g, row) for g in sorted(groups)]
    lower.extend(f"{literal(x)} {factor-uses[x]} *" for x in edges if uses[x] < factor)
    proof.add([f"{capacity} {factor} *", *lower])


def pair_bound(proof, xs, pairs, q):
    """Prove Y >= t*X - choose(t+1,2) for t=0..q on each prefix.

    X counts true inputs, Y counts their true pairwise conjunctions.
    Adding a false input preserves the t bound. Adding a true input
    uses the t-1 bound, since every previous true input adds a pair.
    """
    bounds = {}
    for size in range(2, len(xs)+1):
        new = [pairs[i, size-1] for i in range(size-1)]
        prior, bounds = bounds, {}
        for t in range(min(q, size-1)+1):
            if t == 0:
                bounds[t] = proof.add(([prior[0]] if prior else []) + [literal(x) for x, _ in new])
            elif t == size - 1:
                bounds[t] = proof.add(([prior[t-1]] if prior else []) + [row for _, row in new])
            else:
                # Add the negated goal to each conditional bound. The
                # quotients force opposite values for the new input.
                proof.last += 1
                label = f"@prefix{proof.last}"
                terms = [f"{t} {literal(-x)}" for x in xs[:size]]
                terms.extend(f"1 {literal(pairs[ij][0])}" for ij in combinations(range(size), 2))
                rhs = size*t - comb(t+1, 2)
                print(label, "pbc", *terms, ">=", rhs, ": subproof", file=proof.out)
                pos = "".join(f" {literal(x)} +" for x, _ in new)
                neg = "".join(f" {row} +" for _, row in new)
                print(f"pol -1 {prior[t]} +{pos} {t} d ;", file=proof.out)
                print(f"pol -2 {prior[t-1]} +{neg} {size-1-t} d ;", file=proof.out)
                print("pol -1 -2 + ;\nqed : -1 ;", file=proof.out)
                # The assumption and three local steps also consume IDs.
                proof.last += 4
                bounds[t] = label
    return bounds[q], prior[q]


def rectangle(proof, nv, clauses):
    grid = rectangle_grid(nv, clauses)
    colors = len(grid[0][0])
    for lines in (grid, list(zip(*grid))):
        m = len(lines[0])
        q = m // colors
        demand = len(lines) * (m*q - colors*comb(q+1, 2))
        capacity = colors * comb(m, 2)
        if q and demand >= capacity:
            break
    else:
        raise ValueError("no pair bound")
    lower, short = [], defaultdict(list)
    columns = defaultdict(list)
    for line in lines:
        for color in range(colors):
            xs = [cell[color] for cell in line]
            pairs = {ij: proof.conjunction(xs[ij[0]], xs[ij[1]]) for ij in combinations(range(m), 2)}
            for ij, (x, _) in pairs.items():
                columns[color, ij].append(-x)
            bound, prefix = pair_bound(proof, xs, pairs, q)
            lower.append(bound)
            short[color].append(prefix)
        lower.extend(f"{proof.rup(*cell.values())} {q} *" for cell in line)
    upper = {key: proof.clique(xs, proof.rup) for key, xs in columns.items()}
    if demand > capacity:
        proof.add([*lower, *upper.values()])
        return

    # Equality makes every pair mandatory. Sum the bounds for lines
    # omitting the final position of one color, and cancel all pairs
    # except those at that position. They need m-1 partners, at most
    # q per occurrence, for each color.
    required = []
    for color in range(colors):
        others = [r for i, r in enumerate(lower) if i % (colors+m) != color]
        caps = [r for (c, ij), r in upper.items() if c != color or ij[1] != m-1]
        required.append(proof.add([*others, *caps, *short[color]], q))
    final = [proof.clique([-x for x in line[-1].values()], proof.rup) for line in lines]
    proof.add(required + final)


def minimum(proof, k, slots, last):
    # A raw flag is only a sufficient condition for a threshold. Close
    # each row downwards so that a jump to threshold j also implies j-1.
    start = last - len(slots)*k + 1
    bounds = []
    for i, x in enumerate(slots):
        flags = list(range(start+i*k, start+(i+1)*k))
        for j in reversed(range(k-1)):
            flags[j], _ = proof.disjunction(flags[j:j+2])
        if not i:
            bounds.append(proof.rup(-flags[0], x))
            bounds.extend(proof.rup(-a) for a in flags[1:])
        else:
            # Derive x + sum(previous[j:]) >= sum(flags[j:]).
            # For the next lower threshold, add all the carry
            # implications and one input implication, then round up.
            bound = proof.rup(-flags[-1], previous[-1], x)
            carry = literal(previous[-1])
            for j in reversed(range(k-1)):
                carry = proof.add([carry, proof.rup(-flags[j+1], previous[j])])
                bound = proof.add([bound, carry, proof.rup(-flags[j], previous[j], x)], 2)
            bounds.append(bound)
        previous = flags
    return proof.add(bounds + [proof.rup(x) for x in previous])


def timetable(proof, nv, clauses):
    courses, columns = timetable_group(nv, clauses)
    rows = []
    cells = defaultdict(list)
    for (k, slots, last), choices in zip(courses, zip(*columns)):
        rows.append(minimum(proof, k, slots, last))
        for t, slot in enumerate(slots):
            events = []
            for j, q in enumerate(choices):
                event, _ = proof.conjunction(slot, q)
                events.append(event)
                cells[j, t].append(-event)
            rows.append(proof.rup(-slot, *events))
    rows.extend(proof.clique(cell, proof.rup) for cell in cells.values())
    proof.add(rows)


def action_counters(clauses):
    # Three binary clauses certify that z >= a + b. Consecutive
    # occurrences form a tree of partial sums bounded by one.
    trees = {}
    for i in range(len(clauses) - 2):
        pair = clauses[i]
        if len(pair) != 2 or max(pair) >= 0:
            continue
        first, second = clauses[i+1], clauses[i+2]
        if len(first) != 2 or len(second) != 2:
            continue
        z, a = first
        if z <= 0 or z != second[0] or {a, second[1]} != set(pair):
            continue
        leaves, rows = set(), []
        for v in pair:
            group, steps = trees.pop(-v, ({-v}, []))
            leaves.update(group)
            rows.extend(steps)
        trees[z] = leaves, rows + [i+1]
    return trees


def transitions(proof, nv, clauses):
    pending, sources, steps, stride, _, _, graph = transition_groups(nv, clauses)
    # Goals precede inferred prerequisites. With every producer of a
    # prerequisite false, the frame clauses propagate its absence and
    # disable all producers of an already proved necessary event.
    required = pending[:steps + 1]
    rows = [proof.rup(*sorted(set.union(*sources[i].values()))) for i in required]
    groups = defaultdict(list)
    for root, (leaves, triples) in action_counters(clauses).items():
        groups[(root-1)//stride].append((root, leaves, triples))
    for t in range(steps):
        needed = set.union(*(sources[i][t] for i in required))
        if len(needed) != sum(len(sources[i][t]) for i in required):
            raise ValueError("an action serves two facts")
        active = []
        for root, leaves, triples in groups[t]:
            actions = sorted(leaves & needed)
            if not actions:
                continue
            needed.difference_update(actions)
            # Sum the counter inequalities and the trivial upper bound
            # on the root, dropping unneeded actions by nonnegativity.
            bounds = [proof.add([r, r+1, r+2], 2) for r in triples]
            bounds.extend(literal(x) for x in sorted(leaves - set(actions)))
            capacity = proof.add([literal(-root), *bounds])
            flag, definition = proof.disjunction(actions)
            if len(actions) > 1:
                # m*flag >= sum plus (m-1)*(1 >= sum) gives flag >= sum.
                rows.append(proof.add([definition, f"{capacity} {len(actions)-1} *"], len(actions)))
            active.append(-flag)
            for x in sorted(set.intersection(*(set(graph[a]) for a in actions))):
                proof.rup(-flag, x)
        # An action outside these counters must be excluded directly.
        active.extend(-x for x in sorted(needed))
        rows.append(proof.clique(active, proof.rup))
    proof.add(rows)


def pigeonhole(proof, nv, clauses, drat):
    # Retain only the RUP prefix before the first new variable.
    # Its binary exclusions identify participating rows. The formula
    # or prefix provides the row clauses. Every proposed column
    # exclusion is checked again by propagation against the CNF.
    selected = set()
    derived = []
    with drat.open() as src:
        for line in src:
            *row, end = map(int, line.split())
            if end or not row:
                raise ValueError("expected a DIMACS proof prefix")
            if max(map(abs, row)) > nv:
                break
            proof.rup(*row)
            if len(row) == 2 and max(row) < 0:
                selected.update(-x for x in row)
            elif min(row) > 0:
                derived.append(row)
    by_width = defaultdict(list)
    for source in (derived, clauses):
        for row in source:
            if len(row) > 1 and min(row) > 0 and not selected.isdisjoint(row):
                by_width[len(row)].append(row)
    matrix, = [rows for width, rows in by_width.items() if len(rows) == width+1]
    demands = [proof.rup(*row) for row in matrix]
    bounds = [proof.clique([-x for x in column], proof.rup) for column in zip(*matrix)]
    proof.add(demands + bounds)


FAMILIES = {"cover": cover, "rectangle": rectangle, "timetable": timetable, "transitions": transitions}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("family", choices=[*FAMILIES, "pigeonhole"])
    parser.add_argument("formula", type=Path)
    parser.add_argument("proof", type=Path)
    parser.add_argument("--drat", type=Path, help="Wassat proof containing the pigeonhole reduction")
    args = parser.parse_args()
    if (args.drat is not None) != (args.family == "pigeonhole"):
        parser.error("use --drat exactly for the pigeonhole family")
    nv, clauses = parse_cnf(args.formula)
    with args.proof.open("x") as out:
        proof = Proof(out, nv, len(clauses))
        if args.drat:
            pigeonhole(proof, nv, clauses, args.drat)
        else:
            FAMILIES[args.family](proof, nv, clauses)
        proof.finish()
    print(f"Wrote {proof.last - len(clauses)} proof steps")


if __name__ == "__main__":
    main()
