#!/usr/bin/env python3
"""Generate signed, permuted SAT proposals and check every answer by replay."""

from collections import Counter
from itertools import combinations, permutations, product
import os
from pathlib import Path
import random
import subprocess
import tempfile

from sc2026 import competition_output, lane_of, model_satisfies


class Formula:
    def __init__(self):
        self.nv = 0
        self.rows = []

    def var(self):
        self.nv += 1
        return self.nv

    def write(self, path, rng, signed=True, ordered=False, keep_rows=False):
        labels = range(1, self.nv + 1)
        if not ordered:
            labels = rng.sample(labels, self.nv)
        mapping = [0] + [v * (rng.choice([-1, 1]) if signed else 1) for v in labels]
        if not keep_rows:
            rng.shuffle(self.rows)
        with path.open("w") as out:
            print("p cnf", self.nv, len(self.rows), file=out)
            for row in self.rows:
                lits = [mapping[x] if x > 0 else -mapping[-x] for x in row]
                rng.shuffle(lits)
                print(*lits, 0, file=out)


def tensor(rng, shape, zero=False):
    f = Formula()
    a, b, c = shape
    # Every slice decomposes into at most min(b,c) outer products.
    terms = [[f.var() for _ in range(a + b + c)] for _ in range(a * min(b, c))]
    for i, j, k in product(range(a), range(b), range(c)):
        acc = None
        for term in terms:
            x, y, z = term[i], term[a + j], term[a + b + k]
            g = f.var()
            f.rows.extend([(-x, -y, -z, g), (-g, x), (-g, y), (-g, z)])
            if acc is None:
                acc = g
            else:
                t = f.var()
                f.rows.extend([(-acc, -g, -t), (-acc, g, t), (acc, -g, t), (acc, g, -t)])
                acc = t
        f.rows.append((-acc if zero else rng.choice([acc, -acc]),))

    for left, right in zip(terms, terms[1:]):
        x, y = left[0], right[0]
        s = f.var()
        f.rows.extend([(-x, y), (-x, s), (y, s), (x, -y, -s)])
        for x, y in zip(left[1:], right[1:]):
            t = f.var()
            f.rows.extend([(-s, -x, y), (-s, -x, t), (-s, y, t), (x, -y, -t), (-t, s)])
            s = t
    return f


def brent(rank):
    """Encode tr(ABC) over F2 with binary ANDs and a chain of XORs."""
    f = Formula()

    def conjunction(x, y):
        z = f.var()
        f.rows.extend([(-x, -y, z), (x, -z), (y, -z)])
        return z

    def parity(x, y, z, odd=False):
        for signs in product((-1, 1), repeat=3):
            if (signs.count(-1) % 2) != odd:
                f.rows.append(tuple(s * v for s, v in zip(signs, (x, y, z))))

    products = []
    for term in range(rank):
        a, b, c = [[f.var() for _ in range(9)] for _ in range(3)]
        if term < 2:
            f.rows.extend((axis[4 * term],) for axis in (a, b, c))
        pairs = [conjunction(x, y) for x, y in product(a, b)]
        products.append([conjunction(xy, z) for xy, z in product(pairs, c)])

    for index, row in enumerate(zip(*products)):
        a, b, c = index // 81, index // 9 % 9, index % 9
        target = a % 3 == b // 3 and b % 3 == c // 3 and c % 3 == a // 3
        acc = row[0]
        for x in row[1:-2]:
            z = f.var()
            parity(acc, x, z)
            acc = z
        parity(acc, row[-2], row[-1], target)
    return f


def union_circuit(width):
    """Ask for every complement using a shared pool of pairwise unions."""
    f = Formula()
    words = [[f.var() for _ in range(width)] for _ in range(2 * width - 6)]

    def equal(x, y):
        if isinstance(y, bool):
            return x if y else -x
        t = f.var()
        f.rows.extend([(t, x, y), (t, -x, -y), (-t, x, -y), (-t, -x, y)])
        return t

    def conjunction(bits):
        t = f.var()
        f.rows.extend((-t, x) for x in bits)
        f.rows.append((t, *(-x for x in bits)))
        return t

    # Compare all pairs in descending order, guarded by equality of
    # the higher bits. Each comparison has its own asserted output.
    for left, right in combinations(words, 2):
        flag = f.var()
        f.rows.append((flag,))
        prefix = []
        for x, y in zip(reversed(left), reversed(right)):
            f.rows.append((-flag, x, -y, *(-p for p in prefix)))
            prefix = [conjunction([*prefix, equal(x, y)])]

    def either(x, y):
        if isinstance(x, bool):
            return x or y
        if isinstance(y, bool):
            return y or x
        t = f.var()
        f.rows.extend([(-t, x, y), (t, -x), (t, -y)])
        return t

    def require(choices):
        flag = f.var()
        f.rows.extend([(flag,), (-flag, *choices)])

    # Build all available pairs incrementally. Every internal word must
    # have a definition, and every requested output must be reachable.
    pool = []
    pairs = []
    for word in [[i == j for j in range(width)] for i in range(width)] + list(reversed(words)):
        if not isinstance(word[0], bool):
            require(conjunction([equal(x, y) for x, y in zip(word, pair)]) for pair in pairs)
        pairs.extend([either(x, y) for x, y in zip(word, other)] for other in pool)
        pool.append(word)
    for missing in range(width):
        choices = []
        for pair in pairs:
            if any(isinstance(x, bool) and x != (i != missing) for i, x in enumerate(pair)):
                continue
            choices.append(conjunction([x if i != missing else -x for i, x in enumerate(pair)
                                        if not isinstance(x, bool)]))
        require(choices)
    return f


def code(bits, value):
    return tuple(x if value & (1 << i) else -x for i, x in enumerate(bits))


def quasigroup(n):
    f = Formula()
    width = (n - 1).bit_length()
    table = {ij: [f.var() for _ in range(width)] for ij in permutations(range(n), 2)}
    for (i, j), word in table.items():
        for v in (i, j):
            flag = f.var()
            pattern = code(word, v)
            f.rows.append((-flag,))
            f.rows.extend((-flag, x) for x in pattern)
            f.rows.append((flag, *(-x for x in pattern)))
        for v in range(n, 1 << width):
            f.rows.append(tuple(-x for x in code(word, v)))
        # Address the cell (j*i, i*j) through a buffered selector bus.
        bus = []
        for x in table[j, i] + word:
            if x != word[-1]:
                t = f.var()
                f.rows.extend([(x, -t), (-x, t)])
                x = t
            s = f.var()
            f.rows.extend([(x, -s), (-x, s)])
            bus.append(s)
        for (u, v), output in table.items():
            guard = tuple(-x for x in code(bus, u + (v << width)))
            f.rows.extend((*guard, x) for x in code(output, i))
    return f


def latin_square(n):
    f = Formula()
    cells = {(i, j, k): f.var() for i, j, k in product(range(n), repeat=3)}
    for i, j in product(range(n), repeat=2):
        for row in ([cells[i, j, k] for k in range(n)],
                    [cells[i, k, j] for k in range(n)],
                    [cells[k, i, j] for k in range(n)]):
            f.rows.append(row)
            f.rows.extend((-x, -y) for x, y in combinations(row, 2))
    return f


def timetable():
    """Two classes, each with two one-period courses over three days."""
    f = Formula()
    courses = range(4)
    rooms = [[f.var() for _ in courses] for _ in courses]
    teachers = [[f.var() for _ in range(3)] for _ in courses]
    times = [[f.var() for _ in range(9)] for _ in courses]
    for row in rooms + teachers + times:
        f.rows.append(row)
        f.rows.extend((-x, -y) for x, y in combinations(row, 2))

    teaching = [[f.var() for _ in range(3)] for _ in range(3)]
    for i in courses:
        for d in range(3):
            day, p, q = f.var(), f.var(), f.var()
            a, b, c = times[i][3*d:3*d+3]
            f.rows.extend([(-day, a, b, c), (-a, day), (-b, day), (-c, day),
                           (-a, b, -c), (-day, -a, p), (-day, -p, q), (-day, -b, q),
                           (-day, -p, -b), (-day, -q, -c)])
            f.rows.extend((-day, -t, teaching[k][d]) for k, t in enumerate(teachers[i]))
    for slot in range(9):
        for room in courses:
            flags = [f.var() for _ in courses]
            f.rows.extend((-rooms[i][room], -times[i][slot], flags[i]) for i in courses)
            f.rows.extend((-x, -y) for x, y in combinations(flags, 2))
        for i in (0, 2):
            busy = f.var()
            x, y = times[i][slot], times[i+1][slot]
            f.rows.extend([(-x, busy), (-y, busy), (-x, -y)])
        for i, j in combinations(courses, 2):
            for k in range(3):
                f.rows.append((-teaching[k][slot//3], -teachers[i][k], -teachers[j][k],
                               -times[i][slot], -times[j][slot]))
    return f


def golfers():
    f = Formula()
    players = range(9)
    previous = {}
    for w in range(3):
        seats = [[f.var() for _ in players] for _ in players]
        for row in seats + list(zip(*seats)):
            f.rows.append(row)
            f.rows.extend((-u, -v) for u, v in combinations(row, 2))
        if w < 2:
            for i in players:
                f.rows.append((seats[i][i if w == 0 else 3 * (i % 3) + i // 3],))
        for g in range(3):
            flags = [f.var() for _ in players]
            for p, flag in enumerate(flags):
                choices = [row[p] for row in seats[3*g:3*g+3]]
                f.rows.append((-flag, *choices))
                f.rows.extend((-x, flag) for x in choices)
            for i, j in combinations(players, 2):
                met = f.var()
                f.rows.append((-flags[i], -flags[j], met))
                if (i, j) in previous:
                    old = previous[i, j]
                    f.rows.extend([(-old, met), (-old, -flags[i], -flags[j])])
                previous[i, j] = met
    return f


def split_product(width, target):
    """Schoolbook multiplication with two independently computed halves."""
    f = Formula()
    x, y = ([f.var() for _ in range(width)] for _ in range(2))
    f.rows.extend([(x[0],), (y[0],), x[1:], y[1:]])
    zero = f.var()
    f.rows.append((-x[0], -zero))

    def gate(inputs, function):
        v = f.var()
        for bits in product((0, 1), repeat=len(inputs)):
            row = [(-x if b else x) for x, b in zip(inputs, bits)]
            f.rows.append(row + [v if function(sum(bits)) else -v])
        return v

    def add(a, b, carry):
        result = []
        for u, v in zip(a, b):
            inputs = [w for w in (u, v, carry) if w is not None]
            if len(inputs) < 2:
                result.append(inputs[0] if inputs else None)
                carry = None
            else:
                result.append(gate(inputs, lambda n: n % 2))
                carry = gate(inputs, lambda n: n >= 2)
        return result

    def multiply(half):
        size = len(half) + width
        acc = [None] * size
        for i, bit in enumerate(half):
            row = [gate((bit, other), lambda n: n == 2) for other in y]
            acc = add(acc, [None] * i + row + [None] * (size-i-width), None)
        return acc

    k = width // 2
    low = [gate((v, zero), lambda n: n % 2) for v in multiply(x[:k])]
    high = [gate((v,), bool) for v in multiply(x[k:])]
    result = low[:k] + add(low[k:] + [zero] * k, high, zero)
    for i, bit in enumerate(result):
        f.rows.append((zero, bit if target >> i & 1 else -bit))
    return f


def word_sum(rng):
    """Compare a sum of shifted characters against a free low character."""
    f = Formula()
    words = [[f.var() for _ in range(7)] for _ in range(7)]
    f.rows.extend(words)
    f.rows.append(sum(words, [])[:32])
    zero = f.var()
    f.rows.append((-zero,))

    def xor(a, b):
        v = f.var()
        f.rows.extend([(a, b, -v), (-a, -b, -v), (a, -b, v), (-a, b, v)])
        return v

    shifts = [1, 5, 10, 15, 21, 26]
    offset = (83 - sum(rng.randrange(64, 128) << shift for shift in shifts)) % (1 << 32)
    total = [-zero if offset >> i & 1 else zero for i in range(32)]
    for word, shift in zip(words[1:], shifts):
        carry = zero
        for i in range(shift, 32):
            a = total[i]
            b = word[i-shift] if i-shift < 7 else zero
            total[i] = xor(xor(a, b), carry)
            out = f.var()
            for u, v in combinations((a, b, carry), 2):
                f.rows.extend([(-u, -v, out), (u, v, -out)])
            carry = out

    for i, value in enumerate(total):
        bit = xor(value, zero)
        if i < 7:
            f.rows.extend([(-bit, words[0][i]), (bit, -words[0][i])])
        else:
            f.rows.append((-bit,))
    return f


def layered_triples(n, fixed_ring=False):
    """Require every unordered label triple on concentric square layers."""
    f = Formula()
    labels = []

    def new_label():
        label = [f.var() for _ in range(n-1)]
        labels.append(label)
        return label

    grid = [[j if fixed_ring and (i in (0, n-1) or j in (0, n-1)) else new_label()
             for j in range(n)] for i in range(n)]
    cells = []
    for d in range((n+1)//2):
        side = range(d, n-d)
        rows = {i: new_label() for i in side}
        cols = {i: new_label() for i in side}
        cells.extend(((i, j, d), (rows[i], cols[j], grid[i][j])) for i in side for j in side)
    if fixed_ring:
        cells.sort()
    cover = {}
    for values in product(range(n), repeat=3):
        choices = cover.setdefault(tuple(sorted(values)), [])
        for _, cell in cells:
            if isinstance(cell[2], int):
                if cell[2] != values[2]:
                    hit = f.var()
                    choices.append(hit)
                    f.rows.append((-hit,))
                    continue
                cell = cell[:2]
            mismatch = [v if i >= x else -v for x, label in zip(values, cell)
                        for i, v in enumerate(label)]
            gate, hit, error = f.var(), f.var(), f.var()
            choices.append(hit)
            f.rows.extend((-x, gate) for x in mismatch)
            f.rows.append(mismatch + [-gate])
            f.rows.extend([(-error, gate, -hit), (hit, -gate, -error),
                           (error, -gate, -hit), (hit, error, gate), (-error,)])
    for label in labels:
        f.rows.extend((x, -y) for x, y in zip(label, label[1:]))
    f.rows.extend(cover.values())
    return f


def directed_tour(n):
    """A ring with two chords, paired directions and a counter per vertex."""
    f = Formula()
    arcs = {}
    for u, v in [(i, (i+1) % n) for i in range(n)] + [(0, 2), (0, 4)]:
        arcs[u, v] = f.var()
        arcs[v, u] = f.var()
    counters = []
    for _ in range(n):
        a, b, c, d, e, x, y, z = [f.var() for _ in range(8)]
        f.rows.extend([(a, b), (-c, -e), (-d, -e), (x, y, z)])
        counters.append((a, b, c, d, e, x, y, z))
    for direction in (0, 1):
        for i in range(n):
            group = [v for edge, v in arcs.items() if edge[direction] == i]
            f.rows.append(group)
            f.rows.extend((-x, -y) for x, y in combinations(group, 2))
    # Require the reverse orientation. Each chosen edge must flip
    # the first bit of the vertex label. All cycles here are even.
    f.rows.extend([(-arcs[0, 1],), (counters[0][0],)])
    for a, b, c, d, e, x, y, z in counters:
        f.rows.extend([(b,), (-c,), (-d,), (-e,), (x,), (-y,), (-z,)])
    for (u, v), arc in arcs.items():
        a, b = counters[u][0], counters[v][0]
        f.rows.extend([(-arc, a, b), (-arc, -a, -b)])
    return f


def fault_schedule(rng, n, radius):
    """Unroll a ring with two bursts of alarms and clipped observation windows."""
    f = Formula()
    events = []
    for source in rng.sample(range(n), 2):
        receivers = [source, (source-1) % n, (source+1) % n]
        for event in (2, 3):
            rng.shuffle(receivers)
            events.extend((i, event) for i in receivers)

    def exactly_one(row):
        f.rows.append(row)
        f.rows.extend((-x, -y) for x, y in combinations(row, 2))

    def states():
        result = [[f.var() for _ in range(6)] for _ in range(n)]
        for row in result:
            exactly_one(row)
        return result

    before = states()
    f.rows.extend((row[0],) for row in before)
    steps = []
    for _ in range(2*len(events)+1):
        action = [[f.var() for _ in range(4)] for _ in range(n)]
        steps.append(action)
        arcs = [[] for _ in range(n)]
        for i, (fault, silent, alarm, reset) in enumerate(action):
            arcs[i].extend([(fault, 0, 4), (silent, 5, 3)])
            for event, transitions in [(alarm, [(4, 2), (1, 5)]), (reset, [(2, 0), (3, 0)])]:
                support = []
                for src, dst in transitions:
                    x = f.var()
                    support.append(x)
                    arcs[i].append((x, src, dst))
                    f.rows.append((-x, event))
                f.rows.append([-event] + support)
            for j in [(i-1) % n, (i+1) % n]:
                support = []
                for src, dst in [(0, 1), (5, 1), (2, 2), (3, 3)]:
                    x = f.var()
                    support.append(x)
                    arcs[j].append((x, src, dst))
                    f.rows.append((-x, fault))
                f.rows.append([-fault] + support)
        after = states()
        for i, moves in enumerate(arcs):
            for x, src, dst in moves:
                f.rows.extend([(-x, before[i][src]), (-x, after[i][dst])])
            for s in range(6):
                f.rows.append([before[i][s], -after[i][s]] + [x for x, _, dst in moves if dst == s])
        before = after

    windows = list(enumerate(events))
    rng.shuffle(windows)
    for slot, (component, kind) in windows:
        previous = None
        for j in range(max(0, slot-radius), min(len(events), slot+radius+1)):
            prefix, selector = f.var(), f.var()
            f.rows.extend([(-selector, steps[2*j+1][component][kind]), (-selector, prefix)])
            if previous:
                f.rows.extend([(-previous, prefix), (-previous, -selector), (-prefix, previous, selector)])
            else:
                f.rows.append((-prefix, selector))
            previous = prefix
        f.rows.append((previous,))
    return f


def channels(rng, width, blocks):
    """Linked cliques of domains, each admitting a random permutation."""
    f = Formula()
    groups = []
    for _ in range(blocks):
        group = [[f.var() for _ in range(width)] for _ in range(width)]
        groups.append(group)
        f.rows.extend(group)
        for a, b in combinations(group, 2):
            f.rows.extend((-x, -y) for x, y in zip(a, b))
    planted = {row[i] for group in groups
               for row, i in zip(group, rng.sample(range(width), width))}
    for a, b in zip(groups, groups[1:]):
        for x, y in zip(a, b):
            for v, w in zip(x, y):
                if v not in planted or w not in planted:
                    f.rows.append((-v, -w))
    f.rows.extend([f.rows[-1], (-next(v for v in groups[0][0] if v not in planted),)])
    return f


def monochrome_groups():
    # Each block permits at most two false vertices. The two negative
    # rows require one each. Pure positives drop out of the walk.
    f = Formula()
    for _ in range(32):
        block = [f.var() for _ in range(24)]
        f.rows.extend(combinations(block, 3))
        for start in (0, 6):
            f.rows.append([-x for x in block[start:start + 6]])
    return f


def row_groups():
    # Fixed vertices remove the four-way exclusions. Each block retains
    # two overlapping positive rows and one negative triple.
    f = Formula()
    for _ in range(64):
        block = [f.var() for _ in range(16)]
        f.rows.extend((block[1:], block[:1] + block[2:]))
        f.rows.append(tuple(-x for x in block[:3]))
        f.rows.extend((-x,) for x in block[3:])
        f.rows.extend(combinations([-x for x in block], 4))
    return f


def main():
    solver = os.getenv("WASSAT", str(Path(__file__).resolve().parents[1] / "bin/wassat"))
    rng = random.Random(int(os.getenv("SEED", "1")))
    cases = [("tensor_rank", tensor(rng, shape)) for shape in
             [(2, 2, 2), (2, 3, 4), (3, 4, 2), (4, 4, 4)]]
    cases.extend([("tensor_rank", tensor(rng, (2, 2, 3), zero=True)),
                  ("quasigroup", quasigroup(5)), ("social_golfer", golfers()),
                  ("union_circuit", union_circuit(6)), ("union_circuit", union_circuit(7)),
                  ("triple_cover", latin_square(4)), ("triple_cover", latin_square(9)),
                  ("course_blocks", timetable()),
                  ("split_product", split_product(8, 89 * 113)),
                  ("split_product", split_product(10, 373 * 643)),
                  ("word_sum", word_sum(rng))])
    cases.extend(("fault_schedule", fault_schedule(rng, n, radius))
                 for n, radius in [(3, 0), (4, 1), (6, 3)])
    cases.extend(("layered_triples", layered_triples(n)) for n in (3, 5))
    cases.append(("layered_triples", layered_triples(3, fixed_ring=True)))
    cases.extend(("cycle_frontier", directed_tour(n)) for n in (6, 16))
    cases.extend(("channel_cover", channels(rng, width, blocks))
                 for width, blocks in [(3, 4), (5, 16), (8, 10)])
    cases.append(("brent", brent(23)))
    cases.extend([("monochrome_walk", monochrome_groups()), ("row_split", row_groups())])
    counts = Counter()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "case.cnf"
        for i, (lane, formula) in enumerate(cases):
            for trial in range(4):
                conflict = trial == 3
                if conflict:
                    # Preserve the recognizable circuit and add an inconsistent residual.
                    x, y = formula.var(), formula.var()
                    formula.rows.extend(product((x, -x), (y, -y)))
                # Preserve gate or time-slice numbers while permuting
                # every clause and its literals independently.
                ordered = lane in ("split_product", "word_sum", "fault_schedule", "cycle_frontier")
                keep_rows = lane in ("layered_triples", "cycle_frontier")
                unsigned = lane in ("course_blocks", "channel_cover", "monochrome_walk", "row_split")
                formula.write(path, rng, signed=not (unsigned or ordered or keep_rows),
                              ordered=ordered, keep_rows=keep_rows)
                env = dict(os.environ, WASSAT_CHANNEL_MS="2000") if lane == "channel_cover" else None
                if lane == "cycle_frontier":
                    env = dict(os.environ, WASSAT_LONG_SEARCH="1")
                run = subprocess.run([solver, path, "--fast"], env=env, capture_output=True, text=True, timeout=10)
                status, model, error = competition_output(run.stdout)
                actual = lane_of(run.stdout)
                expected = ("unsat", 20) if conflict else ("sat", 10)
                if error or (status, run.returncode) != expected or (not conflict and lane != actual):
                    raise SystemExit(f"case {i}/{trial} expected {lane} {expected}, got {actual} "
                                     f"{status} exit {run.returncode} {error}")
                if not conflict and not model_satisfies(path, model):
                    raise SystemExit(f"case {i}/{trial} invalid model")
                counts["unsat" if conflict else lane] += 1
    print(f"{sum(counts.values())} generated proposals passed, {dict(counts)}")


if __name__ == "__main__":
    main()
