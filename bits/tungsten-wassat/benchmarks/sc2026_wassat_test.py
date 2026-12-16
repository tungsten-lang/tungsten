"""Exercise Wassat's standalone proof modes and their independent checkers."""

from itertools import combinations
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

    @unittest.skipUnless(SOLVER and CORPUS, "requires WASSAT_BIN and original CNFs")
    def test_renumbered_regular_graph(self):
        manifest = timed.read_trials(timed.DOCS / "sc2026-wassat-proofs.csv")
        key = next(r["instanceid"] for r in manifest if r["generator"] == "regular")
        index = json.loads((Path(CORPUS) / "index.json").read_text())
        stem = next(name for name, item in index.items() if item["hash"] == key)
        n, rows = parse_cnf(Path(CORPUS) / (stem+".cnf"))
        changed = [[(n+1-abs(x)) * (1 if x > 0 else -1) for x in reversed(row)] for row in rows]
        self.certify("regular", dimacs(changed), True)
        self.replay("regular")
        changed[0] = changed[1]
        self.cnf.write_text(dimacs(changed))
        self.replay("regular", False)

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
