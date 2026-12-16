"""Exercise Wassat's standalone proof modes and their independent checkers."""

from itertools import combinations, product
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

    def replay(self, kind, good=True):
        if kind in timed.NATIVE_PY:
            cmd = [sys.executable, "-B", timed.HERE.parent / f"competition/check_{kind}.py"]
        else:
            cmd = [Path(TOOLS) / ("check_"+kind)]
        result = subprocess.run([*cmd, self.cnf, self.proof], capture_output=True, text=True, timeout=300)
        if good:
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("s VERIFIED UNSAT", result.stdout)
        else:
            self.assertGreater(result.returncode, 0, result.stdout+result.stderr)
            self.assertNotIn("s VERIFIED", result.stdout)

    @unittest.skipUnless(SOLVER and DRAT, "requires WASSAT_BIN and drat-trim")
    def test_structural_drat_on_original_clauses(self):
        for kind, unsat, sat in [("byte-drat", byte_mismatch(False), byte_mismatch(True)),
                                 ("roster-drat", six_days(45), six_days(44))]:
            with self.subTest(kind=kind):
                self.certify(kind, unsat, True)
                timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)
                self.certify(kind, sat, False)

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
