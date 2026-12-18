"""Exercise the optional affine driver without downloading benchmark data."""

import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import arithmetic as fp
from recover import layout, pair


class Arithmetic(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        work = TemporaryDirectory()
        cls.addClassCleanup(work.cleanup)
        cls.work = Path(work.name)
        cls.path = cls.work / "source.smt2"
        # The combination (1/4, 1/2, 1/4) cancels both inputs.
        rows = [
            ([(0, 1 << 23, 0, 0), (1, 1 << 23, -1, 0)], (0xBE800000, True)),
            ([(0, 1 << 23, 0, 1), (1, 1 << 23, -1, 0)], (0xBE800000, True)),
            ([(0, 1 << 23, 0, 0), (1, 3 << 22, 0, 1)], (0xBE800000, True)),
        ]
        fp.synthesize(cls.path, 2, rows)
        cls.source = cls.path.read_text()

    def run_check(self, source):
        self.path.write_text(source)
        return subprocess.run(
            [sys.executable, Path(fp.__file__).resolve()],
            check=False,
            cwd=self.work,
            text=True,
            capture_output=True,
        )

    def test_contradiction(self):
        result = self.run_check(self.source)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("bound 1/4", result.stdout)

    def test_ignore_status(self):
        changed = self.source.replace(
            "(set-logic QF_BV)", "(set-logic QF_BV)\n(set-info :status sat)"
        )
        self.assertIn("bound 1/4", self.run_check(changed).stdout)

    def test_bad_multiplication(self):
        self.assertNotEqual(
            self.run_check(self.source.replace("(bvmul ", "(bvadd ", 1)).returncode, 0
        )

    def test_feasible_rhs(self):
        # The origin satisfies all rows after reversing the RHS sign.
        changed = self.source.replace(str(0xBE800000), str(0x3E800000))
        self.assertNotEqual(changed, self.source)
        self.assertNotEqual(self.run_check(changed).returncode, 0)

    def test_wrong_rounding(self):
        self.assertNotEqual(
            self.run_check(
                self.source.replace("extract 23 23", "extract 22 22", 1)
            ).returncode,
            0,
        )

    def test_index_ranges(self):
        p = layout(3, 5, 0)
        self.assertEqual(
            sorted(i for a, w in p.values() for i in range(a, a + w)),
            list(range(3 * (32 + 5 * 322))),
        )

    def test_duplicate_pin(self):
        with self.assertRaises(ValueError):
            pair({"x": (0, 2)}, "PIN x 2 7 7")
