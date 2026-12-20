#!/usr/bin/env python3
"""Check scalar and lexicographic rankings independently of Satori."""

from itertools import chain, combinations_with_replacement, permutations, product
from math import prod
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def decreases(a, b):
    # A positive linear form decreasing on both steps certifies termination.
    for p, q in product(range(1, 10), repeat=2):
        if all(p * dx + q * dy < 0 for dx, dy in (a, b)):
            return True
    # Otherwise find a nonempty finite sequence with nonnegative total
    # change in both counters. Start high enough for every prefix, and
    # the sequence can be repeated forever on pairs of natural numbers.
    for i, j in product(range(10), repeat=2):
        if i + j and all(i * x + j * y >= 0 for x, y in zip(a, b)):
            return False
    raise AssertionError(f"neither certificate found for {a}, {b}")


def update(f, delta):
    if delta < 0:
        return f"{f} y + {-delta} = {f} x"
    if delta > 0:
        return f"{f} y = {f} x + {delta}"
    return f"{f} y = {f} x"


def claim(*steps):
    names = "pqrstu"[:len(steps[0])]
    edges = ["(" + " ∧ ".join(update(f, d) for f, d in zip(names, step)) + ")" for step in steps]
    return (f"(R : α → α → Prop) ({' '.join(names)} : α → ℕ) "
            f"(h : ∀ x y, R x y → {' ∨ '.join(edges)}) : "
            "∃ m : α → ℕ, ∀ x y, R x y → m y < m x")


def cases():
    for a, b in combinations_with_replacement(product(range(-2, 3), repeat=2), 2):
        yield claim(a, b), decreases(a, b)
    # A decreasing weight on each exchange requires a*p > b*q,
    # c*q > d*r and e*r > f*p. Such positive rational weights exist
    # iff the product of the three exchange rates is less than one.
    # Otherwise c*e, b*e and b*d repetitions leave all counters >= start.
    for a, b, c, d, e, f in product((1, 2), repeat=6):
        yield claim((-a, b, 0), (0, -c, d), (f, 0, -e)), a * c * e > b * d * f
    # Consuming one unit creates a million in the next counter. The
    # final counter only drains. Working backwards, each weight must be
    # greater than a million times its successor, exceeding 64 bits.
    cascade = []
    for i in range(6):
        step = [0] * 6
        step[i] = -1
        if i < 5:
            step[i + 1] = 1_000_000
        cascade.append(step)
    yield claim(*cascade), True
    # All five transfers must move the same total around the ring.
    # Coprime batch sizes force even the shortest repeat past 64 bits.
    batches = (999983, 999979, 999961, 999959, 999953)
    ring = []
    for i, batch in enumerate(batches):
        step = [0] * len(batches)
        step[i] = -batch
        step[(i + 1) % len(batches)] = batch
        ring.append(step)
    yield claim(*ring), False


def reset_goals(steps, valid, width):
    edges = " ∨ ".join(f"({step})" for step in steps)
    context = f"(R : α → α → Prop) (p q r : α → ℕ) (h : ∀ x y, R x y → {edges}) : "
    yield context + "relation.terminating R", valid
    order = "relation.descending"
    for _ in range(width - 1):
        order = f"relation.lex relation.descending ({order})"
    codomain = " × ".join(["ℕ"] * width)
    yield context + f"∃ m : α → {codomain}, ∀ x y, R x y → {order} (m x) (m y)", valid


def resets():
    # Each step decreases one counter. The other two may stay level or
    # reset arbitrarily. Try every order, independently of proof search.
    names = "pqr"
    for bits in product((False, True), repeat=6):
        free = {edge for edge, flag in zip(permutations(names, 2), bits) if flag}
        steps = [" ∧ ".join([f"{f} y < {f} x"] +
                            [f"{g} y ≤ {g} x" for g in names if g != f and (f, g) not in free])
                 for f in names]
        ordered = any(all(order.index(f) < order.index(g) for f, g in free)
                      for order in permutations(names))
        # On a directed cycle, each step can reset the next counter
        # to one. Starting all counters at one lets the cycle repeat.
        cyclic = any(all((f, loop[(i + 1) % n]) in free for i, f in enumerate(loop))
                     for n in (2, 3) for loop in permutations(names, n))
        assert ordered != cyclic
        # In the absence of a two-edge chain, sum all resetting counters
        # in the first coordinate and all remaining counters in the second.
        chain = any((f, g) in free and (g, h) in free for f, g, h in permutations(names))
        yield from reset_goals(steps, ordered, 3 if chain else 2)

    # Exchange p for q or vice versa. If a*d <= b*c, repeating the
    # steps d and b times preserves q and does not decrease p. Otherwise
    # choose a weight ratio strictly between b/a and d/c. The third
    # counter can be ordered before or after that weighted measure.
    for a, b, c, d in product((1, 2), repeat=4):
        trade = [f"p y + {a} = p x ∧ q y = q x + {b}", f"p y = p x + {c} ∧ q y + {d} = q x"]
        valid = a * d > b * c
        yield from reset_goals(trade + ["p y = p x ∧ q y = q x ∧ r y < r x"], valid, 2)
        yield from reset_goals(["r y < r x"] + ["r y = r x ∧ " + step for step in trade], valid, 2)


def exchange_rates():
    yield from product((1, 3, 7), repeat=4)
    # Consecutive Fibonacci numbers make a*d - b*c alternate between
    # +1 and -1 even when the individual coefficients exceed 64 bits.
    a, b = 1, 0
    for n in range(2, 103):
        a, b = a + b, a
        if n in (7, 8, 35, 36, 99, 100, 101, 102):
            yield a, b, b, a - b


def variable_exchanges():
    # A transfer can spend arbitrarily many units. The two directions
    # admit a common decreasing weight ratio iff b/a < d/c. Otherwise
    # choose unit batches, repeat the first step d times and the second
    # b times. Starting with enough p makes that sequence repeatable.
    for a, b, c, d in exchange_rates():
        for exact in (True, False):
            op = "=" if exact else "≤"
            transfer = (f"(0 < t x ∧ p y + {a} * t x {op} p x ∧ q y {op} q x + {b} * t x) ∨ "
                        f"(1 ≤ t x ∧ q y + {d} * t x {op} q x ∧ p y {op} p x + {c} * t x)")
            goal = (f"(R : α → α → Prop) (p q t : α → ℕ) (h : ∀ x y, R x y → {transfer}) : "
                    "∃ m : α → ℕ, ∀ x y, R x y → m y < m x")
            yield goal, a * d > b * c


def bounded_exchanges():
    # Trade remaining room N - p for q. At equality the first step may
    # overshoot N, but then no further step is possible. Otherwise c
    # forward and a backward unit batches restore p and gain b*c-a*d
    # units of q. Choose N large enough to accommodate every prefix.
    for a, b, c, d in exchange_rates():
        transfer = (f"(p x + {a} * t x ≤ p y ∧ q y ≤ q x + {b} * t x) ∨ "
                    f"(p x ≤ p y + {c} * t x ∧ q y + {d} * t x ≤ q x)")
        goal = ("(R : α → α → Prop) (p q t : α → ℕ) (N : ℕ) "
                f"(h : ∀ x y, R x y → p x ≤ N ∧ 0 < t x ∧ ({transfer})) : "
                "∃ m : α → ℕ, ∀ x y, R x y → m y < m x")
        yield goal, a * d > b * c


def switching_matrices():
    for a, b, c, d in product((-2, -1, 0), (-3, -1, 0, 1, 3), (-3, -1, 0, 1, 3), (-2, -1, 0)):
        yield ((a, b), (c, d))
    # A longer cycle with total change just below, at, or above zero.
    # Make shortcuts expensive so that proper subcycles always decrease.
    for n, offset, total in product(range(3, 7), (0, 1, 170003), (-1, 0, 1)):
        matrix = [[-1_000_000] * n for _ in range(n)]
        for i in range(n - 1):
            matrix[i][i + 1] = offset
        matrix[-1][0] = total - (n - 1) * offset
        yield matrix


def decreasing_cycles(matrix):
    n = len(matrix)
    return all(sum(matrix[c[i - 1]][c[i]] for i in range(k)) < 0
               for k in range(1, n + 1) for c in permutations(range(n), k))


def offset_sides(before, after, delta):
    lhs = f"{after} y" + (f" + {-delta}" if delta < 0 else "")
    rhs = f"{before} x" + (f" + {delta}" if delta > 0 else "")
    return lhs, rhs


def offset_bound(before, after, delta):
    return " ≤ ".join(offset_sides(before, after, delta))


def switching_counters():
    # Branch i bounds every output from input i, or dually every
    # input bounds output i. A nonnegative cycle in the matrix can
    # repeat starting sufficiently high, with the other outputs low
    # (dually, other inputs high). Negative simple cycles suffice for
    # a shifted max (dually, min). Check every cycle independently.
    for matrix in switching_matrices():
        n = len(matrix)
        names = "pqrstu"[:n]
        valid = decreasing_cycles(matrix)
        for high in (True, False):
            branches = []
            for i in range(n):
                bounds = []
                for j in range(n):
                    a, b = (i, j) if high else (j, i)
                    bounds.append(offset_bound(names[a], names[b], matrix[a][b]))
                branches.append("(" + " ∧ ".join(bounds) + ")")
            yield (f"(R : α → α → Prop) ({' '.join(names)} : α → ℕ) "
                   f"(h : ∀ x y, R x y → {' ∨ '.join(branches)}) : "
                   "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"), valid


def overlapping_groups():
    # Every old pair intersects every group of new counters. For
    # three counters the maximum of the pair minima is the median.
    for n in range(3, 6):
        pairs = [(i, (i + 1) % n) for i in range(n)]
        for order in permutations(range(n)):
            groups = [tuple(j for j in range(n) if j != omit) for omit in order]
            yield n, pairs, groups
    # Eight branches, each picking one counter from each of three pairs.
    pairs = [(2 * (i % 3), 2 * (i % 3) + 1) for i in range(8)]
    groups = [(a, b + 2, c + 4) for a, b, c in product(range(2), repeat=3)]
    yield 6, pairs, groups


def nested_rankings():
    for k, (n, pairs, groups) in enumerate(overlapping_groups()):
        names = "pqrstu"[:n]
        # A complete branch puts its group below its old pair minimum.
        # Every new pair minimum is therefore below that same value.
        assert all(set(pair) & set(group) for pair in pairs for group in groups)
        steps = [list(product(pair, group)) for pair, group in zip(pairs, groups)]
        for valid in (True, False):
            if not valid:
                # Remove one comparison. Find three successive branches
                # with no chain of bounds across all three. Repeating the
                # word is possible by assigning each counter the length
                # of its longest outgoing chain (at most four).
                b = k % len(steps)
                cuts = []
                for a, c in product(range(len(steps)), repeat=2):
                    links = [(i, j) for i, j in steps[b] if i in groups[a] and j in pairs[c]]
                    if len(links) == 1:
                        cuts.append((a, links[0], c))
                a, edge, c = cuts[k % len(cuts)]
                steps[b].remove(edge)
                loop = (steps[a], steps[b], steps[c])
                values = [[0] * n for _ in loop]
                for _ in range(4):
                    for t, step in enumerate(loop):
                        for i, j in step:
                            values[t][i] = max(values[t][i], 1 + values[(t + 1) % 3][j])
                assert all(values[t][i] > values[(t + 1) % 3][j]
                           for t, step in enumerate(loop) for i, j in step)
            branches = ["(" + " ∧ ".join(f"{names[j]} y < {names[i]} x" for i, j in step) + ")"
                        for step in steps]
            yield (f"(R : α → α → Prop) ({' '.join(names)} : α → ℕ) "
                   f"(h : ∀ x y, R x y → {' ∨ '.join(branches)}) : "
                   "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"), valid


def switching_pairs():
    # Replace each counter by a pair. Only one member of each output
    # pair is bounded, by both members of the chosen input pair. Thus
    # the minima follow the matrix. For the transpose, use maxima.
    # On a nonnegative cycle setting the two members equal realizes
    # the same repeatable loop as in switching_counters.
    for matrix in switching_matrices():
        n = len(matrix)
        if n > 3:
            continue
        names = "pqrstu"[:2 * n]
        valid = decreasing_cycles(matrix)
        for high in (True, False):
            branches = []
            for i in range(n):
                bounds = []
                for j, side in product(range(n), range(2)):
                    a, b = names[2 * i + side], names[2 * j + i % 2]
                    if not high:
                        a, b = b, a
                    bounds.append(offset_bound(a, b, matrix[i][j]))
                branches.append("(" + " ∧ ".join(bounds) + ")")
            yield (f"(R : α → α → Prop) ({' '.join(names)} : α → ℕ) "
                   f"(h : ∀ x y, R x y → {' ∨ '.join(branches)}) : "
                   "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"), valid


def path_rankings():
    # Every k steps either p decreases, or q decreases with p fixed.
    # In the scalar cases the decrease can also pass through an interior
    # state. Replacing the strict bound by equality admits a self-loop
    # with every counter zero, irrespective of the length or grouping.
    for k, form, kind, strict in product(range(2, 9), range(3), range(3), (True, False)):
        states = [f"x{i}" for i in range(k + 1)]
        edges = [f"R {x} {y}" for x, y in zip(states, states[1:])]
        if form == 0:
            premise = " → ".join(edges)
        elif form == 1:
            premise = " ∧ ".join(edges)
        else:
            premise = " → ".join(f"({' ∧ '.join(edges[i:i+2])})" for i in range(0, k, 2))
        op = "<" if strict else "="
        if kind == 0:
            bound = f"p x{k} {op} p x0"
        elif kind == 1:
            bound = f"p x{k} ≤ q x{k//2} ∧ q x{k//2} {op} p x0"
        else:
            bound = f"p x{k} < p x0 ∨ (p x{k} = p x0 ∧ q x{k} {op} q x0)"
        goal = "relation.terminating R" if kind == 2 else "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"
        yield (f"(R : α → α → Prop) (p q : α → ℕ) "
               f"(h : ∀ {' '.join(states)}, {premise} → {bound}) : {goal}"), strict


def mode_graphs():
    # The active counter can be different at every location. Each edge
    # gives an upper bound on the change of that counter alone.
    for a, b in product((-38, -1, 0, 1, 37), repeat=2):
        edges = [(0, 1, a), (1, 0, b)]
        yield 2, True, edges
        yield 2, False, edges
    for n, gap, total in product(range(3, 9), (0, 19, 130001), (-1, 0, 1)):
        edges = [(i, i + 1, gap) for i in range(n - 1)]
        edges.append((n - 1, 0, total - (n - 1) * gap))
        yield n, False, edges
    # Two competing return paths and a self-edge.
    for a, b, c in product((-1, 0, 1), repeat=3):
        yield 3, False, [(0, 1, 2), (1, 2, 3), (2, 0, a - 5), (1, 0, b - 2), (2, 2, c)]


def guarded_laws(a, b):
    # Encode the same two-edge graph four ways. The last uses both
    # endpoints and repeats the test with the opposite polarity.
    on = f"¬P y ∧ {offset_bound('p', 'q', a)}"
    off = f"P y ∧ {offset_bound('q', 'p', b)}"
    yield f"(h : ∀ x y, R x y → if P x then {on} else {off})"
    yield f"(h : ∀ x y, R x y → (P x → {on}) ∧ (¬P x → {off}))"
    yield f"(on : ∀ x y, P x → R x y → {on}) (off : ∀ x y, R x y → ¬P x → {off})"
    u, v = offset_sides("p", "q", a)
    w, z = offset_sides("q", "p", b)
    yield f"(h : ∀ x y, R x y → (P y ↔ ¬P x) ∧ (if P y then {w} else {u}) ≤ (if ¬P x then {z} else {v}))"


def mode_cases():
    for n, flag, edges in mode_graphs():
        names = "pqrstuvw"[:n]
        labels = ["true", "false"] if flag else [str(3 * i + 1) for i in range(n)]
        costs = {(i, j): delta for i, j, delta in edges}
        # Each simple cycle has to spend at least one unit. If it
        # doesn't, start high enough to complete it and repeat.
        valid = True
        for size in range(1, n + 1):
            for order in permutations(range(n), size):
                if order[0] != min(order):
                    continue
                path = [(order[i - 1], order[i]) for i in range(size)]
                if all(e in costs for e in path) and sum(costs[e] for e in path) >= 0:
                    valid = False
                    break
            if not valid:
                break
        branches = []
        for i, j, delta in edges:
            old = ("P x" if i == 0 else "¬P x") if flag else f"pc x = {labels[i]}"
            new = ("P y" if j == 0 else "¬P y") if flag else f"{labels[j]} = pc y"
            branches.append(f"({old} ∧ {new} ∧ {offset_bound(names[i], names[j], delta)})")
        mode = "(P : α → Prop)" if flag else "(pc : α → ℕ)"
        laws = [f"(h : ∀ x y, R x y → {' ∨ '.join(branches)})"]
        if flag:
            laws.extend(guarded_laws(costs[0, 1], costs[1, 0]))
        bounds = {(labels[i], labels[j]): delta for i, j, delta in edges}
        for law in laws:
            claim = (f"(R : α → α → Prop) {mode} ({' '.join(names)} : α → ℕ) {law} : "
                     "∃ m : α → ℕ, ∀ x y, R x y → m y < m x")
            yield claim, valid, bounds


def component_cases():
    # The unbounded handoff cannot occur on a closed walk. Both rings
    # must decrease independently, even if their combined change is < 0.
    pair = ("∃ m : α → ℕ × ℕ, ∀ x y, R x y → "
            "relation.lex relation.descending relation.descending (m x) (m y)")
    for n, gap, a, b in product(range(4, 8), (0, 37, 130001), (-1, 0), (-1, 0)):
        names = "pqrstuv"[:n]
        cut = n // 2
        labels = [str(7 * i + 3) for i in range(n)]
        branches = [f"(pc x = {labels[0]} ∧ pc y = {labels[cut]})"]
        bounds = {}
        for start, stop, total in ((0, cut, a), (cut, n, b)):
            for i in range(start, stop):
                j = start if i + 1 == stop else i + 1
                d = total - (i - start) * gap if j == start else gap
                bounds[labels[i], labels[j]] = d
                branches.append(f"(pc x = {labels[i]} ∧ {labels[j]} = pc y ∧ "
                                f"{offset_bound(names[i], names[j], d)})")
        for goal in (pair, "relation.terminating R"):
            claim = (f"(R : α → α → Prop) (pc {' '.join(names)} : α → ℕ) "
                     f"(h : ∀ x y, R x y → {' ∨ '.join(branches)}) : {goal}")
            yield claim, a < 0 and b < 0, bounds

    # The extra counter z can stay constant on the whole ring. The
    # other track either decreases once or admits the all-zero loop.
    for n, reverse, strict in product(range(4, 9), (False, True), (False, True)):
        names = "pqrstuvw"[:n]
        branches = []
        bounds = {}
        for i in range(n):
            j = (i + 1) % n
            drop = strict and j == 0
            old, new = f"{names[i]} x", f"{names[j]} y"
            update = f"{new} < {old}" if drop else (f"{old} = {new}" if reverse else f"{new} ≤ {old}")
            branches.append(f"(pc x = {i} ∧ pc y = {j} ∧ z y ≤ z x ∧ {update})")
            # In repeatable cases all reported counters must coincide
            # around the cycle, satisfying z and reversed equalities too.
            bounds[str(i), str(j)] = -int(drop)
        claim = (f"(R : α → α → Prop) (pc z {' '.join(names)} : α → ℕ) "
                 f"(h : ∀ x y, R x y → {' ∨ '.join(branches)}) : "
                 "∃ m : α → ℕ, ∀ x y, R x y → m y < m x")
        yield claim, strict, bounds


def alternating_case(groups, shifts, high, changes, updates, numeric):
    if numeric:
        selector = "(pc : α → ℕ)"
        labels = ("2", "9")
        guards = ("pc x = 2 ∧ pc y = 9", "pc x = 9 ∧ pc y = 2")
    else:
        selector = "(P : α → Prop)"
        labels = ("true", "false")
        guards = ("P x ∧ ¬P y", "¬P x ∧ P y")
    laws = [f"({guard} ∧ {update})" for guard, update in zip(guards, updates)]
    claim = (f"(R : α → α → Prop) {selector} ({' '.join(shifts)} : α → ℕ) "
             f"(h : ∀ x y, R x y → {' ∨ '.join(laws)}) : "
             "∃ m : α → ℕ, ∀ x y, R x y → m y < m x")
    # If the total is nonnegative, give all shifted counters a large
    # value H in the first phase and H + changes[0] in the second.
    return claim, sum(changes) < 0, (groups, shifts, labels, changes, high)


def active_cases():
    # Each branch of a maximum chooses one old counter to bound all
    # new ones. For a minimum it chooses one new value below all old
    # ones. Add different offsets to keep the active values distinct.
    changes = (-38, -1, 0, 1, 37)
    for n, high, a, b in product(range(2, 5), (True, False), changes, changes):
        groups = (tuple("pqrstuvw"[:n]), tuple("uvwz"[:n]))
        shifts = {name: 7 * i for i, name in enumerate(groups[0] + groups[1])}
        updates = []
        for i, delta in enumerate((a, b)):
            old, new = groups[i], groups[1 - i]
            options = []
            for k in range(n):
                facts = []
                for j in range(n):
                    u, v = (old[k], new[j]) if high else (old[j], new[k])
                    facts.append(offset_bound(u, v, delta + shifts[u] - shifts[v]))
                options.append("(" + " ∧ ".join(facts) + ")")
            updates.append("(" + " ∨ ".join(options) + ")")
        yield alternating_case(groups, shifts, high, (a, b), updates, n == 3)


def mixed_bound(target, source, delta, shifts, high):
    # Each member of the old group needs some new member below it.
    # Reverse the roles for a minimum of maxima.
    bounds = []
    for x in source:
        terms = []
        for y in target:
            u, v = (x, y) if high else (y, x)
            terms.append(offset_bound(u, v, delta + shifts[u] - shifts[v]))
        bounds.append("(" + " ∨ ".join(terms) + ")")
    return "(" + " ∧ ".join(bounds) + ")"


def mixed_cases():
    # Each inner group has its own shift. The last family expands
    # to 16 branches, the limit for a single strict mode rank.
    families = [(("p", "q"), ("rs",)), (("p", "qr"), ("s",)),
                (("p", "q", "r"), ("st",)), (("p", "qr"), ("s", "t")),
                (("p", "q"), ("r", "stu"))]
    changes = (-38, -1, 0, 1, 37)
    for groups, high, a, b in product(families, (True, False), changes, changes):
        shifts = {v: 11 * j for j, part in enumerate(groups[0] + groups[1]) for v in part}
        updates = []
        for i, delta in enumerate((a, b)):
            old, new = groups[i], groups[1 - i]
            required, choices = (new, old) if high else (old, new)
            parts = []
            for target in required:
                options = [mixed_bound(target, source, delta, shifts, high) for source in choices]
                parts.append("(" + " ∨ ".join(options) + ")")
            updates.append(" ∧ ".join(parts))
        yield alternating_case(groups, shifts, high, (a, b), updates, len(shifts) >= 5)


def check_active_cycle(message, spec):
    groups, shifts, labels, changes, high = spec
    match = re.fullmatch(r"\s*counterexample: cycle \(([^)]+)\) = (.+)", message)
    if not match:
        raise SystemExit(f"missing individual counter values in {message}")
    selector, *names = match[1].split(", ")
    if selector != ("P" if labels[0] == "true" else "pc") or sorted(names) != sorted(shifts):
        raise SystemExit(f"wrong counter list in {message}")
    points = re.findall(r"\(([^)]+)\)", match[2])
    if len(points) < 2 or points[0] != points[-1]:
        raise SystemExit(f"expected a closed cycle in {message}")
    # Evaluate the extrema directly, independently of the chosen
    # disjuncts and the difference constraints used for discovery.
    values = []
    for point in points:
        label, *digits = point.split(", ")
        if len(digits) != len(names) or not all(d.isdecimal() for d in digits):
            raise SystemExit(f"invalid natural assignment in {message}")
        state = dict(zip(names, map(int, digits)))
        mode = labels.index(label)
        outer, inner = (max, min) if high else (min, max)
        height = outer(inner(state[v] + shifts[v] for v in part) for part in groups[mode])
        values.append((mode, height))
    for (i, x), (j, y) in zip(values, values[1:]):
        if i == j or y > x + changes[i]:
            raise SystemExit(f"invalid active-counter transition in {message}")


def shifted_le(left, right, delta):
    if delta < 0:
        return f"{left} + {-delta} ≤ {right}"
    return f"{left} ≤ {right} + {delta}"


def window_cases():
    # Progress can occur on any one of the k edges. With a weak
    # alternative the constant-zero loop satisfies every hypothesis.
    for k, strict in product(range(2, 9), (True, False)):
        states = [f"x{i}" for i in range(k + 1)]
        pairs = list(zip(states, states[1:]))
        edges = " → ".join(f"R {x} {y}" for x, y in pairs)
        progress = " ∨ ".join(f"p {y} < p {x}" for x, y in pairs)
        if not strict:
            progress = progress.replace("<", "≤", 1)
        claim = (f"(R : α → α → Prop) (p : α → ℕ) (weak : ∀ x y, R x y → p y ≤ p x) "
                 f"(h : ∀ {' '.join(states)}, {edges} → {progress}) : relation.terminating R")
        yield claim, strict


def stride_cases(kinds=("rank", "reversed", "jumps", "uniform", "local", "inline")):
    # One circuit through the counters decreases p iff its total is
    # negative. Otherwise constant counters satisfy all strides at once.
    for n, gap, total, kind in product(range(2, 9), (0, 19, 130001), (-1, 0, 1), kinds):
        reverse = kind in ("reversed", "local")
        capped = kind in ("uniform", "local")
        fixed = kind in ("rank", "reversed")
        names = "pqrstuvw"[:n]
        laws = []
        bounds = []
        for i, (src, dst) in enumerate(zip(names, names[1:] + names[0])):
            delta = gap if i < n - 1 else total - (n - 1) * gap
            bound = shifted_le(f"{dst} y", f"{src} x", delta)
            if reverse and i == 0:
                bound = f"{src} x + {gap} = {dst} y"
            bounds.append((src, dst, delta, reverse and i == 0))
            stride = f"k{i}" if fixed else f"(k{i} x)"
            if capped:
                limit = "N" if kind == "uniform" else f"f ({src} x)"
                laws.append(f"(cap{i} : ∀ x, k{i} x ≤ {limit})")
            if kind == "inline":
                stride = f"(k{i} ({src} x) + 1)"
            laws.append(f"(h{i} : ∀ x y, relation.steps R {stride} x y → {bound})")
        if reverse:
            laws.reverse()
        lengths = " ".join(f"k{i}" for i in range(n))
        length_type = "ℕ" if fixed else "α → ℕ"
        if kind == "inline":
            length_type = "ℕ → ℕ"
        if capped:
            laws.insert(0, "(N : ℕ)" if kind == "uniform" else "(f : ℕ → ℕ)")
        rank = "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"
        goal = "relation.terminating R" if kind in ("reversed", "jumps") else rank
        claim = (f"(R : α → α → Prop) ({' '.join(names)} : α → ℕ) ({lengths} : {length_type}) "
                 f"{' '.join(laws)} : {goal}")
        yield claim, total < 0, (bounds, capped)


def check_stride_loop(message, spec):
    bounds, capped = spec
    pairs = re.findall(r"(\w+) = (\d+)", message)
    point = {key: int(value) for key, value in pairs}
    # Zero lengths satisfy all the pointwise caps, for any N and f.
    if capped:
        for i in range(len(bounds)):
            if point.pop(f"k{i}", None) != 0:
                raise SystemExit(f"missing zero jump assignment in {message}")
    expected = len(bounds) * (2 if capped else 1)
    if "self-loop with" not in message or len(pairs) != expected or set(point) != {b[0] for b in bounds}:
        raise SystemExit(f"missing common self-loop in {message}")
    for src, dst, delta, exact in bounds:
        actual = point[dst] - point[src]
        if actual > delta or (exact and actual != delta):
            raise SystemExit(f"invalid assignment for {bounds} in {message}")


def chain_cases():
    # The three links compose to an allowance of a+b on the active
    # extremum. At zero or above, both counters can stay at the same
    # sufficiently large height. Test each orientation of the equality.
    changes = (-38, -1, 0, 1, 37)
    for high, reverse, a, b in product((True, False), (True, False), changes, changes):
        eq = "v = u + 7" if reverse else "u + 7 = v"
        new = (" ∧ " if high else " ∨ ").join(shifted_le(f"{c} y", "u", a) for c in "pq")
        old = (" ∨ " if high else " ∧ ").join(shifted_le("v", f"{c} x", b + 7) for c in "pq")
        claim = ("(R : α → α → Prop) (p q : α → ℕ) "
                 f"(h : ∀ x y, R x y → ∃ u v : ℕ, ({new}) ∧ {eq} ∧ ({old})) : "
                 "∃ m : α → ℕ, ∀ x y, R x y → m y < m x")
        yield claim, a + b < 0, (high, a, b)

    # Each visit has its own witness. Its lower bound differs by mode.
    for a, b in product(changes, changes):
        on = shifted_le("n", "p x", a + 3)
        off = shifted_le("n", "q x", b + 11)
        claim = ("(R : α → α → Prop) (P : α → Prop) (p q : α → ℕ) "
                 f"(h : ∀ x y, R x y → ∃ n, (P x ∧ ¬P y ∧ q y + 3 ≤ n ∧ {on}) ∨ "
                 f"(¬P x ∧ P y ∧ p y + 11 ≤ n ∧ {off})) : relation.terminating R")
        yield claim, a + b < 0, (None, a, b)


def check_chain_loop(message, spec):
    high, a, b = spec
    # Check every original inequality, independently of path summation.
    if high is not None:
        pairs = re.findall(r"(\w+) = (\d+)", message)
        state = {key: int(value) for key, value in pairs}
        if "self-loop with" not in message or len(pairs) != 4 or set(state) != set("pquv"):
            raise SystemExit(f"missing self-loop assignment in {message}")
        value = (max if high else min)(state["p"], state["q"])
        if not (value <= state["u"] + a and state["u"] + 7 == state["v"] <= value + b + 7):
            raise SystemExit(f"invalid witness for {spec} in {message}")
        return
    match = re.fullmatch(r"\s*counterexample: cycle \(P, ([pqn, ]+)\) = (.+)", message)
    if not match or sorted(match[1].split(", ")) != sorted("pqn"):
        raise SystemExit(f"missing two-mode witness in {message}")
    points = re.findall(r"\((true|false), (\d+), (\d+), (\d+)\)", match[2])
    if len(points) != 3 or points[0] != points[2] or points[0][0] == points[1][0]:
        raise SystemExit(f"expected a closed two-mode walk in {message}")
    states = {label: dict(zip(match[1].split(", "), map(int, values))) for label, *values in points}
    x, y = states["true"], states["false"]
    if not (y["q"] + 3 <= x["n"] <= x["p"] + a + 3 and x["p"] + 11 <= y["n"] <= y["q"] + b + 11):
        raise SystemExit(f"invalid mode witness for {spec} in {message}")


def threshold_cases():
    # The first branch spends a units of p for b units of q. The
    # second undoes k such steps. If k*a is in range, these k+1
    # steps repeat exactly. Otherwise q + (b+1)*(p if inside else 0)
    # drops strictly on both branches.
    for (a, b), k, margin, strict, reverse in product(
            ((1, 1), (2, 7), (13, 3)), (2, 17, 65537), (-1, 0, 1), (False, True), (False, True)):
        jump = k * a
        limit = jump + margin
        guard = f"p x < {limit + 1}" if strict else f"p x ≤ {limit}"
        spend = f"({guard} ∧ p y + {a} = p x ∧ q y = q x + {b})"
        reset = f"(p y = p x + {jump} ∧ q y + {k * b} = q x)"
        law = f"{reset} ∨ {spend}" if reverse else f"{spend} ∨ {reset}"
        goal = "relation.terminating R" if reverse else "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"
        yield f"(R : α → α → Prop) (p q : α → ℕ) (h : ∀ x y, R x y → {law}) : {goal}", jump > limit


def bounded_resets():
    # A strict lexicographic step has finitely many successor tuples.
    # Once the earlier targets are fixed, each reset has a finite bound.
    # Induction on tuples thus gives a finite longest path from each one.
    # A weak final arm instead permits the all-zero self-loop.
    for n, arg, reverse, shifted, strict in product(
            range(2, 9), ("parameter", "previous", "target", "self", "both"), (False, True),
            (False, True), (False, True)):
        counters = "pqrstuvw"[:n]
        params = "(N : ℕ)" if arg == "parameter" else "(f : ℕ → ℕ)"
        arms = []
        for i, pivot in enumerate(counters):
            tests = [f"{c} x = {c} y" if shifted else f"{c} y ≤ {c} x" for c in counters[:i]]
            if i == n - 1 and not strict:
                tests.append(f"{pivot} y ≤ {pivot} x")
            else:
                tests.append(f"{pivot} y + 2 ≤ {pivot} x" if shifted else f"{pivot} y < {pivot} x")
            for j in range(i + 1, n):
                prev, c = counters[j - 1:j + 1]
                cap = {"parameter": "N", "previous": f"f ({prev} x)", "target": f"f ({prev} y)",
                       "self": f"f ({c} x)", "both": f"f ({prev} y + {c} x)"}[arg]
                tests.append(f"{cap} = {c} y" if shifted else f"{c} y ≤ {cap}")
            arms.append(f"({' ∧ '.join(tests)})")
        if reverse:
            arms.reverse()
        yield (f"(R : α → α → Prop) ({' '.join(counters)} : α → ℕ) {params} "
               f"(step : ∀ x y, R x y → {' ∨ '.join(arms)}) : "
               "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"), strict


def reset_dependencies():
    # Each inner target on the first arm depends on one of p, q, r, s.
    # If all paths reach p, every source has finitely many successor
    # tuples. Otherwise take f = identity. Drop p from 1 to 0 and put
    # arbitrary N on a cycle and zero elsewhere. The earliest counter
    # on that cycle can count down N steps, setting later targets to 0.
    # This rules out a natural rank even though every arm is lexicographic.
    for parents in product("pqrs", repeat=3):
        edges = dict(zip("qrs", parents))
        bounded = {"p"}
        for _ in edges:
            bounded.update(c for c, dep in edges.items() if dep in bounded)
        arms = []
        for i, pivot in enumerate("pqrs"):
            tests = [f"{c} y = {c} x" for c in "pqrs"[:i]]
            tests.append(f"{pivot} y < {pivot} x")
            for c in "pqrs"[i + 1:]:
                dep = pivot if i else edges[c]
                tests.append(f"{c} y ≤ f ({dep} y)")
            arms.append(f"({' ∧ '.join(tests)})")
        yield (f"(R : α → α → Prop) (p q r s : α → ℕ) (f : ℕ → ℕ) "
               f"(step : ∀ x y, R x y → {' ∨ '.join(arms)}) : "
               "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"), len(bounded) == 4, (edges, "tuple")


def joint_bounds():
    # For each of three intermediate counters, choose a bound with two
    # inputs. Mark a nonempty set that includes r or s and gives every
    # marked counter a marked input. Such a set can carry an arbitrary N
    # at p=0 (set the other counters to zero, take f=max). Conversely
    # any cycle reachable from r or s gives such a mark, so if no mark
    # works, induction from p bounds both arguments for every f.
    def choices(c):
        a, b = (v for v in "rst" if v != c)
        return ("pp", "p" + a, "p" + b, a + b, c + "p")

    marks = [set(bits) for bits in ("r", "s", "rs", "rt", "st", "rst")]
    for args in product(*(choices(c) for c in "rst")):
        edges = dict(zip("rst", args))
        valid = not any(all(mark.intersection(edges[c]) for c in mark) for mark in marks)

        def estimates(state):
            return " ∧ ".join(f"{c} {state} ≤ f ({a} {state}) ({b} {state})"
                              for c, (a, b) in edges.items())

        goal = "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"
        yield (f"(R : α → α → Prop) (p q r s t : α → ℕ) (f : ℕ → ℕ → ℕ) "
               f"(step : ∀ x y, R x y → (p y < p x ∧ q y ≤ f (r y) (s y) ∧ {estimates('y')}) ∨ "
               f"(p y ≤ p x ∧ q y < q x)) : {goal}"), valid, (edges, "reset")
        # For jumps take f=max+1. From p=1 with all other counters zero,
        # jump one edge to any length-N chain at p=0. Marked counters
        # set to N make every subsequent jump longer than the chain.
        yield (f"(R : α → α → Prop) (p r s t : α → ℕ) (f : ℕ → ℕ → ℕ) "
               f"(budget : ∀ x, {estimates('x')}) "
               f"(step : ∀ x y, relation.steps R (f (r x) (s x)) x y → p y < p x) : {goal}"), valid, (edges, "jump")


def irrelevant_bounds():
    # The useful bound can follow more hypotheses than the search
    # allows intermediate terms. Its position must not affect success.
    for n, reverse in product((12, 24), (False, True)):
        extra = [f"a{i}" for i in range(n)]
        bounds = [f"{c} x ≤ N" for c in extra + ["r"]]
        if reverse:
            bounds.reverse()
        yield (f"(R : α → α → Prop) (p q r {' '.join(extra)} : α → ℕ) (f : ℕ → ℕ) (N : ℕ) "
               f"(bounds : ∀ x, {' ∧ '.join(bounds)}) "
               "(step : ∀ x y, R x y → (p y < p x ∧ q y ≤ f (r y)) ∨ (p y ≤ p x ∧ q y < q x)) : "
               "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"), True


def branch_covers():
    # Test a root with arbitrarily long disjoint finite arms. Each child
    # has a unique parent and belongs to its own singleton list. Use
    # parent for every state map and singleton for every list map. If this
    # model satisfies the law it terminates but admits no natural rank.
    # Otherwise each disjunctive branch restricts y to a finite set.
    atoms = [("y ∈ out x", False), ("y = f x", False), ("g x = y", False),
             ("x = parent y", True), ("y ∈ own y", True)]
    for (a, i), (b, j), (c, k) in product(atoms, repeat=3):
        for law, escapes in [(f"{a} ∧ ({b} ∨ {c})", i and (j or k)),
                             (f"{a} ∨ ({b} ∧ {c})", i or (j and k))]:
            yield (f"(R : α → α → Prop) (out own : α → list α) (f g parent : α → α) "
                   f"(wf : relation.terminating R) (h : ∀ x y, R x y → {law}) : "
                   "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"), not escapes


def choice_goal(args, law, goal):
    premise = "(wf : relation.terminating R)"
    if goal == "rank":
        conclusion = "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"
    elif goal == "closure":
        premise = f"(a : α) {premise}"
        conclusion = "set.finite (reachable R a)"
    else:
        assert goal == "path"
        premise = "(a : α) (many : ¬set.finite (reachable R a))"
        conclusion = "∃ walk : ℕ → α, walk 0 = a ∧ ∀ n, R (walk n) (walk (n + 1))"
    return f"(R : α → α → Prop) {args} {premise} (law : ∀ x y, R x y → {law}) : {conclusion}"


def indexed_choices(goal="rank"):
    # The disjoint finite arms from branch_covers can be numbered by ℕ.
    # Give each state s its number, k s = number s + 1, and [number s].
    # For a destination-dependent guard take i = number y. Then g and
    # out can decode i to y and [y]. The last two rows allow any y,
    # even with i = number x, by taking h y i = y and own y = [y].
    indices = ["i < k {}", "i ∈ labels {}", "i = number {}"]
    rows = [("y = f x", "direct"), ("y ∈ states x", "direct"),
            ("y = g x i", "indexed"), ("g x i = y", "indexed"), ("y ∈ out i", "indexed"),
            ("y = h y i", "free"), ("y ∈ own y", "free")]
    for src, guard, (row, kind) in product("xy", indices, rows):
        finite = kind == "direct" or (kind == "indexed" and src == "x")
        bound = guard.format(src)
        for body in [f"{bound} ∧ {row}", f"{row} ∧ {bound}",
                     f"({bound} ∧ {row}) ∨ (i ≤ k x ∧ y = g x i)"]:
            args = ("(k number : α → ℕ) (labels : α → list ℕ) (g h : α → ℕ → α) "
                    "(f : α → α) (states own : α → list α) (out : ℕ → list α)")
            yield choice_goal(args, f"∃ i, {body}", goal), finite


def code_covers(goal="rank"):
    # An unconstrained code can be constant zero on all arms. Taking
    # q x = 0 and out x = [0] then satisfies every test on that code.
    tests = ["{} y ≤ q x", "{} y ∈ out x", "{} y = q x", "q x = {} y"]
    for a, b, op, c, d in product(tests, tests, "∧∨", (False, True), (False, True)):
        inj = "".join(f"(inj_{name} : function.injective {name}) " for name, ok in [("c", c), ("d", d)] if ok)
        law = f"{a.format('c')} {op} {b.format('d')}"
        finite = (c or d) if op == "∧" else (c and d)
        args = f"(q c d : α → ℕ) (out : α → list ℕ) {inj}".rstrip()
        yield choice_goal(args, law, goal), finite


def closure_cases():
    # With enough evidence for finite branching, termination makes
    # the reachable set finite. Conversely, infinitely many reachable
    # vertices force an infinite path. The same disjoint finite arms
    # rooted at a refute both implications when the evidence is weak.
    for goal in ("closure", "path"):
        for claim, valid in indexed_choices(goal):
            yield claim, valid, None
        for claim, valid in code_covers(goal):
            yield claim, valid, goal


def check_height(message, spec):
    edges, kind = spec
    match = re.fullmatch(
        r"\s*no natural rank in this model: A → B\(n\), B\(n\+1\) → B\(n\) for all n, "
        r"\(([^)]+)\) at A = \(([^)]+)\), at B\(n\) = \(([^)]+)\), numerical functions = (.+)", message)
    if not match:
        raise SystemExit(f"missing finite path model for {spec}: {message}")
    names, start, levels = [part.split(", ") for part in match.groups()[:3]]
    expected = set(edges) | ({"p"} if kind == "jump" else {"p", "q"})
    if set(names) != expected or len(names) != len(expected) or len(levels) != len(names):
        raise SystemExit(f"bad counters in {message}")
    if start != ["1" if c == "p" else "0" for c in names] or not set(levels) <= {"0", "n"}:
        raise SystemExit(f"bad initial state in {message}")
    marked = {c for c, value in zip(names, levels) if value == "n"}
    # At A the outer counter drops. At B(n) every counter equal to n
    # must have a supporting input equal to n on the first arm. For an
    # ordered tuple, the first marked counter pays for B(n+1) → B(n).
    if "p" in marked or not marked or match[4] != ("max + 1" if kind == "jump" else "max"):
        raise SystemExit(f"bad level in {message}")
    if kind == "reset":
        edges = dict(edges, q="rs")
    if any(not marked.intersection(deps) for c, deps in edges.items() if c in marked):
        raise SystemExit(f"unjustified bound for {edges} in {message}")
    if (kind == "jump" and not marked.intersection("rs")) or (kind == "reset" and "q" not in marked):
        raise SystemExit(f"insufficient jump or reset in {message}")


def guarded_resets():
    # Each arm decreases its own counter and may reset the other.
    # An infinite path must visit both arms infinitely often. Conversely,
    # any closed walk using both can repeat by resetting each counter
    # to the number of its upcoming steps on that walk.
    guards = list(product((None, 0, 1), repeat=2))
    edges = {g: [(u, v) for u, v in product((0, 1), repeat=2)
                 if g[0] in (None, u) and g[1] in (None, v)] for g in guards}

    def arm(guard, counter, numeric):
        tests = []
        for x, bit in zip("xy", guard):
            if bit is not None:
                if numeric:
                    tests.append(f"r {x} < 7" if bit else f"7 ≤ r {x}")
                else:
                    tests.append(f"P {x}" if bit else f"¬P {x}")
        tests.append(f"{counter} y < {counter} x")
        return f"({' ∧ '.join(tests)})"

    for numeric, a, b in product((False, True), guards, guards):
        # With two vertices, reachability is identity plus the edges.
        reach = {(0, 0), (1, 1)} | set(edges[a]) | set(edges[b])
        mixed = any((v, s) in reach and (t, u) in reach for u, v in edges[a] for s, t in edges[b])
        arg = "r : α → ℕ" if numeric else "P : α → Prop"
        law = f"{arm(a, 'p', numeric)} ∨ {arm(b, 'q', numeric)}"
        claim = (f"(R : α → α → Prop) (p q : α → ℕ) ({arg}) "
                 f"(h : ∀ x y, R x y → {law}) : relation.terminating R")
        flags = (edges[a], edges[b]) if "P " in law else None
        yield claim, not mixed, flags


def check_flag_cycle(message, edges):
    match = re.fullmatch(r"\s*counterexample: cycle \(P, ([pq]), ([pq])\) = (.+)", message)
    if not match or match[1] == match[2]:
        raise SystemExit(f"missing flag or counter in {message}")
    points = []
    for point in match[3].split(" → "):
        m = re.fullmatch(r"\((true|false), (\d+), (\d+)\)", point)
        if not m:
            raise SystemExit(f"invalid state in {message}")
        points.append((int(m[1] == "true"), {match[1]: int(m[2]), match[2]: int(m[3])}))
    if len(points) < 2 or points[0] != points[-1]:
        raise SystemExit(f"unclosed walk in {message}")
    for (u, old), (v, new) in zip(points, points[1:]):
        if not any((u, v) in allowed and new[c] < old[c] for c, allowed in zip("pq", edges)):
            raise SystemExit(f"invalid guarded transition in {message} for {edges}")


def wide_cases():
    # One circuit transfers the value to the next counter. A negative
    # total decreases the sum. Otherwise the offsets admit a self-loop.
    for n, gap, total, reverse in product((7, 8), (0, 17, 130001), (-1, 0, 1), (False, True)):
        names = "pqrstuvw"[:n]
        pairs = list(zip(names, names[1:] + names[0]))
        bounds = [offset_bound(a, b, gap if i < n - 1 else total - (n - 1) * gap)
                  for i, (a, b) in enumerate(pairs)]
        if reverse:
            bounds.reverse()
        goal = "relation.terminating R" if reverse else "∃ m : α → ℕ, ∀ x y, R x y → m y < m x"
        yield (f"(R : α → α → Prop) ({' '.join(names)} : α → ℕ) "
               f"(h : ∀ x y, R x y → {' ∧ '.join(bounds)}) : {goal}"), total < 0
    # Rotating the paying pair exhausts the shifted-group budget.
    # In either branch the sum still falls by at least one.
    for names in ("pqrstuv", "pqrstuvw"):
        pairs = list(zip(names, names[1:] + names[0]))
        arms = []
        for k in (0, 1):
            changes = [0] * len(names)
            changes[k:k+2] = [1, -2]
            bounds = [offset_bound(a, b, d) for (a, b), d in zip(pairs, changes)]
            arms.append(f"({' ∧ '.join(bounds)})")
        yield (f"(R : α → α → Prop) ({' '.join(names)} : α → ℕ) "
               f"(h : ∀ x y, R x y → {' ∨ '.join(arms)}) : relation.terminating R"), True


def run_blocks(message):
    """Decode a constant loop, periodic walk or run of repeated updates."""
    if "self-loop with all counters constantly zero" in message:
        return (), (), [(1, ())]
    if "self-loop with" in message:
        pairs = re.findall(r"(\w+) = (\d+)", message)
        return [k for k, _ in pairs], [int(v) for _, v in pairs], [(1, [0] * len(pairs))]

    def numbers(s):
        return tuple(map(int, s.split(", ")))

    match = re.fullmatch(r"\s*counterexample: cycle \(([\w, ]+)\) = (.+)", message)
    if match:
        points = [numbers(p) for p in re.findall(r"\(([\d, ]+)\)", match[2])]
        if len(points) < 2 or points[0] != points[-1]:
            raise SystemExit(f"unclosed walk in {message}")
        blocks = [(1, [v - u for u, v in zip(a, b)]) for a, b in zip(points, points[1:])]
        return match[1].split(", "), points[0], blocks

    match = re.fullmatch(r"\s*counterexample: repeat \(([\w, ]+)\) from \(([\d, ]+)\) by (.+), net \(([\d, ]+)\)", message)
    if not match:
        raise SystemExit(f"missing repeatable run in {message}")
    blocks = [(int(n), numbers(v)) for n, v in re.findall(r"(\d+) × \(([-\d, ]+)\)", match[3])]
    if not blocks or tuple(sum(n * d for (n, _), d in zip(blocks, col))
                           for col in zip(*(ds for _, ds in blocks))) != numbers(match[4]):
        raise SystemExit(f"wrong net change in {message}")
    return match[1].split(", "), numbers(match[2]), blocks


def check_run(message, claim):
    # Evaluate the generated formula itself with Python integers. On
    # each block every inequality is affine in the step and round.
    names, start, blocks = run_blocks(message)
    if len(set(names)) != len(names) or len(names) != len(start) or not blocks:
        raise SystemExit(f"bad coordinates in {message}")
    if any(n <= 0 or len(ds) != len(names) for n, ds in blocks):
        raise SystemExit(f"bad block in {message}")
    net = [sum(n * ds[i] for n, ds in blocks) for i in range(len(names))]
    if any(d < 0 for d in net):
        raise SystemExit(f"negative growth in {message}")
    law = claim.split("R x y → ", 1)[1].split(") : ", 1)[0]
    prefix = "p x ≤ N ∧ 0 < t x ∧ "
    common = []
    if law.startswith(prefix):
        common = ["p x ≤ N", "0 < t x"]
        law = law[len(prefix):]
    branches = [common + arm.strip("()").split(" ∧ ") for arm in law.split(" ∨ ")]

    def value(expr, old, new):
        def factor(term):
            if term.isdigit():
                return int(term)
            if term == "N":
                return old["N"]
            key, state = term.split()
            return (old if state == "x" else new).get(key, 0)
        return sum(prod(factor(t) for t in part.split(" * ")) for part in expr.split(" + "))

    current = list(start)
    for count, change in blocks:
        if "N" in names and change[names.index("N")] != 0:
            raise SystemExit(f"scalar parameter changed in {message}")

        def point(step, rnd):
            return dict(zip(names, (v + step * d + rnd * g for v, d, g in zip(current, change, net))))

        def valid(test):
            lhs, op, rhs = re.split(r" ([≤<=]) ", test)

            def gap(step, rnd):
                old, new = point(step, rnd), point(step + 1, rnd)
                return value(rhs, old, new) - value(lhs, old, new) - int(op == "<")

            first, last = gap(0, 0), gap(count - 1, 0)
            slope = gap(0, 1) - first
            return first == last == slope == 0 if op == "=" else min(first, last, slope) >= 0

        if not any(all(valid(t) for t in branch) for branch in branches):
            raise SystemExit(f"invalid transition in {message} for {law}")
        current = list(point(count, 0).values())
        if any(v < 0 for v in current):
            raise SystemExit(f"negative counter in {message}")


def check_cycle(message, bounds):
    points = re.findall(r"\((true|false|\d+), (\d+)\)", message)
    if "counterexample: cycle" not in message or len(points) < 2 or points[0] != points[-1]:
        raise SystemExit(f"expected a closed cycle, got {message}")
    for (i, x), (j, y) in zip(points, points[1:]):
        if (i, j) not in bounds or int(y) > int(x) + bounds[i, j]:
            raise SystemExit(f"invalid transition in {message} for {bounds}")


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: auto_ranking.py SATORI_BINARY")
    examples = list(cases()) + list(resets())
    examples.extend(variable_exchanges())
    examples.extend(bounded_exchanges())
    examples.extend(switching_counters())
    examples.extend(nested_rankings())
    examples.extend(switching_pairs())
    examples.extend(wide_cases())
    examples.extend(threshold_cases())
    flag_cycles = {}
    for claim, valid, flags in guarded_resets():
        if not valid and flags is not None:
            flag_cycles[len(examples)] = flags
        examples.append((claim, valid))
    run_count = len(examples)
    zero_loops = set()
    for claim, valid in chain(path_rankings(), window_cases(), bounded_resets()):
        if not valid:
            zero_loops.add(len(examples))
        examples.append((claim, valid))
    expected_cycles = {}
    for claim, valid, bounds in chain(mode_cases(), component_cases()):
        if not valid:
            expected_cycles[len(examples)] = bounds
        examples.append((claim, valid))
    active_cycles = {}
    for claim, valid, spec in chain(active_cases(), mixed_cases()):
        if not valid:
            active_cycles[len(examples)] = spec
        examples.append((claim, valid))
    chain_loops = {}
    for claim, valid, spec in chain_cases():
        if not valid:
            chain_loops[len(examples)] = spec
        examples.append((claim, valid))
    stride_loops = {}
    for claim, valid, spec in stride_cases():
        if not valid:
            stride_loops[len(examples)] = spec
        examples.append((claim, valid))
    examples.extend(irrelevant_bounds())
    uncovered = set()
    for claim, valid in branch_covers():
        if not valid:
            uncovered.add(len(examples))
        examples.append((claim, valid))
    missing_cover = set()
    for claim, valid in indexed_choices():
        if not valid:
            missing_cover.add(len(examples))
        examples.append((claim, valid))
    constant_codes = set()
    for claim, valid in code_covers():
        if not valid:
            constant_codes.add(len(examples))
        examples.append((claim, valid))
    unbounded = {}
    for claim, valid, spec in chain(reset_dependencies(), joint_bounds()):
        if not valid:
            unbounded[len(examples)] = spec
        examples.append((claim, valid))
    rank_count = len(examples)
    reach_models = {}
    for claim, valid, kind in closure_cases():
        if not valid and kind:
            reach_models[len(examples)] = kind
        examples.append((claim, valid))
    source = "import ranking\n" + "".join(f"+ row{i} {claim} := by auto\n"
                                         for i, (claim, _) in enumerate(examples))
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "updates.sat"
        path.write_text(source, encoding="utf-8")
        run = subprocess.run([sys.argv[1], "check", "--no-cache", str(path)],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
    if run.returncode != 1 or run.stdout.count("✗") != sum(not valid for _, valid in examples):
        raise SystemExit(run.stdout[-1200:])
    proofs = set(re.findall(r"^✓ row(\d+) :", run.stdout, re.M))
    rejected = set(re.findall(r"\(theorem row(\d+)\): [^\n]*auto failed", run.stdout))
    for i, (claim, valid) in enumerate(examples):
        if (str(i) in proofs) != valid or (str(i) in rejected) == valid:
            raise SystemExit(f"wrong result for row{i} {claim} (valid={valid})")
    messages = {int(i): line for i, line in re.findall(
        r"\(theorem row(\d+)\): [^\n]*auto failed\n([^\n]*)", run.stdout)}
    for i, (claim, valid) in enumerate(examples):
        if valid:
            continue
        msg = messages.get(i, "")
        if i in reach_models:
            reason = ("infinitely many reachable states from A" if reach_models[i] == "closure"
                      else "every path from A ends")
            expected = (f"counterexample: {reason}: A → B(n,n), B(n,k+1) → B(n,k) for k < n, "
                        "state maps = parent (parent of A = A), state lists = singleton, "
                        "injective codes = distinct state numbers, other codes = 0, code lists = [0]")
            if msg.strip() != expected:
                raise SystemExit(f"wrong reachability model for row{i} {claim}: {msg}")
        elif i >= rank_count and ("counterexample:" in msg or "no natural rank" in msg):
            raise SystemExit(f"unsupported reachability model for row{i} {claim}")
        if i in missing_cover and ("counterexample:" in msg or "no natural rank" in msg):
            raise SystemExit(f"unsupported model for row{i} {claim}")
        if i in constant_codes:
            model = ("no natural rank in this model: A → B(n,n), B(n,k+1) → B(n,k) for k < n, "
                     "state maps = parent (parent of A = A), state lists = singleton, "
                     "injective codes = distinct state numbers, other codes = 0, code lists = [0]")
            if msg.strip() != model:
                raise SystemExit(f"missing constant code model for row{i} {claim}: {msg}")
        if i in uncovered:
            model = ("no natural rank in this model: A → B(n,n), B(n,k+1) → B(n,k) for k < n, "
                     "state maps = parent (parent of A = A), list maps = singleton")
            if msg.strip() != model:
                raise SystemExit(f"missing finite arms for row{i} {claim}: {msg}")
        if i in unbounded:
            check_height(msg, unbounded[i])
        if i in flag_cycles:
            check_flag_cycle(msg, flag_cycles[i])
        elif i < run_count:
            check_run(msg, claim)
        elif i in zero_loops and "self-loop with all counters constantly zero" not in msg:
            raise SystemExit(f"missing zero loop for row{i} {claim}")
    print(f"{sum(not valid for _, valid in examples[:run_count])} repeatable executions verified")
    print(f"{len(zero_loops)} constant-zero path and reset loops verified")
    for i, bounds in expected_cycles.items():
        check_cycle(messages.get(i, ""), bounds)
    for i, spec in active_cycles.items():
        check_active_cycle(messages.get(i, ""), spec)
    for i, spec in chain_loops.items():
        check_chain_loop(messages.get(i, ""), spec)
    for i, spec in stride_loops.items():
        check_stride_loop(messages.get(i, ""), spec)
    print(f"{len(stride_loops)} common self-loops verified across strides")
    print(f"{len(chain_loops)} loops with local witnesses verified")
    print(f"{len(expected_cycles) + len(active_cycles)} reported mode cycles verified")
    print(f"{len(uncovered)} unbounded families of finite paths verified")
    print(f"{len(missing_cover)} insufficient index constraints rejected")
    print(f"{len(constant_codes)} constant code models verified")
    proved = sum(valid for _, valid in examples[rank_count:])
    failed = len(examples) - rank_count - proved
    print(f"{proved} reachable-set and path goals proved, {failed} rejected, {len(reach_models)} models verified")
    repeatable = len(rejected) - failed - len(unbounded) - len(uncovered) - len(missing_cover) - len(constant_codes)
    print(f"{len(proofs) - proved} rankings proved, {repeatable} repeatable transitions rejected, "
          f"{len(unbounded)} unbounded resets or jumps rejected")


if __name__ == "__main__":
    main()
