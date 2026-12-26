import csv
import hashlib
from itertools import combinations, permutations
from pathlib import Path
import subprocess
import tempfile
import unittest

import check_breaks
import check_domains
import check_layers
import check_mdd
import check_periods
import check_width
import sc2024_followup as followup


class AuditTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.original = {r["instanceid"]: r for r in followup.baseline()}
        cls.rows, cls.decisions = followup.audit()

    def test_evidence(self):
        for kind, change in (("model", {"evidence_sha256": ""}),
                             ("published", {"result": "sat"}),
                             ("drat", {"checker": ""}),
                             ("drat", {"generation_s": "inf"}),
                             ("capacity", {"certificate": "0 0"}),
                             ("layers", {"certificate": "20"}),
                             ("domains", {"certificate": "0"}),
                             ("breaks", {"certificate": "-1"}),
                             ("width", {"certificate": "5 6"}),
                             ("transversal", {"certificate": "16 5 2 1"}),
                             ("transversal", {"lane": "other"}),
                             ("transversal", {"checker": ""}),
                             ("periods", {"certificate": "0"}),
                             ("layers", {"evidence": "published", "checker": "",
                                         "certificate": "", "replay_s": ""})):
            row = next(r for r in self.rows if r["evidence"] == kind)
            with self.subTest(kind=kind, change=change), self.assertRaises(ValueError):
                followup.validate({**row, **change}, self.original[row["instanceid"]])

    def test_timing_and_identity(self):
        row = next(iter(self.decisions.values()))
        orig = self.original[row["instanceid"]]
        for change in ({"input_sha256": "0" * 64}, {"solver_sha256": "0" * 64},
                       {"seconds": row["limit_s"]}, {"seconds": "nan"}, {"limit_s": "5001"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                followup.validate({**row, **change}, orig)
        with self.assertRaises(ValueError):
            followup.validate(row, {**orig, "published": "unsat" if row["result"] == "sat" else "sat"})

    def test_no_duplicate_or_missing_inputs(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "test.csv"
            for rows in (self.rows + [self.rows[0]],
                         [r for r in self.rows if r["instanceid"] != self.rows[0]["instanceid"]]):
                with path.open("w", newline="") as f:
                    writer = csv.DictWriter(f, fieldnames=followup.FIELDS)
                    writer.writeheader()
                    writer.writerows(rows)
                with self.assertRaises(ValueError):
                    followup.audit(path)


class TransversalTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.binary = followup.build_transversal(folder.name)
        cls.path = Path(folder.name) / "test.cnf"

    @staticmethod
    def fixture(n, k, tight):
        edges = {frozenset((i, j)): j*(j-1)//2+i+1 for i, j in combinations(range(n), 2)}
        triples = {frozenset(t): i for i, t in enumerate(combinations(range(n), 3), len(edges)+1)}
        squares = {frozenset(edges[frozenset((p[i-1], p[i]))] for i in range(4))
                   for p in permutations(range(n), 4)}
        rows = [[-x for x in cycle] for cycle in squares]
        rows += [[e, -t] for s, t in triples.items() for pair, e in edges.items() if pair <= s]
        if tight:
            rows += [[-e] + [t for s, t in triples.items() if pair <= s] for pair, e in edges.items()]
        cover = edges if tight else triples
        rows += [[x for s, x in cover.items() if v in s] for v in range(n)]
        for size in range(1, k+1):
            for subset in combinations(range(n), size):
                rows.append([e for pair, e in edges.items() if pair <= set(subset)] +
                            [t for s, t in triples.items() if s.isdisjoint(subset)])
        return rows

    def check(self, rows, n, k):
        m = max(abs(x) for row in rows for x in row)
        self.path.write_text(f"p cnf {m} {len(rows)}\n" +
                             "".join(" ".join(map(str, reversed(r))) + " 0\n" for r in reversed(rows)))
        return subprocess.run([self.binary, self.path, str(n), str(k)], capture_output=True, text=True)

    def test_complete_and_missing_premises(self):
        for tight in (False, True):
            rows = self.fixture(5, 1, tight)
            self.assertEqual(self.check(rows, 5, 1).returncode, 0)
            self.assertEqual(self.check(self.fixture(5, 3, tight), 5, 3).returncode, 0)
            # Replace a square, implication, coverage or exclusion with a duplicate.
            for i in [0, 15, -10, -1] + ([45] if tight else []):
                broken = rows.copy()
                broken[i] = rows[1]
                with self.subTest(tight=tight, index=i):
                    self.assertNotEqual(self.check(broken, 5, 1).returncode, 0)

    def test_disconnected_triangles_and_optional_edges(self):
        for tight in (False, True):
            # Two disjoint triangles satisfy the limit-one instance.
            rows = self.fixture(6, 1, tight)
            model = {1, 2, 3, 10, 14, 15, 16, 35}
            self.assertTrue(all(any((abs(x) in model) == (x > 0) for x in row) for row in rows))
            opened = self.check(rows, 6, 1)
            self.assertNotEqual(opened.returncode, 0)
            self.assertIn("without a small independent transversal", opened.stderr)
            proved = self.check(self.fixture(6, 2, tight), 6, 2)
            self.assertEqual(proved.returncode, 0, proved.stderr)
            self.assertIn("1 triangle families " + ("1" if tight else "2") + " graphs", proved.stdout)

    def test_replay_checks_input_and_graph_counts(self):
        self.check(self.fixture(6, 2, False), 6, 2)
        row = {"instanceid": self.path.stem, "input_sha256": hashlib.sha256(self.path.read_bytes()).hexdigest(),
               "evidence": "transversal", "certificate": "6 2 1 2"}
        followup.check_file(row, None, self.path.parent, self.binary)
        for change in ({"certificate": "6 2 1 1"}, {"input_sha256": "0" * 64}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                followup.check_file({**row, **change}, None, self.path.parent, self.binary)


class StructureTest(unittest.TestCase):
    def test_break_counter_requires_all_splits(self):
        children = [(1, {1: 1}), (1, {2: 1}), (1, {3: 1})]
        gates = [(4, pair) for pair in combinations(range(1, 4), 2)]
        self.assertEqual(check_breaks.merge(children, gates, 2)[1][4], 2)
        self.assertNotIn(4, check_breaks.merge(children, gates[:-1], 2)[1])

    def test_cyclic_projection_drops_a_partially_blocked_displacement(self):
        # Variables 1,2 and 3,4 encode two dates on a three-day cycle.
        pos = {1: (0, 0, True), 2: (0, 1, True), 3: (1, 0, True), 4: (1, 1, True)}
        banned = [(-1, -3), (1, -2, 3, -4), (2, 4)]
        self.assertEqual(check_periods.differences(banned, 3, pos)[0][1], 6)
        self.assertFalse(check_periods.differences(banned[:-1], 3, pos))

    def test_width_search_allows_a_star_and_bounds_an_eight_cycle(self):
        self.assertTrue(check_width.possible([254] + [1] * 7, 2))
        cycle = [(1 << ((i-1) % 8)) | (1 << ((i+1) % 8)) for i in range(8)]
        self.assertFalse(check_width.possible(cycle, 3))
        self.assertTrue(check_width.possible(cycle, 4))

    def test_extension_enumeration_and_bounds(self):
        self.assertEqual(check_layers.check_extensions(), 240)
        self.assertEqual([check_layers.layer_bound(n)["total"] for n in (3, 9, 10)], [2, 62, 115])

    def test_every_edge_and_transition_is_needed(self):
        rows = [(1, 9), (-1, 10), (-9,), (-10, 2, 11), (-10, -2, 12), (-11,),
                (-12, 3, 13), (-12, -3, 14), (-13,)]
        rows += [(-1-x, -1-y) for x, y in combinations(range(8), 2)
                 if (x & ~y).bit_count() <= 1 and (y & ~x).bit_count() <= 1]
        self.assertEqual(check_layers.verify(rows, 3), 2)
        for i in (3, 6, len(rows)-1):
            with self.subTest(i=i), self.assertRaises(ValueError):
                check_layers.verify(rows[:i] + rows[i+1:], 3)

    def test_capacity_requires_a_forced_loss(self):
        rows = [(1, 2), (3,), (-2,), (-3, 1, 4), (-3, -1, 5), (-5,)]
        self.assertEqual(check_mdd.verify(rows, [2]), (0, 2))
        for i in (1, 2, 4, 5):
            with self.subTest(i=i), self.assertRaises(ValueError):
                check_mdd.verify(rows[:i] + rows[i+1:], [2])

    def test_logarithmic_domains(self):
        def deny(i, v):
            return tuple((2*i+j+1) * (-1 if v & (1 << j) else 1) for j in range(2))

        rows = [deny(i, 3) for i in range(3)]
        rows += [deny(i, v) + deny(j, v) for i, j in combinations(range(3), 2) for v in range(3)]
        with self.assertRaisesRegex(ValueError, "compatible assignment"):
            check_domains.verify(rows, 2)
        with self.assertRaisesRegex(ValueError, "missing injectivity"):
            check_domains.verify(rows[:-1], 2)
        rows += [deny(0, v) + deny(1, w) for v in range(3) for w in range(3) if v != w]
        self.assertGreater(check_domains.verify(rows, 2), 0)


if __name__ == "__main__":
    unittest.main()
