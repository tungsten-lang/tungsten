"""Check the connection between exact-count inputs and the original formula."""

from pathlib import Path
import subprocess
import tempfile
import unittest

from check_horn_counts import audit, verify


class CountAuditTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.source = Path(tmp.name) / "source"
        self.source.write_text("p cnf 2 1\n1 2 0\n")
        # Slots 3 and 4 are ANDs. The thresholds are -5 and 6.
        self.gates = [
            [-3, 1], [-3, 2], [3, -1, -2], [-4, 1], [-4, -2], [4, -1, 2],
            [-5, -3], [-5, -4], [5, 3, 4], [-6, 3], [-6, 4], [6, -3, -4],
        ]

    def query(self, *conditions, original=(1, 2), extra=()):
        rows = [original, *extra, *self.gates, *([x] for x in conditions)]
        path = self.source.with_name("query" + str(conditions))
        path.write_text(f"p cnf 6 {len(rows)}\n" + "".join(" ".join(map(str, r)) + " 0\n" for r in rows))
        return path

    def test_reports_only_unrepresented_counts(self):
        upper = ("upper", 1, self.query(-6))
        two = ("exact", 2, self.query(6))
        one = ("exact", 1, self.query(-5, -6))
        self.assertEqual(audit(self.source, 2, [one, two]), [0])
        self.assertEqual(audit(self.source, 2, [upper, two]), [])

    def test_complete_split_requires_a_proof_for_each_query(self):
        checker = self.source.with_name("check")
        subprocess.run(["c++", "-std=c++17", "-pthread", Path(__file__).with_name("check_extensions.cpp"),
                        "-o", checker], check=True)
        two = ("exact", 2, self.query(6))
        upper = ("upper", 1, self.query(-6))
        two[2].with_suffix(".drat").write_text("0\n")
        # Both slots cannot be true. This leaves the satisfiable upper
        # case, even after the audit confirms that the split is complete.
        with self.assertRaisesRegex(ValueError, "uncovered"):
            verify(self.source, 2, [two], checker)
        with self.assertRaisesRegex(ValueError, "missing proof"):
            verify(self.source, 2, [two, upper], checker)
        upper[2].with_suffix(".drat").write_text("0\n")
        with self.assertRaisesRegex(ValueError, "failed proof"):
            verify(self.source, 2, [two, upper], checker)

        self.source.write_text("p cnf 2 4\n1 2 0\n1 -2 0\n-1 2 0\n-1 -2 0\n")
        for lit in (6, -6):
            self.query(lit, extra=[(1, -2), (-1, 2), (-1, -2)])
        upper[2].with_suffix(".drat").write_text("1 0\n0\n")
        verify(self.source, 2, [two, upper], checker)

    def test_changed_clause_and_extra_condition(self):
        with self.assertRaisesRegex(ValueError, "changed original"):
            audit(self.source, 2, [("exact", 2, self.query(6, original=(-1, 2)))])
        for q in (self.query(6, 1), self.query(-6)):
            with self.assertRaisesRegex(ValueError, "threshold"):
                audit(self.source, 2, [("exact", 2, q)])

    def test_valid_but_different_slot_gates(self):
        upper = ("upper", 1, self.query(-6))
        self.gates[1][1] = -2
        self.gates[2][2] = 2
        with self.assertRaisesRegex(ValueError, "different counter"):
            audit(self.source, 2, [upper, ("exact", 2, self.query(6))])

    def test_malformed_gate_and_wrong_comparator(self):
        self.gates[-2][1] = -4
        with self.assertRaisesRegex(ValueError, "incomplete"):
            audit(self.source, 2, [("exact", 2, self.query(6))])
        self.gates[-1][2] = 4
        with self.assertRaisesRegex(ValueError, "comparator"):
            audit(self.source, 2, [("exact", 2, self.query(6))])


if __name__ == "__main__":
    unittest.main()
