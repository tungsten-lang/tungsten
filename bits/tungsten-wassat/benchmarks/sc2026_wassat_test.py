"""Exercise Wassat's standalone proof modes and their independent checkers."""

from itertools import combinations, permutations, product
import json
import os
from pathlib import Path
import random
import shutil
import subprocess
import sys
import tempfile
import unittest

import assertion_split_test
import comparison_split_test
import guard_closure_test
import sc2026_certified as timed
from check_output import parse_cnf

SOLVER = os.environ.get("WASSAT_BIN")
TOOLS = os.environ.get("WASSAT_TOOLS")
CORPUS = os.environ.get("SC2026_MAIN")
EVIDENCE = os.environ.get("SC2026_EVIDENCE")
DRAT = shutil.which("drat-trim")


def dimacs(rows):
    n = max(abs(x) for row in rows for x in row)
    return f"p cnf {n} {len(rows)}\n" + "".join(" ".join(map(str, r))+" 0\n" for r in rows)


def parity(xs, bit):
    return [[-x if v else x for x, v in zip(xs, bits)]
            for bits in product(range(2), repeat=len(xs)) if sum(bits) % 2 != bit]


def tensor_minor(rank):
    rows = []
    for i, j, k in product(range(2), range(2), range(4)):
        z = 25 + 3*(8*i+4*j+k)
        for t in range(3):
            a, b, c = 1+3*i+t, 7+3*j+t, 13+3*k+t
            rows.extend([[-z-t, a], [-z-t, b], [-z-t, c], [z+t, -a, -b, -c]])
        rows.extend(parity([z, z+1, z+2], k < rank and k == 2*i+j))
    return rows


def inverse_miter():
    # AB = I and at least one entry of BA differs from I.
    a, b = list(range(1, 10)), list(range(10, 19))
    rows, errors, gates = [], [], {}
    wire = 18
    for left, right in ((a, b), (b, a)):
        for i, j in product(range(3), repeat=2):
            terms = []
            for k in range(3):
                x, y = sorted([left[3*i+k], right[3*k+j]])
                if (x, y) not in gates:
                    wire += 1
                    gates[x, y] = wire
                    rows.extend([[-wire, x], [-wire, y], [wire, -x, -y]])
                terms.append(gates[x, y])
            wire += 1
            rows.extend(parity([*terms[:2], wire], 0))
            if left is a:
                rows.extend(parity([wire, terms[2]], i == j))
            else:
                wire += 1
                rows.extend(parity([wire-1, terms[2], wire], 0))
                errors.append(-wire if i == j else wire)
    rows.append(errors)
    random.Random(23).shuffle(rows)
    return rows


def circle(n, gap, edges, *, columns=True, cover=True, windows=False):
    # Row domains are split across two disjunctions. Column exclusions
    # use a separate address bit for each bit of the row number.
    cells = [[u*n+j+1 for j in range(n)] for u in range(n)]
    rows = list(zip(*cells))
    wire = n*n
    for xs in cells:
        rows.extend((-x, -y) for x, y in combinations(xs, 2))
        if cover:
            rows.extend([(-wire-1, *xs[:n//2]), (-wire-2, *xs[n//2:]), (wire+1, wire+2)])
            wire += 2
    if columns:
        for col in zip(*cells):
            for bit in range((n-1).bit_length()):
                wire += 2
                rows.extend((-x, wire-((i >> bit) & 1)) for i, x in enumerate(col))
                rows.append((-wire, 1-wire))
    if windows:
        flags = [[wire+u*n+j+1 for j in range(n)] for u in range(n)]
        for u, j, h in product(range(n), range(n), range(gap)):
            rows.append((-cells[u][(j+h) % n], flags[u][j]))
        for u, v in edges:
            rows.extend((-x, -y) for x, y in zip(flags[u], flags[v]))
        return rows
    for u, v in edges:
        for i, j in product(range(n), repeat=2):
            if min((i-j) % n, (j-i) % n) < gap:
                rows.append((-cells[u][i], -cells[v][j]))
    return rows


def treewidth(n, edges, bound):
    vertices = range(n)
    pairs = list(combinations(vertices, 2))
    order = {pair: 2+i for i, pair in enumerate(pairs)}

    def before(i, j):
        return order[i, j] if i < j else -order[j, i]

    def arc(i, j):
        return 2+len(pairs)+i*n+j

    rows = [(-before(i, j), -before(j, k), before(i, k))
            for i, j, k in permutations(vertices, 3)]
    rows.extend((arc(i, j), arc(j, i)) for i, j in edges)
    rows.extend((-arc(k, i), -arc(k, j), arc(i, j), arc(j, i))
                for i, j, k in permutations(vertices, 3))
    rows.extend((-before(i, j), -arc(j, i)) for i, j in permutations(vertices, 2))
    rows.extend((-arc(i, i),) if i == j else (-arc(j, i), -arc(i, j))
                for i, j in product(vertices, repeat=2))
    stride = bound+1
    base = arc(n-1, n-1)+1
    for v in vertices:
        xs = [arc(v, j) for j in vertices]
        random.Random(v).shuffle(xs)
        rows.extend((-xs[i], base+i*stride) for i in range(n-1))
        rows.extend((-base-j,) for j in range(1, stride))
        for i in range(1, n-1):
            p = base+(i-1)*stride
            rows.extend((-p-j, p+stride+j) for j in range(stride))
        for i in range(1, n-1):
            p = base+(i-1)*stride
            rows.extend((-xs[i], 1-p-j, p+stride+j) for j in range(1, stride))
        for limit in (stride, bound):
            rows.extend((-xs[i], 1-base-(i-1)*stride-limit) for i in range(1, n))
        base += (n-1)*stride
    return rows


def latin_cycles():
    # Both shifts of 4*(row+column) modulo seven are Latin squares
    # whose row and column permutations cube to the identity.
    def wire(i, j, d):
        return 49*i+7*j+d+1

    def value(i, j, shift):
        return wire(i, j, (4*(i+j)+shift) % 7)

    rows = []
    for i, j in product(range(7), repeat=2):
        cell = [wire(i, j, d) for d in range(7) if i != j or j != d]
        rows.append(cell)
        rows.extend((-a, -b) for a, b in combinations(cell, 2))
        rows.append((value(i, j, 1), value(i, j, 2)))
    for line in range(14):
        cells = [(line, j) if line < 7 else (j, line-7) for j in range(7)]
        for d in range(7):
            rows.append([wire(i, j, d) for i, j in cells if i != j or j != d])
        for i, j in cells:
            rows.extend([(344+line, value(i, j, 1)), (-344-line, value(i, j, 2))])
    # Exclude both choices in the first column. Removing the last
    # clause leaves the second shift as an explicit solution.
    for shift in (1, 2):
        rows.append((-value(0, 0, shift), -value(1, 0, shift)))
    return rows


def byte_mismatch(changed):
    rows = []

    def conjunction(z, xs):
        rows.extend((-z, x) for x in xs)
        rows.append([-x for x in xs]+[z])

    def bits(start, value):
        return [(start+i)*(1 if value >> i & 1 else -1) for i in range(3)]

    z = 10
    for start in (4, 7):
        for x in range(8):
            y = (3*x+1) % 8
            if changed and start == 7 and x == 5:
                y ^= 1
            conjunction(z, bits(1, x))
            conjunction(z+1, bits(start, y))
            conjunction(z+2, [z, -z-1])
            rows.append((-z-2,))
            z += 3
    for i in range(3):
        a, b, c = 4+i, 7+i, z+i
        rows.extend([(a, b, -c), (-a, -b, -c), (a, -b, c), (-a, b, c)])
    return dimacs(rows+[(z, z+1, z+2)])


def reach_words(final, *, shared=False):
    # Three permutation slots followed by four control bytes and a free word.
    rows, last = [[1]], 81
    slots = (2, 14, 26)
    free = 70

    def both(x, y):
        nonlocal last
        last += 1
        rows.extend([[-last, x], [-last, y], [last, -x, -y]])
        return last

    def equals(start, value):
        xs = [(start+i) * (1 if value & (2048 >> i) else -1) for i in range(12)]
        z = xs[0]
        for x in xs[1:]:
            z = both(z, x)
        return z

    for value in range(3):
        a, b, c = (equals(s, value) for s in slots)
        rows.append([-both(-a, both(-b, -c))])
    for high in range(38, 70, 4):
        rows.append([-both(high, high+1)])
    start = both(-free, -free-1)
    a, b = (equals(slots[0], j) for j in range(2))
    c, d = (equals(slots[1], j) for j in range(2))
    end = equals(slots[2], final)
    first, second = 46, 54
    if shared:
        # Reuse an XOR in different stages, with a different parent.
        last += 1
        shared_bit = last
        rows.extend(parity([46, 48, shared_bit], 0))
        first = both(shared_bit, 50)
        second = both(shared_bit, 49)
    for control, left, right in ((38, start, start), (first, a, both(b, start)),
                                 (second, both(c, b), both(both(d, start), a)), (62, end, end)):
        disabled = both(-both(left, control), -both(right, -control))
        if control == second:
            # Leave an alternative that doesn't test the shared signal.
            disabled = both(disabled, -both(c, 51 if shared else 55))
        rows.append([-disabled])
    return rows


def design(rounds):
    # Only equal words imply a meeting. No converse is assumed.
    n = rounds**2
    rows, flags, last = [], {}, 3*n*rounds

    def mismatch(r, p, code):
        return [(1+3*(r*n+p)+b) * (-1 if (code >> b) & 1 else 1) for b in range(3)]

    for r, p in product(range(rounds), range(n)):
        for c in range(rounds, 8):
            rows.append(mismatch(r, p, c))
        for t in range(p+1, n+1):
            s, u = (r, t) if t < n else (r+1, p)
            if s == rounds:
                continue
            last += 1
            flags[r, p, t] = last
            for c in range(8):
                rows.append(mismatch(r, p, c)+mismatch(s, u, c)+[last])
    for p, t in combinations(range(n), 2):
        es = [flags[r, p, t] for r in range(rounds)]
        rows.extend([[-a, -b] for a, b in combinations(es, 2)])
        if p//rounds == t//rounds:
            rows.extend([[-x] for x in es])
    return [[(last+1-abs(x)) * (-1 if (x < 0) ^ (x % 3 == 0) else 1)
             for x in reversed(row)] for row in rows]


def six_days(required):
    # Interleave penalties across three preference sums so the proof
    # has to change their order. Each score uses a complete truth table.
    domains = ([(1+4*i, 4) for i in range(6)] + [(25+2*i, 2) for i in range(6)]
               + [(37+24*i, 24) for i in range(3)] + [(118, 7), (125, 7), (132, 8)])
    rows = [(-x, x+1) for start, size in domains for x in range(start, start+size-1)]
    for i in range(6):
        w = 26+2*i
        rows.append((w, 1+4*i))
        if i < 5:
            rows.extend([(4+4*i, 8+4*i), (-109-i, -w, -w-2)])
        if i < 4:
            rows.extend([(-114-i, -w, w+2, -w-4), (-w, -w-2, -w-4)])
    hours = [0, 8, 9, 10, 12]
    for i in range(3):
        for a, b in product(range(5), repeat=2):
            total = hours[a]+hours[b]
            x, y, z = 1+8*i, 5+8*i, 37+24*i
            if total < 24:
                rows.append([-t-r for t, r in [(x, a), (y, b)] if r < 4]+[z+total])
            if total:
                rows.append([t+r-1 for t, r in [(x, a), (y, b)] if r]+[-z-total+1])
    for group, minimum in [(domains[12:15], required), (domains[15:], 16)]:
        for ranks in product(*(range(n+1) for _, n in group)):
            if sum(ranks) == minimum-1:
                rows.append([-s-r for (s, n), r in zip(group, ranks) if r < n])
    for i, (start, size) in enumerate(domains[15:]):
        for values in product((0, 1), repeat=3):
            flags = [109+i+3*j for j in range(3)]
            total = sum(v*(2 if x < 114 else 3) for v, x in zip(values, flags))
            row = [-x if v else x for v, x in zip(values, flags)]
            if total < size:
                rows.append(row+[start+total])
            if total:
                rows.append(row+[-start-total+1])
    return dimacs(rows)


class NativeProofTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.cnf, self.proof = root / "input.cnf", root / "proof"

    def certify(self, kind, data, unsat):
        self.cnf.write_text(data)
        self.proof.write_text("stale")
        result = subprocess.run([SOLVER, "certify", self.cnf, "--"+kind, self.proof],
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 20 if unsat else 0, result.stdout+result.stderr)
        self.assertIn("s UNSATISFIABLE" if unsat else "s UNKNOWN", result.stdout.splitlines())
        self.assertEqual(self.proof.exists(), unsat)
        if unsat:
            self.assertNotEqual(self.proof.read_bytes(), b"stale")

    def replay(self, kind, good=True, *, prefix=False):
        if kind in timed.NATIVE_PY:
            cmd = [sys.executable, "-B", timed.HERE.parent / f"competition/check_{kind}.py"]
        else:
            cmd = [Path(TOOLS) / ("check_"+kind)]
        opts = ["--prefix"] if prefix else []
        result = subprocess.run([*cmd, self.cnf, self.proof, *opts], capture_output=True, text=True, timeout=300)
        if good:
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("s VERIFIED UNSAT", result.stdout)
        else:
            self.assertGreater(result.returncode, 0, result.stdout+result.stderr)
            self.assertNotIn("s VERIFIED", result.stdout)
        return result

    @unittest.skipUnless(SOLVER and DRAT, "requires WASSAT_BIN and drat-trim")
    def test_structural_drat_on_original_clauses(self):
        for kind, unsat, sat in [("byte-drat", byte_mismatch(False), byte_mismatch(True)),
                                 ("roster-drat", six_days(45), six_days(44))]:
            with self.subTest(kind=kind):
                self.certify(kind, unsat, True)
                timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)
                self.certify(kind, sat, False)

    @unittest.skipUnless(TOOLS, "requires WASSAT_TOOLS")
    def test_prefix_checker_unwinds_sibling_implications(self):
        rows = list(product((1, -1), (2, -2), (3, -3)))
        self.cnf.write_text(dimacs(rows))
        proof = "1 2 0\n1 0\n2 0\n0\n"
        self.proof.write_text(proof)
        self.replay("extensions", prefix=True)
        for bad in (proof.replace("1 0\n", ""), "1 2 0\n0\n", "4 0\n"+proof, "0\n"):
            self.proof.write_text(bad)
            self.replay("extensions", False, prefix=True)
        self.cnf.write_text(dimacs(rows[:-1]))
        self.proof.write_text(proof)
        self.replay("extensions", False, prefix=True)
        self.proof.write_text("4 -1 0\n-4 1 0\nc wassat prefix\n"+proof)
        self.replay("extensions", False)
        self.cnf.write_text(dimacs(rows))
        self.replay("extensions")
        # A refutation depending on the bridge 4 <=> 1 is valid in
        # the full database, but cannot use it after the projection.
        bridge = "4 -1 0\n-4 1 0\n"
        mixed = "4 2 0\n4 0\n2 0\n0\n"
        self.proof.write_text(bridge+mixed)
        self.replay("extensions")
        self.proof.write_text(bridge+"c wassat prefix\n"+mixed)
        self.replay("extensions", False)

    def check_drat(self, kind, rows):
        self.certify(kind, dimacs(rows), True)
        for line in self.proof.read_text().splitlines():
            if line.startswith("c"):
                continue
            *clause, end = map(int, line.split())
            self.assertEqual(end, 0)
            self.assertEqual(len(clause), len(set(map(abs, clause))), line)
        self.replay("extensions")
        if DRAT:
            timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_word_closure(self):
        for shared in (False, True):
            self.check_drat("reach-drat", reach_words(0, shared=shared))
            self.certify("reach-drat", dimacs(reach_words(2, shared=shared)), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_design_projection(self):
        rows = design(6)
        self.certify("design-drat", dimacs(rows), True)
        self.replay("extensions")
        rows.pop(next(i for i, row in enumerate(rows) if len(row) == 7))
        self.certify("design-drat", dimacs(rows), False)
        self.certify("design-drat", dimacs(design(3)), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_rank_proofs(self):
        for rows in (tensor_minor(4), inverse_miter()):
            self.check_drat("rank-drat", rows)
        self.certify("rank-drat", dimacs([row for row in inverse_miter() if len(row) != 9]), False)
        self.certify("rank-drat", dimacs(tensor_minor(4)[:-1]), False)
        self.certify("rank-drat", dimacs(tensor_minor(3)), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_circular_proofs_need_their_own_domains(self):
        for n, gap, edges in [(10, 3, list(combinations(range(4), 2))),
                              (12, 5, [(i, 6) for i in range(6)])]:
            self.check_drat("cyclic-drat", circle(n, gap, edges))
            self.certify("cyclic-drat", dimacs(circle(n, gap, edges, cover=False)), False)
        self.certify("cyclic-drat", dimacs(circle(n, gap, edges, columns=False)), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_circular_windows(self):
        edges = list(combinations(range(3), 2)) + list(product(range(3), range(3, 16)))
        rows = circle(16, 4, edges, windows=True)
        self.check_drat("cyclic-drat", rows)
        self.certify("cyclic-drat", dimacs(rows[:-1]), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_bin_collisions(self):
        # Five items need two bins, neither of which can hold a triple.
        rows = [(i, i+5) for i in range(1, 6)]
        for group in list(zip(*rows)):
            rows.extend((-x, -y, -z) for x, y, z in combinations(group, 3))
        self.check_drat("bin-drat", rows)
        self.certify("bin-drat", dimacs(rows[:-1]), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_even_cut(self):
        # A chain of truncated comparators permits just one selection.
        rows = []
        x = 1
        for y in range(2, 8):
            z = y+7
            rows.extend([(-x, -y), (-z, x, y), (z, -x), (z, -y)])
            x = z
        rows.extend([(-x, -8), (1, 2, 3, 4), (5, 6, 7, 8)])
        self.check_drat("even-drat", rows)
        self.certify("even-drat", dimacs(rows[:-1]), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_treewidth_paths_and_counters(self):
        # Subdivide each edge of K4. Breaking just one of those paths
        # reduces treewidth to two. The counters have different orders.
        edges = []
        for v, (x, y) in enumerate(combinations(range(4), 2), 4):
            edges.extend([(x, v), (v, y)])
        rows = treewidth(10, edges, 2)
        self.check_drat("treewidth-drat", rows)
        self.certify("treewidth-drat", dimacs(treewidth(10, edges[:-1], 2)), False)
        self.certify("treewidth-drat", dimacs(rows[:-1]), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_guard_proofs_match_exhaustive_evaluation(self):
        rng = random.Random(1)
        cases = set()
        for i in range(24):
            data, status = guard_closure_test.circuit(rng, i)
            self.certify("guard-drat", data, status == "unsat")
            if status == "unsat":
                self.replay("extensions")
                if DRAT:
                    timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)
            cases.add(status)
        self.assertEqual(cases, {"sat", "unsat"})

    @unittest.skipUnless(TOOLS, "requires WASSAT_TOOLS")
    def test_checker_drops_assumptions_when_a_prefix_changes(self):
        self.cnf.write_text(dimacs([(1, 2, 3), (1, 2, -3)]))
        # Under -1,-2, any addition succeeds. The next clause and
        # the empty clause must fail once the second guard changes.
        self.proof.write_text("1 2 3 0\n"*1100 + "1 -2 0\n0\n")
        result = self.replay("extensions", False)
        self.assertIn("step 1101:", result.stderr)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_direct_proofs_and_missing_premises(self):
        # Each row must consume one of two resources. Two physical
        # choices can name the same resource in each row.
        resources = [[4*i+j for j in range(1, 5)] for i in range(3)]
        resources += [[-x, -y] for a, b in combinations(resources, 2)
                      for x, y in product(a, b) if (x-1)%4//2 == (y-1)%4//2]
        # Each variable occurs three times in four exact-one triples.
        triples = list(combinations(range(1, 5), 3))
        triples += list(combinations(range(-4, 0), 2))
        cover = [[1, 2], [2, 3], [1, 3], [-1, 4], [-2, 5], [-4, 5], [-2, -4], [-3, -5]]
        triangle = [[1, 2], [-1, -2], [2, 3], [-2, -3], [1, 3], [-1, -3]]
        pairs = []
        for x, y in triangle:
            if x > 0:
                pairs.append([2*x-1, 2*x, 2*y-1, 2*y])
            else:
                pairs += list(product((2*x, 2*x+1), (2*y, 2*y+1)))
        branch = list(product((1, -1), (2, -2), (3, -3)))
        quotient = [[a, a*s*2, b*3, b*t*4] for s, t in product((1, -1), repeat=2)
                    for a, b in product((1, -1), repeat=2)]
        # Each word can be 01, 10 or 11. Forbid all pairs of values.
        values = [(1, -2), (-1, 2), (-1, -2)]
        tuples = [(1, 2), (3, 4)] + [(a, b, c*3, d*2) for (a, b), (c, d) in product(values, repeat=2)]
        for kind, rows in (("resource", resources), ("residue", triples), ("residue", triangle),
                           ("cover", cover), ("paired", pairs), ("branch", branch),
                           ("quotient", quotient), ("tuple", tuples)):
            with self.subTest(kind=kind):
                self.certify(kind+"-drat", dimacs(rows), True)
                self.replay("extensions", prefix=kind == "branch")
                if DRAT:
                    timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)
                self.certify(kind+"-drat", dimacs(rows[:-1]), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_rectangle_capacity(self):
        # Two colors on seven parallel lines of length four require
        # fourteen matches but only twelve distinct pairs exist.
        cells = [[2*i+1, 2*i+2] for i in range(28)]
        rows = cells + [[-cells[7*i+j][k] for i, j in product(pair, lines)]
                        for pair in combinations(range(4), 2) for lines in combinations(range(7), 2)
                        for k in range(2)]
        self.certify("rectangle-drat", dimacs(rows), True)
        self.replay("extensions")
        self.certify("rectangle-drat", dimacs(rows[:-1]), False)

    @unittest.skipUnless(SOLVER, "requires WASSAT_BIN")
    def test_grid_count_requires_every_rectangle(self):
        # Preserve the full header and the cell constraints. Duplicating
        # a forbidden rectangle leaves one column pair unaccounted for.
        n = 19
        cells = [tuple(range(i, i+4)) for i in range(1, 4*n*n+1, 4)]
        rows = cells + [(-a, -b) for cell in cells for a, b in combinations(cell, 2)]
        pairs = list(combinations(range(n), 2))
        rows.extend(tuple(-cells[n*i+j][k] for i, j in product(r, c))
                    for r, c, k in product(pairs, pairs, range(4)))
        rows[-1] = rows[-2]
        self.certify("rectangle-drat", dimacs(rows), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_counter_transfers(self):
        # Three courses require two events each. The first two fit,
        # but a third cannot fit in the two slots and two columns.
        courses = []
        for i in range(3):
            a, b, x, y, z = (12*i+j for j in (1, 2, 3, 4, 5))
            courses += [[a, b], [-z, x], [-z-1], [-z-3, z], [-z-2, z, y],
                        [-z-3, z+1, y], [z+3]]
            for j, (q, slot) in enumerate(product((a, b), (x, y))):
                courses.append([-q, -slot, z+4+j])
                courses.extend([[-z-4-j, -9-12*h-j] for h in range(i)])
        # Four one-hot rows cannot be rotations of a common column
        # when the number of columns is three.
        rotations = []
        for i in range(4):
            row = [3*i+j+1 for j in range(3)]
            rotations.append(row)
            rotations.extend([[-a, -b] for a, b in combinations(row, 2)])
        for col in (1, 2):
            selectors = [4*(3+col)+i+1 for i in range(4)]
            for d, q in enumerate(selectors):
                for i in range(4):
                    a, b = 1+3*i, 1+3*((i+d)%4)+col
                    rotations += [[-q, a, -b], [-q, -a, b]]
            rotations.append(selectors)
        for kind, rows, missing in (("timetable", courses, [32]), ("rotation", rotations, selectors)):
            with self.subTest(kind=kind):
                self.certify(kind+"-drat", dimacs(rows), True)
                self.replay("extensions")
                self.certify(kind+"-drat", dimacs([r for r in rows if r != missing]), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_rank_deficient_syndrome(self):
        # Ten observations of the same bit pair. At most one of their
        # error flags may be set. Two flipped observations are too many.
        counter = []
        previous = -6
        for x in range(7, 15):
            z = x+9
            counter += [[-x, -z], [previous, -z], [x, -previous, z]]
            previous = z
        counter += [[-7, -6, -24], [7, 24], [6, 24]]
        for x in range(8, 16):
            z, lower = x+17, x+8
            counter += [[z-1, -z], [-x, lower, -z], [-lower, 1-z, z], [x, 1-z, z]]
        counter.append([32])
        for flips in (2, 1):
            rows = [[a, 2*b, x*c] for x in range(6, 16) for a, b, c in product((1, -1), repeat=3)
                    if (a*b*c < 0) != (x < 6+flips)]
            self.certify("syndrome-drat", dimacs(rows+counter), flips == 2)
            if flips == 2:
                self.replay("extensions")

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_alternating_grid_paths(self):
        # Connect opposite corners of a 3x3 grid, one color per path.
        incident = [[[], []] for _ in range(9)]
        terminals = ({0, 8}, {2, 6})
        wire = 0
        for u, v in combinations(range(9), 2):
            if abs(u//3-v//3)+abs(u%3-v%3) != 1:
                continue
            for color in (0, 1):
                if not {u, v} & terminals[1-color]:
                    wire += 1
                    incident[u][color].append(wire)
                    incident[v][color].append(wire)
        rows, exclusions = [], []
        for v, pair in enumerate(incident):
            for color, scope in enumerate(pair):
                for signs in product((1, -1), repeat=len(scope)):
                    if signs.count(-1)%2 != (v in terminals[color]):
                        rows.append([s*x for s, x in zip(signs, scope)])
            exclusions.extend([[-x, -y] for x, y in product(*pair)])
        self.certify("crossing-drat", dimacs(rows+exclusions), True)
        self.replay("extensions")
        self.certify("crossing-drat", dimacs(rows), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_threshold_miter(self):
        # Two independent copies of three words must agree at every bit.
        rows = []
        for x in range(1, 10):
            for y in (x+9, x+18):
                rows += [[x, -y], [-x, y]]
        for x in range(10, 19):
            y, z = x+9, x+18
            rows += [[x, y, -z], [-x, -y, -z], [x, -y, z], [-x, y, z]]
        for i, z in enumerate(range(37, 41)):
            bits = [28+3*i+j for j in range(3)]
            rows.append(bits+[-z])
            rows.extend([[-x, z] for x in bits])
        self.certify("order-drat", dimacs(rows+[[40]]), True)
        self.replay("extensions")
        self.certify("order-drat", dimacs(rows+[[-40]]), False)

    @unittest.skipUnless(TOOLS, "requires WASSAT_TOOLS")
    def test_extension_checker(self):
        self.cnf.write_text(dimacs([(1, 2), (1, -2), (-1, 2), (-1, -2)]))
        proof = "3 -1 -2 0\n-3 1 0\n-3 2 0\n1 0\n0\n"
        self.proof.write_text(proof)
        self.replay("extensions")
        for broken in (proof.removesuffix("0\n"), proof+"1 0\n", proof[:-2]+"1\n",
                       "d 1 0\n"+proof, "0\n", "1 0 0\n"):
            with self.subTest(proof=broken):
                self.proof.write_text(broken)
                self.replay("extensions", False)
        # This formula is satisfiable. Missing the complementary occurrence
        # of an extension would let a checker accept a false refutation.
        self.cnf.write_text(dimacs([(1,)]))
        for broken in ("2 -1 0\n-2 0\n0\n", "-2 -1 0\n2 0\n0\n",
                       "2 0\n3 0\n-2 0\n0\n", "-1 0\n0\n",
                       "-1 2 0\n-2 0\n0\n", "2 2 0\n-2 0\n0\n",
                       "2 -2 0\n0\n", "1 0\n", "0\n"):
            with self.subTest(proof=broken):
                self.proof.write_text(broken)
                self.replay("extensions", False)
        # Under 1 the database has a conflict. A block of RUP clauses
        # guarded by -1 cannot make that conflict unconditional.
        self.cnf.write_text(dimacs([(-1, 2), (-1, -2)]))
        self.proof.write_text("-1 2 0\n"*2050+"1 0\n0\n")
        self.replay("extensions", False)
        # Keep a three-literal clause after removing the guard and run
        # several watch-list sweeps. The guard alone is still unproved.
        self.cnf.write_text(dimacs([(1, 2, 3, 4)]))
        self.proof.write_text("1 2 3 4 0\n"*20000+"1 0\n0\n")
        self.replay("extensions", False)

    @unittest.skipUnless(SOLVER and DRAT, "requires WASSAT_BIN and drat-trim")
    def test_lifted_proofs_on_exhaustively_evaluated_circuits(self):
        # In particular a comparison can identify two distinct operands
        # of an opaque gate. Its shortened clauses need explicit RUP steps.
        for kind, build in (("comparisons", comparison_split_test.circuit),
                            ("comparisons", comparison_split_test.nested_circuit),
                            ("assertions", assertion_split_test.circuit)):
            rng = random.Random(1)
            seen = set()
            for i in range(16):
                with self.subTest(kind=kind, i=i):
                    data, expected = build(rng, i)
                    self.certify(kind, data, expected == "unsat")
                    if expected == "unsat":
                        timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)
                    seen.add(expected)
            self.assertEqual(seen, {"sat", "unsat"})

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_aig_uses_fresh_definitions_and_a_final_conflict(self):
        gates = [r for i in range(3, 103) for r in [(-i, 1), (-i, 2), (i, -1, -2)]]
        problem = dimacs(gates + [(-3,), (4,)])
        self.certify("aig", problem, True)
        self.replay("aig")
        proof = self.proof.read_bytes()
        definition = b"-103 1 0\n-103 2 0\n103 -1 -2 0\n"
        self.proof.write_bytes(definition + proof)
        self.replay("aig")
        for bad in (definition.splitlines(keepends=True)[0]+proof,
                    definition.replace(b"-2 0", b"2 0")+proof, proof.rstrip()[:-1]):
            self.proof.write_bytes(bad)
            self.replay("aig", False)
        # Reusing an existing variable cannot be justified as an extension.
        self.cnf.write_text(dimacs([(1,), (2,), (-3,)]))
        self.proof.write_bytes(definition.replace(b"103", b"3")+b"0\n")
        self.replay("aig", False)
        self.certify("aig", dimacs(gates+[(-3,)]), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_latin_cycles_drat(self):
        rows = latin_cycles()
        self.certify("latin-drat", dimacs(rows), True)
        self.replay("extensions")
        self.cnf.write_text(dimacs(rows[:-1]))
        self.replay("extensions", False)
        self.certify("latin-drat", dimacs(rows[:-1]), False)

    @unittest.skipUnless(SOLVER and TOOLS, "requires WASSAT_BIN and WASSAT_TOOLS")
    def test_latin_cover_needs_both_permutations(self):
        rows = []
        for i in range(49):
            cell = list(range(7*i+1, 7*i+8))
            rows.extend((-x, -y) for x, y in combinations(cell, 2))
            rows.append(cell)
        # Every line selects one of two cyclic shifts.
        for line in range(14):
            pairs = [(line, j) if line < 7 else (j, line-7) for j in range(7)]
            for s in range(7):
                rows.append([49*r+7*c+s+1 for r, c in pairs])
            for r, c in pairs:
                for shift in (0, 1):
                    selector = (344+line) * (1 if shift == 0 else -1)
                    rows.append((selector, 49*r+7*c+(r+c+shift) % 7+1))
        rows.extend([(-1, -59), (-2, -60)])
        self.certify("latin", dimacs(rows), True)
        self.replay("latin")
        self.cnf.write_text(dimacs(rows[:-1]))
        self.replay("latin", False)
        self.certify("latin", dimacs(rows[:-1]), False)

    @unittest.skipUnless(SOLVER, "requires WASSAT_BIN")
    def test_unknown_and_aliased_destination(self):
        data = dimacs([(1, 2)])
        for kind in timed.PROJECTED | timed.NATIVE_CPP | timed.NATIVE_PY:
            with self.subTest(kind=kind):
                self.certify(kind, data, False)
                r = subprocess.run([SOLVER, "certify", self.cnf, "--"+kind, self.cnf],
                                   capture_output=True, timeout=10)
                self.assertGreater(r.returncode, 0)
                self.assertNotEqual(r.returncode, 20)
                self.assertEqual(self.cnf.read_text(), data)

    def original(self, generator):
        manifest = timed.read_trials(timed.DOCS / "sc2026-wassat-proofs.csv")
        key = next(r["instanceid"] for r in manifest if r["generator"] == generator)
        index = json.loads((Path(CORPUS) / "index.json").read_text())
        stem = next(name for name, item in index.items() if item["hash"] == key)
        return Path(CORPUS) / (stem+".cnf")

    @unittest.skipUnless(SOLVER and CORPUS and TOOLS, "requires solver, original CNFs and checkers")
    def test_naked_progress_drat(self):
        data = self.original("naked").read_text()
        self.certify("naked-drat", data, True)
        self.replay("extensions")
        # Break the first order domain while keeping valid DIMACS.
        damaged = data.replace("\n-1 2 0\n", "\n1 2 0\n", 1)
        self.assertNotEqual(data, damaged)
        self.certify("naked-drat", damaged, False)

    @unittest.skipUnless(SOLVER and CORPUS, "requires WASSAT_BIN and original CNFs")
    def test_renumbered_regular_graph(self):
        n, rows = parse_cnf(self.original("regular"))
        changed = [[(n+1-abs(x)) * (1 if x > 0 else -1) for x in reversed(row)] for row in rows]
        self.certify("regular", dimacs(changed), True)
        self.replay("regular")
        changed[0] = changed[1]
        self.cnf.write_text(dimacs(changed))
        self.replay("regular", False)
        self.certify("regular-drat", dimacs(changed), False)

    @unittest.skipUnless(CORPUS and EVIDENCE and TOOLS, "requires original CNFs, proof bundles and checkers")
    def test_incomplete_structural_proofs(self):
        # Use copies in a private directory. Never write to retained evidence.
        index = json.loads((Path(CORPUS) / "index.json").read_text())
        paths = {r["hash"]: Path(CORPUS) / (stem+".cnf") for stem, r in index.items()}
        for row in timed.read_trials(timed.DOCS / "sc2026-wassat-proofs.csv"):
            kind, key = row["generator"], row["instanceid"]
            if kind in timed.PROJECTED:
                continue
            with self.subTest(kind=kind):
                self.cnf = paths[key]
                data = (Path(EVIDENCE) / key / "proof").read_bytes()
                if kind == "demands":
                    # Replace the whole tree with an unjustified closed leaf.
                    broken = b"\n".join(data.split(b"\n", 2)[:2])+b"\n\x00"
                elif kind == "regular":
                    lines = data.splitlines()
                    lines.remove(next(line for line in lines if line.startswith(b"incidence ")))
                    broken = b"\n".join(lines)+b"\n"
                elif kind in ("roster", "relations"):
                    broken = data.rstrip().rsplit(b"\n", 1)[0]+b"\n"
                else:
                    broken = data.rstrip().rsplit(None, 1)[0]+b"\n"
                self.proof.write_bytes(broken)
                self.replay(kind, False)


if __name__ == "__main__":
    unittest.main()
