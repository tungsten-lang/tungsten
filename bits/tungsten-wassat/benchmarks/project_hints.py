#!/usr/bin/env python3
"""Suggest an untrusted schedule projection and prices for Wassat.

Use a PSPLIB multi-mode input and its order-encoded R-GGT DIMACS. The
solver checks every restriction against the DIMACS. No start times,
solutions or partial mode selections are supplied. Requires SciPy for
the optional constant price optimization.
"""
import argparse
import itertools
import json
from pathlib import Path


def numbers(text):
    for line in text.splitlines():
        if line.lstrip()[:1].isdigit():
            yield list(map(int, line.split()))


def project(path):
    text = path.read_text()
    prec, modes = text.split("PRECEDENCE RELATIONS:")[1].split("REQUESTS/DURATIONS:")
    modes, capacities = modes.split("RESOURCEAVAILABILITIES:")
    successors = {i: children for i, _, _, *children in numbers(prec)}
    jobs = {}
    for row in numbers(modes):
        if len(row) == 7:
            job = row.pop(0)
            jobs[job] = []
        jobs[job].append(row[1:])
    real = range(2, len(jobs))
    if not 1 <= len(real) <= 30 or any(len(jobs[i]) != 3 for i in real):
        raise ValueError("expected at most 30 jobs with three modes apiece")
    return real, jobs, successors, next(numbers(capacities))


def uniform_prices(real, jobs, successors, capacities):
    # Maximize the total minimum charge of the unstarted jobs for one
    # unit of charge per slot. The last two columns price both budgets.
    import numpy as np
    from scipy.optimize import linprog

    a, b, c, d = capacities
    ancestors = {i: set() for i in real}
    patterns = [((), set(), 0, 0)]
    for i in real:
        for j in successors[i]:
            if j in real:
                ancestors[j].update(ancestors[i] | {i})
        extra = []
        for row, selected, x, y in patterns:
            if selected & ancestors[i]:
                continue
            for k, (_, p, q, _, _) in enumerate(jobs[i]):
                if x + p <= a and y + q <= b:
                    extra.append((row + (3 * (i - 2) + k,), selected | {i}, x + p, y + q))
        patterns.extend(extra)
        if len(patterns) > 100000:
            raise ValueError("too many concurrent patterns for price optimization")
    n = len(real)
    matrix = np.zeros((len(patterns) + 3 * n, 4 * n + 2))
    rhs = np.zeros(len(matrix))
    for j, (pattern, *_) in enumerate(patterns):
        matrix[j, list(pattern)] = 1
        rhs[j] = 1
    for i in real:
        for k, (duration, _, _, x, y) in enumerate(jobs[i]):
            z = 3 * (i - 2) + k
            row = matrix[len(patterns) + z]
            row[z] = -duration
            row[3 * n + i - 2] = 1
            row[-2:] = [-x, -y]
    objective = [0] * (3 * n) + [-1] * n + [c, d]
    result = linprog(objective, A_ub=matrix, b_ub=rhs, method="highs")
    if not result.success:
        raise ValueError(result.message)
    integer = [round(100000 * v) for v in result.x]
    yield [integer[-2:]], [integer[:3 * n]], []


def time_prices(path):
    # Only prices and nonnegative edge multipliers are used. Discard
    # branch metadata, precomputed maxima and lower bounds.
    lines = iter(path.read_text().splitlines())
    next(lines)
    for line in lines:
        if ".json " not in line:
            continue
        name = line.split()[0]
        price = json.loads((path.parent / "stretch" / name).read_text())
        count, *values = map(int, next(lines).split())
        if len(values) != 2 * count:
            raise ValueError("incomplete budget multipliers")
        pairs = list(zip(values[::2], values[1::2]))
        yield pairs, price["weights"], price["precedence"]


def hints(cnf, mm, horizon, prices=None):
    real, jobs, successors, capacities = project(mm)
    clauses = [tuple(map(int, line.split()[:-1])) for line in cnf.read_text().splitlines()
               if line and line[0] in "-123456789"]
    roots = [-row[0] for row in clauses if len(row) == 1 and row[0] < 0]
    first = next(row[0] for row in clauses if len(row) == 3 and min(row) > 0)
    pairs = set(row for row in clauses if len(row) == 2)
    blocks = []
    start = 2
    for v in range(start, first):
        if (-v, v + 1) not in pairs:
            blocks.append((start, v))
            start = v + 1
            if len(blocks) == len(real):
                break
    gates = {}
    for row in clauses:
        if len(row) >= 2 and start < row[0] < first and -first - 3 * len(real) < row[1] <= -first:
            gates.setdefault(-row[1], []).append(row[0])
    # The last slots may have only one nontrivial renewable constraint.
    # Infer activity origins from the common leaves of the Horn cones.
    rules = {}
    for row in clauses:
        pos = [x for x in row if x > 0]
        if len(pos) == 1 and pos[0] >= first + 3 * len(real):
            rules.setdefault(pos[0], set()).update(-x for x in row if x < 0)
    times = {}
    slot = -1
    previous = set()
    for root in roots[:-2]:
        pending, seen = [root], set()
        while pending:
            v = pending.pop()
            if v not in seen:
                seen.add(v)
                pending.extend(rules.get(v, ()))
        leaves = {v for v in seen if start < v < first}
        if leaves.isdisjoint(previous):
            slot += 1
        previous = leaves
        for v in leaves:
            times[v] = slot
    profiles = list(time_prices(prices) if prices else uniform_prices(real, jobs, successors, capacities))
    yield [len(real), horizon, *capacities, first, *roots[-2:], len(profiles)]
    if len(blocks) != len(real):
        raise ValueError("incomplete start-time chains")
    for i, (a, b) in zip(real, blocks):
        mode = first + 3 * (i - 2)
        length = len(gates[mode])
        base = min(gates[mode])
        offsets = {times[v] - (v - base) % length
                   for k in range(3) for v in gates[mode + k] if v in times}
        if len(offsets) != 1:
            raise ValueError(f"inconsistent time origins for job {i}")
        mask = sum(1 << (j - 2) for j in successors[i] if j in real)
        yield [a, b, offsets.pop(), base, length, mask, *itertools.chain.from_iterable(jobs[i])]
    for multipliers, weights, edges in profiles:
        yield [len(multipliers), len(weights), len(edges), *itertools.chain.from_iterable(multipliers)]
        yield from weights
        for i, j, t, weight in edges:
            yield [i - 2, j - 2, t, weight]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("mm", type=Path)
    parser.add_argument("horizon", type=int)
    parser.add_argument("--prices", type=Path, help="use the archived time-dependent dual prices")
    for fields in hints(**vars(parser.parse_args())):
        print(*fields)
