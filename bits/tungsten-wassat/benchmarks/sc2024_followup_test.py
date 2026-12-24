import csv
from itertools import combinations
from pathlib import Path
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
