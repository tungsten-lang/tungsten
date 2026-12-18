"""Infer candidate arithmetic from one DIMACS circuit.

Probes nominate coefficients, a variable order and bounds. No value
inferred here becomes an assumption in the final implication checks.
"""

import subprocess
from functools import lru_cache
from pathlib import Path

from compare import Graph, operands, require


def layout(n, r, base):
    data = {}

    def add(name, w):
        nonlocal base
        data[name] = (base, w)
        base += w

    for row in range(r):
        for j in range(n):
            for a, w in [(1, 8), (4, 24), (5, 29), (6, 29)]:
                add(f"fp.i{(row * 17 + 4) * n + 1 + j * 13 + a}", w)
    for i in range(n, 0, -1):
        add("fp.f" + str(i), 32)
    for row in range(r):
        for j in range(n):
            for a, w in enumerate([10, 48, 48, 1]):
                add(f"fp.i{row * 17 * n + 1 + j * 4 + a}", w)
        for j in range(n):
            for a, w in (
                [(0, 8), (2, 24), (3, 24), (7, 1), (8, 9)]
                if j == 0
                else [(8, 9), (0, 8)]
            ) + [(9, 29), (10, 29), (11, 1)]:
                add(f"fp.i{(row * 17 + 4) * n + 1 + j * 13 + a}", w)
    for row in reversed(range(r)):
        for j in range(1, n):
            add(f"fp.i{(row * 17 + 4) * n + 1 + j * 13 + 7}", 1)
        for j in reversed(range(1, n)):
            for a in (2, 3):
                add(f"fp.i{(row * 17 + 4) * n + 1 + j * 13 + a}", 24)
    return data


class Recovery:
    def __init__(self):
        self.g = Graph("input.dag")
        self.labels = list(map(int, Path("labels").read_text().split()))
        self.start = min(self.labels)
        size = len(self.labels)
        require(sorted(self.labels) == list(range(self.start, self.start + size)))
        require(self.g.primary == set(range(2, size + 2)))
        # Per input: one 32-bit value, then 107 product bits and
        # 215 alignment, sum and rounding bits in every row.
        (self.n,) = [
            i for i in range(1, 8) if size > 32 * i and (size - 32 * i) % (322 * i) == 0
        ]
        self.r = (size - 32 * self.n) // (322 * self.n)
        self.ports = layout(self.n, self.r, 0)
        self.order = [i - self.start for i in self.labels]
        self.ids = {v: i for i, v in enumerate(self.order, 2)}
        self.sup = [0, 0]
        for i in range(2, len(self.g.terms)):
            if i in self.g.primary:
                v = 1 << self.order[i - 2]
            else:
                v = 0
                for a in operands(self.g.terms[i]):
                    v |= self.sup[abs(a)]
            self.sup.append(v)
        self.input_start = self.ports[f"fp.f{self.n}"][0]
        print("Candidate inputs", self.n, "rows", self.r, flush=True)

    def field(self, i, v):
        start, width = self.ports[f"fp.i{i}"]
        return (v % (1 << width)) << start

    def get(self, model, i):
        start, width = self.ports[f"fp.i{i}"]
        return sum(int(model[self.ids[start + j]]) << j for j in range(width))

    def sample(self, solver, scaled):
        # Ignore adders and comparisons. Ask Wassat to complete the
        # product cones for one vector of positive powers of two.
        start = self.input_start
        mask = ((1 << (32 * self.n)) - 1) << start
        for row in range(self.r):
            for j in range(4 * self.n):
                mask |= self.field(1 + 17 * self.n * row + j, -1)
        pins = [x for x in self.g.left if self.sup[abs(x)] & mask == self.sup[abs(x)]]
        cnf = Path("sample.cnf")
        self.g.last = len(self.g.terms) - 1
        count = 0
        with cnf.open("w") as f:
            f.write(" " * 56 + "\n")
            for i in range(2, len(self.g.terms)):
                if self.sup[i] & mask != self.sup[i]:
                    continue
                for c in self.g.clauses(i):
                    print(*c, 0, file=f)
                    count += 1
            for x in pins:
                print(x, 0, file=f)
                count += 1
            for column in range(self.n):
                value = (127 - column * scaled) << 23
                for j in range(32):
                    v = self.ids[start + column * 32 + j]
                    print(v if value >> j & 1 else -v, 0, file=f)
                    count += 1
            f.seek(0)
            f.write(f"p cnf {self.g.last} {count}")
        r = subprocess.run(
            [solver, cnf, "--fast", "--sequential"],
            capture_output=True,
            timeout=120,
            text=True,
            check=False,
        )
        require(r.returncode == 10, r.stdout[:160])
        print("Product probe", scaled, len(pins), count, flush=True)
        return {
            abs(v): v > 0
            for l in r.stdout.splitlines()
            if l.startswith("v ")
            for v in map(int, l.split()[1:])
            if v
        }

    def evaluator(self):
        @lru_cache(None)
        def val(x, z):
            if x < 0:
                return 1 - val(-x, z)
            if x in self.g.primary:
                return z >> self.order[x - 2] & 1
            p = self.g.terms[x]
            args = [val(t, z & self.sup[abs(t)]) for t in operands(p)]
            if p[0] == 1:
                return int(all(args))
            if p[0] == 2:
                return sum(args) % 2
            return p[1] >> sum(v << j for j, v in enumerate(args)) & 1

        return val

    def polarity(self, r, j):
        u = 17 * self.n * r
        i = u + 4 * self.n + 8 + 13 * j
        pivot = self.field(i, 1)
        # Force a nonzero magnitude with zero previous accumulator. The
        # first guard that observes the pivot picks the product sign.
        product = u + 1 + 4 * (self.n - 1 - j)
        z = self.field(product + 2, 1 << 47)
        for k in range(self.n):
            z |= 0x3F800000 << (self.input_start + 32 * k)
        val = self.evaluator()
        try:
            for x in sorted(
                (x for x in self.g.left if self.sup[abs(x)] & pivot),
                key=lambda x: self.sup[abs(x)].bit_count(),
            ):
                a = val(x, z)
                b = val(x, z | pivot)
                if a != b:
                    return b
            raise ValueError("no sign guard")
        finally:
            val.cache_clear()

    def threshold(self, r):
        # Vary the final normalized sum and find the adjacent binary32
        # words where a comparison changes polarity.
        top = 17 * self.n * (r + 1)
        m = self.field(top - 2, 1)
        e = self.field(top - 4, 1)
        targets = [
            x
            for x in self.g.left
            if self.sup[abs(x)] & m
            and self.sup[abs(x)] & e
            and self.sup[abs(x)].bit_count() > 100
        ]
        val = self.evaluator()

        def at(y):
            z = (
                self.field(top - 2, ((y & 0x7FFFFF) | 0x800000) << 5)
                | self.field(top - 4, ((y >> 23) & 255) - 127)
                | self.field(top - 5, y >> 31)
            )
            return [val(x, z) for x in targets]

        answers = []
        for sign in [0, 1]:
            lo = (sign << 31) | 0x00800000
            hi = (sign << 31) | 0x40000000
            for j, (a, b) in enumerate(zip(at(lo), at(hi))):
                if a == b:
                    continue
                left, right = lo, hi
                while right - left > 1:
                    mid = (left + right) // 2
                    if at(mid)[j] == a:
                        left = mid
                    else:
                        right = mid
                answers.append((left if a else right, bool(sign ^ a)))
        val.cache_clear()
        (rhs,) = answers
        return rhs

    def recover(self, solver):
        unit = self.sample(solver, 0)
        scaled = self.sample(solver, 1)
        for r in range(self.r):
            params = []
            for j in range(self.n):
                i = 17 * self.n * r + 4 * j + 1
                y = self.get(unit, i + 2)
                require(y % (1 << 24) == 0)
                k = self.get(unit, i)
                col = (k - self.get(scaled, i)) % 1024
                params.append(
                    (col, y >> 24, k - 1023, self.polarity(r, self.n - 1 - j))
                )
            require(sorted(x[0] for x in params) == list(range(self.n)))
            yield params, self.threshold(r)


def pair(ports, log):
    # Bind output primary indices to the corresponding positions in
    # the proposed original layout. The miter checks this permutation.
    mapping = {}
    for line in log.splitlines():
        if not line.startswith("PIN "):
            continue
        _, name, length, *indices = line.split()
        offset, width = ports[name]
        require(int(length) == len(indices) == width)
        for i, v in enumerate(indices):
            require(int(v) > 0 and int(v) not in mapping)
            mapping[int(v)] = offset + i
    values = [mapping[k] for k in sorted(mapping)]
    require(sorted(values) == list(range(sum(w for a, w in ports.values()))))
    Path("order").write_text("".join(f"{x}\n" for x in values))
