#!/usr/bin/env python3
"""Export counting refutations in VeriPB 3.0, with the original CNF as formula."""

import argparse
from collections import Counter, defaultdict
from functools import lru_cache
from itertools import combinations, product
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


def odd_sum(clauses):
    # Track the original equations used by each pivot. Only the final
    # cancelling subset needs to be exported, regardless of pivot order.
    groups = defaultdict(set)
    for row in clauses:
        if 1 <= len(row) <= 6 and len(set(map(abs, row))) == len(row):
            key = tuple(sorted(map(abs, row)))
            charge = 1 ^ (sum(x < 0 for x in row) % 2)
            groups[key, charge].add(tuple(sorted(row)))
    rows, pivots = [], {}
    for (xs, parity), patterns in groups.items():
        if len(patterns) != 1 << (len(xs) - 1):
            continue
        mask = sum(1 << x for x in xs) | parity
        source = 1 << len(rows)
        rows.append((xs, parity, patterns))
        while mask > 1:
            pivot = mask.bit_length()
            if pivot not in pivots:
                pivots[pivot] = mask, source
                break
            m, s = pivots[pivot]
            mask ^= m
            source ^= s
        if mask == 1:
            return [row for i, row in enumerate(rows) if source >> i & 1]
    raise ValueError("no contradictory XOR subsystem")


def gaussian(proof, nv, clauses, paired=False):
    # Optional OR substitution. Re-prove the projected clauses by
    # resolving one pair at a time against its definition.
    if paired:
        def project(row):
            return {(nv + (abs(x)+1)//2) * (1 if x > 0 else -1) for x in row}

        clauses = [project(row) for row in clauses]
        for x in range(1, nv, 2):
            proof.disjunction([x, x+1])

    def project_clause(row):
        neg = [-x for x in row if x < 0]
        pos = [x for x in row if x > 0]
        for i in range(max(1, len(neg)), 0, -1):
            for bits in product((0, 1), repeat=i-1):
                expanded = [bit - 2*(x-nv) for x, bit in zip(neg, bits)]
                proof.rup(*pos, *expanded, *[-x for x in neg[i-1:]])

    # As in parity_certificate.w, prove both bounds on the row weight
    # modulo two. Small RUP trees discharge the local case splits.
    out = proof.out
    equations = odd_sum(clauses)
    for i, (xs, parity, patterns) in enumerate(equations):
        if paired:
            for row in sorted(patterns):
                project_clause(row)
        k = len(xs)
        pos = " ".join(f"1 x{x}" for x in xs)
        neg = " ".join(f"1 ~x{x}" for x in xs)
        lo, hi = pos, neg
        for t in range(parity+2, k+1, 2):
            z, u = f"z{i}t{t}", k-t+1
            proof.step(f"red {pos} {t} ~{z} >= {t} : {z} -> 0")
            proof.step(f"red {neg} {u} {z} >= {u} : {z} -> 1")
            lo += f" 2 ~{z}"
            hi += f" 2 {z}"
        for label, terms, rhs in (("lo", lo, k - (k-parity)%2), ("hi", hi, k-parity)):
            print(f"@{label}{i} pbc {terms} >= {rhs} : subproof", file=out)
            for depth in reversed(range(k)):
                for signs in product((1, -1), repeat=depth):
                    proof.rup(*(s*x for s, x in zip(signs, xs)))
            print("qed : -1 ;", file=out)
    for label in ("lo", "hi"):
        terms = "".join(f" @{label}{i} +" for i in range(1, len(equations)))
        proof.step(f"@{label} pol @{label}0{terms} 2 d")
    proof.step("pol @lo @hi +")


def rotations(proof, nv, clauses):
    # In a cyclic single-track Gray code all columns are rotations
    # of the first. Each transition contributes exactly one flip, so
    # the number of words must be divisible by the number of bits.
    width = max(map(len, clauses))
    bits, = [k for k in range(2, width) if width*k*(width+k+4) == 2*nv]
    ids = {frozenset(c) for c in clauses}
    table = defaultdict(set)
    for c in clauses:
        if len(c) == 3:
            a, b, z = sorted(map(abs, c))
            if b <= width*bits and z > 2*width*bits and sum(x < 0 for x in c) % 2:
                table[a, b, z].add(tuple(sorted(c)))
    flips = {}
    for (a, b, z), patterns in table.items():
        if len(patterns) == 4:
            flips[z] = (a, b)
    edges = {}
    for c in clauses:
        if len(c) == bits and all(x in flips for x in c) and all(
                frozenset((-x, -y)) in ids for x, y in combinations(c, 2)):
            edges[tuple(sorted(flips[x] for x in c))] = sorted(c, key=flips.get)

    matrix = []
    for i in range(width):
        pairs = tuple(tuple(sorted((1+i*bits+j, 1+(i+1)%width*bits+j))) for j in range(bits))
        matrix.append(edges[pairs])
    lower = [proof.rup(*row) for row in matrix]
    upper = [proof.clique([-x for x in row], proof.rup) for row in matrix]
    # Under a selected rotation, corresponding XORs are equal.
    # Splitting on one source bit lets unit propagation verify this.
    guards = defaultdict(list)
    for col in range(1, bits):
        for shift in range(width):
            selector = width*(bits+col) + shift + 1
            steps = [[], []]
            for i in range(width):
                x, y = matrix[i][0], matrix[(i+shift)%width][col]
                for d, (a, b) in enumerate(((x, y), (y, x))):
                    for sign in (1, -1):
                        proof.rup(-selector, a, -b, sign*(1+i*bits))
                    steps[d].append(proof.rup(-selector, a, -b))
            for d in (0, 1):
                guards[col, d].append(proof.add(steps[d]))
    for col in range(1, bits):
        for d, target in enumerate((lower, upper)):
            # The negation of the desired inequality rules out each
            # selector. Their positive clause discharges the subproof.
            terms = " ".join(f"1 {literal(row[0])} 1 {literal(-row[col])}" if not d else
                             f"1 {literal(-row[0])} 1 {literal(row[col])}" for row in matrix)
            label = f"@rotation{col}d{d}"
            print(f"{label} pbc {terms} >= {width} : subproof", file=proof.out)
            for i, bound in enumerate(guards[col, d], 1):
                proof.step(f"pol -{i} {bound} + {width} d")
            proof.rup()
            print("qed : -1 ;", file=proof.out)
            target.append(label)
    for name, rows in (("lower", lower), ("upper", upper)):
        terms = "".join(f" {r} +" for r in rows[1:])
        proof.step(f"@{name} pol {rows[0]}{terms} {bits} d")
    proof.step("pol @lower @upper +")


def formula_chain(proof, nv, clauses):
    # Define every internal node of the alternating AND/OR tree over
    # each leaf layer. Derive conditional implications for subtrees,
    # then discharge a selector row before moving up to the root.
    choices = next(c for c in clauses if len(c) > 1)
    f, last = len(choices), min(choices)-1
    pairs = f*(f+1)//2
    for depth in range(1, 9):
        width = f**depth
        gates = (width-1)//(f-1)
        layers, rem = divmod(last, width)
        if not rem and layers > 1 and (layers-1) % depth == 0 and \
                last + (layers-1)//depth*gates*pairs == nv:
            break
    else:
        raise ValueError("unknown chain layout")

    def tree(t):
        levels = [None]*depth + [list(range(1+t*width, 1+(t+1)*width))]
        for level in reversed(range(depth)):
            sign = (-1)**level
            lower = levels[level+1]
            levels[level] = [sign*proof.disjunction([sign*x for x in lower[i:i+f]])[0]
                             for i in range(0, len(lower), f)]
        return levels

    old = tree(0)
    proof.rup(old[0][0])
    for step in range(layers-1):
        new = tree(step+1)
        t, offset = divmod(step, depth)
        level = depth-1-offset
        for i in range(f**level):
            base = last + 1 + (t*gates + (f**level-1)//(f-1) + i)*pairs
            for a in range(f):
                for b in range(f):
                    lo, hi = sorted((a, b))
                    guard = base + hi*(hi+1)//2 + lo
                    src, dst = (b, a) if level % 2 else (a, b)
                    for h in range(depth-1, level, -1):
                        span = f**(h-level-1)
                        for j in range(span):
                            proof.rup(-guard, -old[h][(f*i+src)*span+j], new[h][(f*i+dst)*span+j])
                # OR nodes transport true children forwards. At AND
                # nodes use the same selector row in the opposite
                # direction to transport false children backwards.
                if level % 2:
                    proof.rup(-old[level][i], new[level+1][f*i+a])
                else:
                    proof.rup(-old[level+1][f*i+a], new[level][i])
        for h in range(level, -1, -1):
            for x, y in zip(old[h], new[h]):
                proof.rup(-x, y)
        proof.rup(new[0][0])
        old = new
    proof.rup()


def buckets(proof, nv, clauses):
    # Collapse mutually exclusive choices within a row into the resource
    # shared by all rows. Find components using only cross-row edges.
    rows = [c for c in clauses if min(c) > 0]
    owner = {x: i for i, c in enumerate(rows) for x in c}
    if not rows or len(owner) != sum(map(len, rows)):
        raise ValueError("expected disjoint choice rows")
    graph = defaultdict(set)
    for c in clauses:
        if len(c) == 2 and max(c) < 0:
            x, y = -c[0], -c[1]
            if x in owner and y in owner and owner[x] != owner[y]:
                graph[x].add(y)
                graph[y].add(x)
    bounds = [proof.rup(*row) for row in rows]
    left = set(owner)
    while left:
        group = [left.pop()]
        for x in group:
            group.extend(sorted(graph[x] & left))
            left.difference_update(graph[x])
        bounds.append(proof.clique([-x for x in group], proof.rup))
    proof.add(bounds)


def exact_partition(proof, nv, clauses):
    # Every row chooses exactly one item and every item occurs r times.
    # Rounding the two bounds separately exposes non-divisibility.
    rows = [c for c in clauses if min(c) > 0]
    r, = set(Counter(x for row in rows for x in row).values())
    if len(rows) % r == 0:
        raise ValueError("no divisibility obstruction")
    lower = proof.add([proof.rup(*c) for c in rows], r)
    upper = proof.add([proof.clique([-x for x in c], proof.rup) for c in rows], r)
    proof.add([lower, upper])


def colored_clique(proof, nv, clauses):
    # A clique position selects a vertex. Its color must be one of
    # that vertex's colors. Two selected vertices cannot share a color.
    rows = [c for c in clauses if min(c) > 0]
    width = max(map(len, rows))
    picks = [c for c in rows if len(c) == width]
    colors = [c for c in rows if len(c) != width]
    if len(colors) != width or any(len(c) >= len(picks) for c in colors):
        raise ValueError("invalid vertex or color count")
    columns = defaultdict(list)
    bounds = []
    for row in picks:
        choices = []
        for vertex, x in enumerate(row):
            terms = []
            for color, y in enumerate(colors[vertex]):
                z, _ = proof.conjunction(x, y)
                columns[color].append(-z)
                terms.append(z)
            proof.rup(-x, *terms)
            choices.extend(terms)
        bounds.append(proof.rup(*choices))
    proof.add(bounds + [proof.clique(column, proof.rup) for column in columns.values()])


def restricted(proof, nv, clauses):
    # At most one pigeon per selected post. A selected post in turn
    # needs a hole, and distinct selected posts cannot share a hole.
    picks = [c for c in clauses if min(c) > 0]
    resources = [c for c in clauses if len(c) > 2 and c[0] < 0 and min(c[1:]) > 0]
    if not resources or any(len(c) != len(resources) for c in picks):
        raise ValueError("invalid number of posts")
    rows = [proof.rup(*c) for c in picks]
    holes = defaultdict(list)
    for selected, slots in zip(resources, zip(*picks)):
        v = -selected[0]
        # If the post is unused, all incident choices are false.
        rows.append(proof.clique([v] + [-x for x in slots], proof.rup))
        terms = []
        for index, x in enumerate(selected[1:]):
            z, _ = proof.conjunction(v, x)
            holes[index].append(-z)
            terms.append(z)
        rows.append(proof.rup(-v, *terms))
    proof.add(rows + [proof.clique(column, proof.rup) for column in holes.values()])


def rooms(proof, nv, clauses):
    # Two lessons clash either directly or through every pair of
    # rooms. First resolve the room choices to binary exclusions.
    binaries = {frozenset((-x, -y)) for x, y in (c for c in clauses if len(c) == 2) if max(x, y) < 0}
    options = {-c[0]: c[1:] for c in clauses if len(c) == 3 and c[0] < 0 < min(c[1:])}
    rows = [c for c in clauses if len(c) > 2 and min(c) > 0]

    def exclude(x, y):
        return frozenset((x, y)) in binaries

    @lru_cache(maxsize=None)
    def incompatible(i, j):
        return all(exclude(x, y) or
                   (x in options and y in options and
                    all(exclude(a, b) for a in options[x] for b in options[y]))
                   for x, y in zip(rows[i], rows[j]))

    def pair(a, b):
        if not exclude(-a, -b):
            for room in options[-a]:
                proof.rup(-room, b)
        return proof.rup(a, b)

    for start, row in enumerate(rows):
        clique = [start]
        for j in range(start + 1, len(rows)):
            if len(rows[j]) == len(row) and all(incompatible(i, j) for i in clique):
                clique.append(j)
                if len(clique) > len(row):
                    matrix = [rows[i] for i in clique]
                    bounds = [proof.rup(*r) for r in matrix]
                    proof.add(bounds + [proof.clique([-x for x in col], pair) for col in zip(*matrix)])
                    return
    raise ValueError("no overfull lesson clique")


FAMILIES = {"cover": cover, "rectangle": rectangle, "timetable": timetable, "transitions": transitions,
            "buckets": buckets, "partition": exact_partition, "colored": colored_clique,
            "restricted": restricted, "rooms": rooms, "gaussian": gaussian, "chain": formula_chain,
            "paired": lambda *args: gaussian(*args, paired=True), "rotations": rotations}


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
