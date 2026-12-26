"""Exercise input-pivot RAT, guarded RUP and prefix RUP in the forward checker."""
from itertools import product
from pathlib import Path
import subprocess
import tempfile
import unittest


class ForwardCheckerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.directory = Path(temp.name)
        cls.binary = cls.directory / "checker"
        subprocess.run(["c++", "-std=c++17", "-pthread", Path(__file__).with_name("check_extensions.cpp"),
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

    def guarded(self, additions, valid, mode="--guards"):
        cnf = self.directory / "input.cnf"
        proof = self.directory / "proof.drat"
        # The first four clauses require a split on wire one. Wire
        # three controls the sign of four via the last two clauses.
        cnf.write_text("p cnf 8 7\n1 2 0\n1 -2 0\n-1 2 0\n-1 -2 0\n"
                       "3 4 0\n-3 -4 0\n6 7 8 0\n")
        proof.write_text(additions + "1 0\n0\n")
        r = subprocess.run([self.binary, cnf, proof, mode],
                           capture_output=True, text=True, timeout=10)
        self.assertEqual(r.returncode == 0, valid, r)
        self.assertEqual("s VERIFIED UNSAT" in r.stdout, valid, r)

    def test_large_keeps_the_same_rup_and_rat_checks(self):
        self.guarded("9 -3 0\n-9 3 0\n", True, "--large")
        self.guarded("9 -3 0\n-9 4 0\n", False, "--large")
        self.guarded("3 0\n", False, "--large")

    def test_paths_allow_extensions_then_restore_the_root_for_coverage(self):
        # Fresh 9 is equivalent to 3. Its negation can be proved by
        # splitting on 1 under guard 9. The cover can then use -3.
        begin = "-9 3 0\n9 -3 0\nc wassat paths\n"
        end = "c wassat cover\n"
        self.guarded(begin + "-9 1 0\n-9 -1 0\n-9 0\n" + end + "-3 0\n", True, "--large")
        self.guarded(begin + "-9 0\n" + end, False, "--large")
        self.guarded(begin + "-9 -4 0\n" + end + "-4 0\n", False, "--large")
        self.guarded(begin + "-9 10 0\n" + end, False, "--large")
        # RAT must not exploit the forgotten occurrence of -9.
        self.guarded("9 3 0\nc wassat paths\n-9 1 0\n" + end + "9 0\n", False, "--large")

    def test_path_basis_keeps_only_checked_additions(self):
        basis = "c wassat basis\n"
        core = "1 2 0\n1 -2 0\n-1 2 0\n-1 -2 0\n"
        paths = "-9 3 0\n9 -3 0\nc wassat paths\n"
        finish = "-9 1 0\n-9 -1 0\n-9 0\nc wassat cover\n-3 0\n"
        self.guarded(basis + core + paths + finish, True, "--large")
        self.guarded(basis + "3 0\n" + core + paths + finish, False, "--large")
        # Without the core even the first guarded step fails. A second
        # marker starts a new subset, with no inherited premises.
        self.guarded(basis + paths + finish, False, "--large")
        self.guarded(basis + core + basis + paths + finish, False, "--large")
        self.guarded(basis + core + paths + "-9 1 0\nc wassat cover\n9 0\n", False, "--large")

    def test_guard_changes_restore_the_root(self):
        self.guarded("3 4 0\n-3 -4 0\n", True)
        self.guarded("3 4 0\n4 0\n", False)
        self.guarded("3 4 0\n3 0\n", False)
        self.guarded("3 4 0\n-3 4 0\n", False)

    def test_local_binary_does_not_escape_the_guard(self):
        # Under -6, the ternary becomes a binary. It cannot justify
        # that binary after the guard is gone.
        self.guarded("6 7 8 0\n7 8 0\n", False)
        self.guarded("6 7 8 0\n7 8 6 0\n", True)

    def test_guarded_projection_checks_every_premise(self):
        marker = "c wassat projection\n"
        self.guarded(marker + "3 1 0\n3 -1 0\n3 0\n", True)
        self.guarded(marker + "3 5 0\n", False)
        self.guarded("3 4 0\n" + marker + "3 4 5 0\n4 5 0\n", False)
        self.guarded("3 9 0\n", False)

    def test_projection_cannot_transfer_an_assumption(self):
        for mode in ("--guards", "--guards=3"):
            start = "6 7 8 0\nc wassat projection\n6 7 8 0\n"
            self.guarded(start + "7 8 6 0\n", True, mode)
            self.guarded(start + "7 8 0\n", False, mode)
            self.guarded(start + "6 7 0\n", False, mode)

    def test_workers_prove_their_own_unit_before_transferring_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            cnf, proof = Path(tmp) / "test.cnf", Path(tmp) / "test.drat"
            cnf.write_text("p cnf 8 8\n1 2 0\n1 -2 0\n-1 2 0\n-1 -2 0\n"
                           "3 4 0\n3 -4 0\n-3 5 6 0\n-3 5 -6 0\n")
            for pos in range(4):
                rows = ["3 0", "5 0", "1 0", "0"]
                if pos < 3:
                    rows[pos] = "8 0"
                proof.write_text("c wassat projection\n".join(x + "\n" for x in rows))
                result = subprocess.run([self.binary, cnf, proof, "--guards=3"],
                                        text=True, capture_output=True, timeout=10)
                self.assertEqual(result.returncode == 0, pos == 3, result)

    def test_separation_only_removes_propagation(self):
        # Define 5 as 3. Its implication is RUP until the mixed
        # watches are dropped. A fresh 6 makes 5 ineligible for RAT.
        gates = ["5 -3", "-5 3", "6 4"]
        self.replay([], gates + ["-5 3"], True, blocked=False)
        self.replay([], gates + ["c wassat separate 4\n-5 3"], False, blocked=False)
        self.replay([], gates + ["c wassat separate 5\n-5 3"], True, blocked=False)
        self.replay([], gates + ["c wassat separate 4\n-6"], False, blocked=False)

    def test_prefix_uses_only_previously_proved_subsets(self):
        cnf = self.directory / "input.cnf"
        proof = self.directory / "proof.drat"
        # A fourth variable forces a conflict for every assignment to
        # the first three. Omitting the second branch leaves it free.
        rows = product((1, -1), (2, -2), (3, -3), (4, -4))
        cnf.write_text("p cnf 4 16\n" + "".join(" ".join(map(str, r)) + " 0\n" for r in rows))
        for second in ("1 2 0\n", ""):
            proof.write_text("c wassat prefix\n1 2 3 0\n" + second +
                             "1 3 0\n1 0\n2 3 0\n2 0\n3 0\n0\n")
            r = subprocess.run([self.binary, cnf, proof], capture_output=True, text=True, timeout=10)
            self.assertEqual(r.returncode == 0, bool(second), r)
            self.assertEqual("s VERIFIED UNSAT" in r.stdout, bool(second), r)

    def test_subtree_ends_at_a_proved_unit_and_allows_only_fresh_pivots(self):
        cnf = self.directory / "input.cnf"
        proof = self.directory / "proof.drat"
        cnf.write_text("p cnf 2 4\n1 2 0\n-1 2 0\n1 -2 0\n-1 -2 0\n")
        for unit, valid in (("3 0\n", True), ("", False)):
            proof.write_text("-3 1 0\n3 -1 0\nc wassat subtree\n" + unit + "4 0\n0\n")
            r = subprocess.run([self.binary, cnf, proof], capture_output=True, text=True, timeout=10)
            self.assertEqual(r.returncode == 0, valid, r)
        # A discarded opposite occurrence must prevent a later RAT
        # introduction on the same variable.
        cnf.write_text("p cnf 2 1\n1 0\n")
        proof.write_text("3 1 0\nc wassat subtree\n-3 1 0\n1 0\n3 0\n0\n")
        r = subprocess.run([self.binary, cnf, proof], capture_output=True, text=True, timeout=10)
        self.assertIn("unproved clause 3", r.stderr, r)

    def test_projection_comment_cannot_introduce_a_premise(self):
        cnf = self.directory / "input.cnf"
        proof = self.directory / "proof.drat"
        for second in ("1 -2 0\n", ""):
            cnf.write_text(f"p cnf 2 {3 + bool(second)}\n1 2 0\n-1 2 0\n-1 -2 0\n" + second)
            proof.write_text("c wassat projection\n1 0\n0\n")
            r = subprocess.run([self.binary, cnf, proof], capture_output=True, text=True, timeout=10)
            self.assertEqual(r.returncode == 0, bool(second), r)

    def test_tree_keeps_mixed_definitions_but_checks_each_branch(self):
        cnf = self.directory / "input.cnf"
        proof = self.directory / "proof.drat"
        cnf.write_text("p cnf 2 4\n1 2 0\n-1 2 0\n1 -2 0\n-1 -2 0\n")
        # The two branches split on an extension equated to variable 1.
        # With only one implication, the other branch cannot propagate.
        for converse in ("3 -1 0\n", ""):
            proof.write_text("-3 1 0\n" + converse + "c wassat tree\n3 0\n0\n")
            r = subprocess.run([self.binary, cnf, proof], capture_output=True, text=True, timeout=10)
            self.assertEqual(r.returncode == 0, bool(converse), r)
            self.assertEqual("s VERIFIED UNSAT" in r.stdout, bool(converse), r)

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
