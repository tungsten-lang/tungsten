import json
import unittest
from collections import Counter
from unittest.mock import patch

import sc2024_uniform as uniform


class UniformTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rows = json.loads(uniform.LEDGER.read_text())
        cls.model = next(r for r in cls.rows if r["mode"] == "model")
        cls.packed = next(r for r in cls.rows if r.get("compressed"))
        cls.trimmed = next(r for r in cls.rows if r["checker"] == "drat-trim")

    def test_only_new_results_count(self):
        missing = uniform.audit(self.rows)
        self.assertEqual(len(self.rows) + len(missing), 358)
        self.assertEqual(len(uniform.audit([])), 358)
        self.assertEqual(Counter(r["result"] for r in self.rows), {"sat": 96, "unsat": 97})
        self.assertIn(self.model["instanceid"], uniform.audit([self.packed]))

    def test_incompatible_trials(self):
        for r in (self.model, self.packed):
            mutations = dict(input_sha256="", rc=0, config_sha256="", solver_sha256="", wall=5000,
                             output_sha256="", replay_s=float("nan"), checker_args=["-S"],
                             checker_sha256="", report_sha256="", instanceid="other")
            for k, v in mutations.items():
                with self.subTest(k=k, mode=r["mode"]), self.assertRaises(ValueError):
                    uniform.audit([dict(r, **{k: v})])
        with self.assertRaisesRegex(ValueError, "duplicate"):
            uniform.audit([self.model, self.model])

    def test_reject_non_drat_and_mismatched_checkers(self):
        for row in (self.trimmed, self.packed):
            for change in (dict(verified="s UNKNOWN"), dict(proof_bytes=0), dict(proof_sha256=""),
                           dict(mode="demands"), dict(written=0), dict(compressed=not row["compressed"]),
                           dict(checker_sha256=self.model["checker_sha256"])):
                with self.subTest(change=change), self.assertRaises(ValueError):
                    uniform.audit([dict(row, **change)])
        with self.assertRaises(ValueError):
            uniform.audit([dict(self.model, verified="1 1 1")])

    def test_pin_even_a_single_configuration_change(self):
        with patch.object(uniform, "CONFIG_HASH", "a" * 64), self.assertRaises(ValueError):
            uniform.config()


if __name__ == "__main__":
    unittest.main()
