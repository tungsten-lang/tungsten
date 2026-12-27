import json
import unittest
from collections import Counter
from pathlib import Path
from tempfile import TemporaryDirectory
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
        self.assertEqual(Counter(r["result"] for r in self.rows), {"sat": 152, "unsat": 159})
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

    def test_recovered_proofs_match_interrupted_generation(self):
        recovered = [r for r in self.rows if "recovered_trial_sha256" in r]
        self.assertEqual(Counter(r["mode"] for r in recovered),
                         {"staged": 1, "paired-cover-drat": 2, "heavy": 3})
        with TemporaryDirectory() as folder:
            path = Path(folder) / "trial.json"
            for row in recovered:
                trial = dict(row, result="incomplete")
                for key in ("checker", "checker_sha256", "checker_args", "replay_s",
                            "report_sha256", "verified", "recovered_trial_sha256"):
                    del trial[key]
                path.write_text(json.dumps(trial, indent=2) + "\n")
                uniform.check_generation(path, row)
                for change in (dict(wall=1), dict(proof_sha256="a" * 64), dict(recovered_trial_sha256="b" * 64)):
                    with self.assertRaisesRegex(ValueError, "generation mismatch"):
                        uniform.check_generation(path, dict(row, **change))


if __name__ == "__main__":
    unittest.main()
