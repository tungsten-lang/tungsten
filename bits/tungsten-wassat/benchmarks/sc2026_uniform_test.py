#!/usr/bin/env python3
"""Offline tests for the single-configuration harness."""
from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import sc2026_uniform as uniform


class UniformTest(unittest.TestCase):
    def setUp(self):
        self.field = {"a": {"verdict": "sat"}, "b": {"verdict": "unsat"},
                      "c": {"verdict": "unknown"}}
        self.evidence = {"c": {"checked_status": "unsat", "verification": "cover"}}
        self.rows = [dict(solverid="same", instanceid=k, runtime="1.25",
                          vresult=status.split("-")[0], status=status,
                          score="10000.0" if k == "c" else "1.25")
                     for k, status in zip("abc", ("sat", "unsat", "unsat-unverified"))]

    def check(self, rows):
        return uniform.check_rows(rows, self.field, self.evidence, "same")

    def test_requires_all_inputs_once_with_the_same_configuration(self):
        self.assertEqual(sum(self.check(self.rows).values()), 3)
        for rows in (self.rows[1:], self.rows + self.rows[:1],
                     [dict(self.rows[0], solverid="other"), *self.rows[1:]]):
            with self.assertRaises(ValueError):
                self.check(rows)

    def test_checks_the_actual_elapsed_time(self):
        for elapsed in ("5000", "5001", "-1", "NaN", "inf"):
            with self.assertRaises(ValueError):
                self.check([dict(self.rows[0], runtime=elapsed, score=elapsed), *self.rows[1:]])

    def test_keeps_unverified_status_and_requires_independent_evidence(self):
        for change in ({"status": "unsat"}, {"score": "1.25"}, {"status": "wrong"}):
            with self.assertRaises(ValueError):
                self.check([*self.rows[:-1], dict(self.rows[-1], **change)])
        self.evidence["c"]["verification"] = ""
        with self.assertRaises(ValueError):
            self.check(self.rows)

    def test_full_harness_and_fingerprint(self):
        with tempfile.TemporaryDirectory() as tmp, patch.dict(
                os.environ, WASSAT_SEQUENTIAL="1", WASSAT_PROJECT_HINTS="inherited.txt"):
            root = Path(tmp)
            solver = root / "demo"
            solver.write_text(
                '#!/bin/sh\n'
                'test "$WASSAT_LONG_SEARCH" = 1 && test -z "$WASSAT_SEQUENTIAL" || exit 1\n'
                'test -z "$WASSAT_PROJECT_HINTS" || exit 1\n'
                'test "$2" = --fast && test "$#" = 2 || exit 1\n'
                'echo "s SATISFIABLE"\necho "v 1 0"\nexit 10\n')
            solver.chmod(0o700)
            (root / "demo.cnf").write_text("p cnf 1 1\n1 0\n")
            (root / "index.json").write_text(json.dumps({"demo": {"hash": "a", "verdict": "sat"}}))
            output = root / "run.csv"
            args = SimpleNamespace(solver=solver, dir=root, output=output, order=None, jobs=1,
                                   audit=output, hints=None)
            with patch.object(uniform.sc2026, "published", return_value={"a": self.field["a"]}), \
                    patch.object(uniform.sc2026, "audit_coverage"), redirect_stdout(io.StringIO()):
                uniform.run(args)
                self.assertIn("# hints_sha256=none\n", output.read_text())
                uniform.audit(args)
                solver.write_text("changed")
                with self.assertRaisesRegex(ValueError, "binary changed"):
                    uniform.audit(args)
                output.write_text(output.read_text().replace("timeout=5000", "timeout=5001"))
                with self.assertRaisesRegex(ValueError, "time limit"):
                    uniform.audit(args)


if __name__ == "__main__":
    unittest.main()
