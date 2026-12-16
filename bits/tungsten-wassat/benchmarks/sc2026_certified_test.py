"""Focused positive and mutation tests for proof-inclusive SC2026 measurements."""

from itertools import combinations, product
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

import sc2026_certified as timed
import check_backdoor
import check_bin_order
import check_hypergraph
import check_packing
import pair_drat
from check_output import parse_cnf

SOLVER = os.environ.get("WASSAT_BIN")
DRAT = shutil.which("drat-trim")


class AuditTest(unittest.TestCase):
    def test_trial_table_covers_the_track(self):
        # The metadata audit runs in a checkout without the 40 GB of evidence.
        rows, scores = timed.measurements(timed.DOCS / "sc2026-certified.csv")
        self.assertEqual(scores, {"sat": 207, "unsat": 193})
        self.assertEqual(sum(r["generator"] in timed.SINGLE for r in rows), 306)
        self.assertEqual(sum(r["generator"] == "cadical" for r in rows), 10)

    def test_wassat_replaces_the_exact_auxiliary_set(self):
        manifest = timed.DOCS / "sc2026-certified.csv"
        replacements = timed.DOCS / "sc2026-wassat-proofs.csv"
        rows, scores = timed.measurements(manifest, replacements)
        self.assertEqual(scores, {"sat": 207, "unsat": 193})
        self.assertEqual(sum(r["generator"] in timed.SINGLE for r in rows), 316)
        self.assertFalse(any(r["generator"] == "cadical" for r in rows))
        old = timed.read_trials(manifest)
        new = timed.read_trials(replacements)
        self.assertEqual(len(new), 10)
        self.assertEqual([a for a, b in zip(old, rows) if a != b],
                         [r for r in old if r["generator"] == "cadical"])
        one, *rest = new
        prior = next(r for r in old if r["instanceid"] == one["instanceid"])
        for bad in (rest, new+[one], [rest[0]]+rest, [prior]+rest,
                    [dict(one, cnf_sha256="0"*64)]+rest, [dict(one, verdict="sat")]+rest,
                    [dict(one, evidence_sha256=prior["evidence_sha256"])]+rest):
            with self.assertRaises(ValueError):
                timed.replace_auxiliary(old, bad)

    def test_all_ten_replacements_are_wassat_drat(self):
        delta = timed.DOCS / "sc2026-wassat-drat.csv"
        rows, scores = timed.measurements(timed.DOCS / "sc2026-certified.csv", delta)
        self.assertEqual(scores, {"sat": 207, "unsat": 193})
        self.assertFalse(any(r["generator"] == "cadical" for r in rows))
        modes = [r["generator"] for r in timed.read_trials(delta)]
        self.assertCountEqual(modes, ["drat", "drat", "aig", "assertions", "comparisons",
                                      "byte-drat", "roster-drat", "naked-drat", "latin-drat",
                                      "regular-drat"])
        self.assertTrue(set(modes) <= timed.DRAT & timed.SINGLE)

    def test_direct_drat_only_replaces_separate_proofs(self):
        manifest = timed.DOCS / "sc2026-certified.csv"
        former = timed.DOCS / "sc2026-wassat-drat.csv"
        direct = timed.DOCS / "sc2026-direct-drat.csv"
        before, _ = timed.measurements(manifest, former)
        after, scores = timed.measurements(manifest, former, direct)
        self.assertEqual(scores, {"sat": 207, "unsat": 193})
        replacements = timed.read_trials(direct)
        self.assertEqual([y for x, y in zip(before, after) if x != y], replacements)
        self.assertEqual(sum(r["generator"] in timed.SINGLE for r in after), 316+len(replacements))
        self.assertEqual(sum(r["generator"] in timed.SINGLE & timed.DRAT for r in after),
                         45+len(replacements))
        one = replacements[0]
        prior = next(r for r in before if r["instanceid"] == one["instanceid"])
        for bad in ([one, one], [timed.read_trials(former)[0]], [dict(one, instanceid="f"*32)],
                    [dict(one, files="2")], [dict(one, cnf_sha256="0"*64)], [dict(one, verdict="sat")],
                    [dict(one, generator="veripb", checker="veripb")], [dict(one, generator="pair-drat")],
                    [dict(one, checker="missing")], [dict(one, evidence_sha256=prior["evidence_sha256"])]):
            with self.assertRaises(ValueError):
                timed.replace_helpers(before, bad)
        with self.assertRaises(ValueError):
            timed.replace_helpers(timed.read_trials(manifest), timed.read_trials(former))

    def test_limit_and_uniqueness(self):
        key = "e"*32
        reference = {key: "unsat"}
        row = dict(instanceid=key, verdict="unsat", generator="pair-drat", checker="drat-trim",
                   solve_s="1.2", proof_s="4998.8", total_s="5000", check_s="1000",
                   cnf_sha256="0"*64, evidence_sha256="1"*64, files="1", bytes="5")
        self.assertEqual(timed.audit([row], reference), {"unsat": 1})
        late = dict(row, proof_s="4998.800001", total_s="5000.000001")
        self.assertEqual(timed.audit([late], reference), {"over": 1})
        missing = dict(row, checker="missing", check_s="0", bytes="0", files="0", evidence_sha256="")
        self.assertEqual(timed.audit([missing], reference), {"missing": 1})
        for bad in ([], [row, row], [dict(row, solve_s="-1")], [dict(late, total_s="5000")],
                    [dict(row, check_s="NaN")], [dict(row, checker="model")], [dict(row, checker="other")],
                    [dict(row, generator="drat")], [dict(row, proof_s="0", total_s="1.2")],
                    [dict(row, instanceid=key[:12])]):
            with self.assertRaises(ValueError):
                timed.audit(bad, reference)

    def test_branch_masks_are_rederived(self):
        rows = [[x, y] for x, y in product((1, -1), (257, -257))]
        proof = {}
        check_backdoor.check(257, rows, proof, False)
        check_backdoor.check(257, rows, proof, True)
        with self.assertRaises(ValueError):
            check_backdoor.check(257, rows[:-1], proof, True)
        proof["conflicts"]["257"] = "0x1"
        with self.assertRaises(ValueError):
            check_backdoor.check(257, rows, proof, True)

    def test_scale_requires_all_subsets_and_tiling(self):
        edges = {frozenset(pair) for pair in combinations(range(4), 2)}
        _, allowed, _ = check_packing.patterns(4, edges)
        self.assertEqual(allowed, [(0,), (1,)])
        self.assertTrue(check_packing.tile(3, 2, [(2, 2), (1, 2)]))
        self.assertFalse(check_packing.tile(3, 2, [(2, 1)]*3))

    def test_even_cut_search_matches_exhaustion(self):
        edges = [15, 240, 51, 204, 85, 170, 195]
        for k in range(1, 9):
            possible = any(s.bit_count() >= k and all(e & s != e for e in edges)
                           for s in range(256))
            must = k//2
            found = (check_hypergraph.possible(15, 240, must, k, edges) or
                     check_hypergraph.possible(240, 15, k-must+1, k, edges))
            self.assertEqual(possible, found)

    def test_two_bins_cannot_both_have_a_pair(self):
        # Four items in two bins with no triples require two pairs.
        # A pair in either bin triggers the same exclusive feature.
        rows = [[x, x+4] for x in range(1, 5)]
        for b in (0, 1):
            items = range(1+4*b, 5+4*b)
            rows.extend([-x, -y, -z] for x, y, z in combinations(items, 3))
            rows.extend([-x, -y, 9+3*b] for x, y in combinations(items, 2))
        rows.extend([[-1, -12, 13], [-5, -9, 14], [-13, -14], [-9, -12]])
        proof = {}
        check_bin_order.check(14, rows, proof, False)
        check_bin_order.check(14, rows, proof, True)
        with self.assertRaisesRegex(ValueError, "feature exclusion"):
            check_bin_order.check(14, rows[:-1], proof, True)
        proof["features"] = []
        with self.assertRaises(ValueError):
            check_bin_order.check(14, rows, proof, True)


class IntegrationTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.cnf, self.proof = self.root / "in.cnf", self.root / "proof"

    def write(self, rows):
        with self.cnf.open("w") as out:
            print("p cnf", max(abs(x) for row in rows for x in row), len(rows), file=out)
            for row in rows:
                print(*row, 0, file=out)

    def tool(self, name):
        path = self.root / name
        subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", timed.HERE / (name+".cpp"), "-o", path],
                       check=True)
        return path

    def test_tree_must_cover_every_branch(self):
        left, right = [1, 2, 3], [4, 5, 6]
        for tool, rows in (("domain_tree", [left, right] + [[-x, -y] for x, y in product(left, right)]),
                           ("hitting_tree", [left, [-1], [-2], [-3]])):
            engine = self.tool(tool)
            proof = self.root / (tool+".tree")
            self.write(rows)
            subprocess.run([engine, "write", self.cnf, proof], check=True)
            cmd = [engine, "replay", self.cnf, proof]
            timed.checked(cmd, "s VERIFIED UNSAT")
            self.write(rows[:-1])
            self.assertNotEqual(subprocess.run(cmd, capture_output=True).returncode, 0)
            self.write(rows)
            original = proof.read_bytes()
            for corrupt in (original[:-1], original+b"x"):
                proof.write_bytes(corrupt)
                self.assertNotEqual(subprocess.run(cmd, capture_output=True).returncode, 0)
            self.assertNotEqual(subprocess.run([engine, "write", self.cnf, self.cnf],
                                               capture_output=True).returncode, 0)

    def test_guard_projection_preserves_satisfying_branches(self):
        engine = self.tool("guard_projection")
        rows = [[-3, 1, -2], [-3, -1, 2], [3, 1, 2], [3, -1, -2]]
        for v, x in enumerate((1, -1, 3, -3), 5):
            rows.extend([[-x, -4, v], [-v, x], [-v, 4], [-v]])
        self.write(rows)
        folder = self.root / "projection"
        subprocess.run([engine, self.cnf, folder], check=True, capture_output=True)
        cases = (folder / "cases").read_text().splitlines()
        self.assertEqual(len(cases), 4)
        for i in range(4):
            n, residual = parse_cnf(folder / f"{i}.cnf")
            self.assertTrue(any(all(any(values[abs(x)-1] == (x > 0) for x in c) for c in residual)
                                for values in product((False, True), repeat=n)))
        self.write(rows[1:])
        result = subprocess.run([engine, self.cnf, self.root / "bad"], capture_output=True)
        self.assertNotEqual(result.returncode, 0)

    def test_threshold_leaf_requires_insufficient_reach(self):
        engine = self.tool("threshold_tree")
        data = "3 1 2\n2 2 1 2\n2 2 0 2\n2 2 0 1\n"
        subprocess.run([engine, "write", self.proof], input=data, text=True, check=True)
        command = [engine, "replay", self.proof]
        subprocess.run(command, input=data, text=True, check=True)
        easier = data.replace("2 2 1 2", "1 2 1 2")
        result = subprocess.run(command, input=easier, text=True, capture_output=True)
        self.assertNotEqual(result.returncode, 0)

    @unittest.skipUnless(DRAT, "requires drat-trim")
    def test_weighted_splits(self):
        engine = self.tool("split_rup")
        rows = [[a, b, c] for a, b, c in product((1, -1), (2, -2), (3, -3))]
        self.write(rows)
        command = [engine, self.cnf, self.proof, "3", "200"]
        self.assertEqual(subprocess.run(command).returncode, 20)
        timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)
        self.write(rows[:-1])
        with self.assertRaises(ValueError):
            timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)

    @unittest.skipUnless(SOLVER and DRAT, "requires WASSAT_BIN and drat-trim")
    def test_pair_projection(self):
        rows = [[1, 2], [-1, -2], [1, -2], [-1, 2]]
        self.write(rows)
        pair_drat.generate(self.cnf, SOLVER, self.proof)
        timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)
        self.write(rows[:-1])
        with self.assertRaises(ValueError):
            timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)

    @unittest.skipUnless(SOLVER and DRAT, "requires WASSAT_BIN and drat-trim")
    def test_long_table_drat_and_model(self):
        # A unit and an implication cycle force all six bits true.
        rows = [[1]] + [[-i, i % 6 + 1] for i in range(1, 7)] + [list(range(1, 7))]*32
        env = dict(os.environ, WASSAT_LONG_SEARCH="1", WASSAT_SMALL_CIRCUIT="0")
        for sat in (True, False):
            self.write(rows if sat else rows + [list(range(-6, 0))])
            result = subprocess.run([SOLVER, self.cnf, "--drat", self.proof], env=env,
                                    capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 10 if sat else 20, result.stdout+result.stderr)
            if sat:
                status, model, error = timed.sc2026.competition_output(result.stdout)
                self.assertEqual((status, error), ("sat", None))
                self.assertTrue(timed.sc2026.model_satisfies(self.cnf, model))
            else:
                timed.checked([DRAT, self.cnf, self.proof], "s VERIFIED", exact=True)


if __name__ == "__main__":
    unittest.main()
