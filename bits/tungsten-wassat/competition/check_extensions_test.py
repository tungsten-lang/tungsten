"""Exercise input-pivot RAT and its rejection paths in the forward checker."""
from pathlib import Path
import subprocess
import tempfile
import unittest


class BlockedClauseTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.directory = Path(temp.name)
        cls.binary = cls.directory / "checker"
        subprocess.run(["c++", "-std=c++17", Path(__file__).with_name("check_extensions.cpp"),
                        "-o", cls.binary], check=True)

    def replay(self, extra, additions, valid, blocked=True):
        # This core has a two-step RUP proof but no initial propagations.
        # An invalid preceding lemma must still fail the forward check.
        cnf = self.directory / "input.cnf"
        proof = self.directory / "proof.drat"
        rows = ["1 2", "1 -2", "-1 2", "-1 -2", *extra]
        cnf.write_text(f"p cnf 4 {len(rows)}\n" + "".join(r + " 0\n" for r in rows))
        proof.write_text("".join(r + " 0\n" for r in additions) + "1 0\n0\n")
        cmd = [self.binary, cnf, proof] + (["--blocked"] if blocked else [])
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        self.assertEqual(r.returncode == 0, valid, r)
        self.assertEqual("s VERIFIED UNSAT" in r.stdout, valid, r)
        if not valid:
            self.assertIn("unproved clause", r.stderr, r)

    def test_opposite_resolvents_are_tautologies(self):
        self.replay(["-3 -4"], ["3 4"], True)
        self.replay(["-3 -4"], ["3 4"], False, blocked=False)

    def test_every_opposite_occurrence_matters(self):
        self.replay(["-3 4", "-3 -4"], ["3 4"], False)
        self.replay(["-3"], ["3"], False)

    def test_previous_additions_and_extensions_are_indexed(self):
        self.replay([], ["-3 4", "3 4"], False)
        self.replay([], ["5 -3", "3 4"], False)
        self.replay([], ["5 -3", "3 -5"], True)

    def test_clause_satisfied_at_root_is_still_indexed(self):
        self.replay(["4", "-3 4"], ["3"], False)


if __name__ == "__main__":
    unittest.main()
