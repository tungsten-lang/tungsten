import csv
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
        self.assertEqual(Counter(r["result"] for r in self.rows), {"sat": 152, "unsat": 180})
        self.assertIn(self.model["instanceid"], uniform.audit([self.packed]))

    def test_full_track_includes_inputs_without_a_wassat_decision(self):
        corpus, decisions = uniform.main.audit()
        checked = {r["instanceid"] for r in self.rows}
        previous, undecided = uniform.gaps(self.rows)
        self.assertEqual((len(checked), len(previous), len(undecided)), (332, 26, 42))
        self.assertEqual(previous.keys(), decisions.keys() - checked)
        self.assertEqual(undecided.keys(), corpus.keys() - decisions.keys())
        self.assertEqual(checked | previous.keys() | undecided.keys(), corpus.keys())
        self.assertEqual(uniform.gaps([])[1], undecided)
        with self.assertRaisesRegex(ValueError, "ineligible"):
            uniform.gaps([dict(self.model, instanceid=next(iter(undecided)))])

    def test_additional_proofs_stay_separate_from_the_pinned_build(self):
        ledger = json.loads(uniform.LEDGER.with_name("sc2024-breaks-hall.json").read_text())
        self.assertEqual(ledger["base_config_sha256"], uniform.CONFIG_HASH)
        trials = ledger["trials"]
        self.assertEqual(Counter(r["mode"] for r in trials), {"hall-drat": 1, "roster-drat": 3})
        self.assertEqual(len({r["instanceid"] for r in trials}), len(trials))
        release, = {r["solver_sha256"] for r in trials}
        self.assertEqual(release, uniform.CANDIDATE_RELEASE)
        self.assertNotEqual(release, uniform.config()["executable_sha256"])
        originals, _ = uniform.main.audit()
        candidate = {r["instanceid"]: r for r in json.loads(uniform.CANDIDATE.read_text())}
        for trial in trials:
            key = trial["instanceid"]
            self.assertEqual(trial["name"], originals[key]["name"])
            self.assertEqual(trial["limit_s"], 30)
            self.assertTrue(0 < trial["wall"] < trial["limit_s"] and trial["replay_s"] > 0)
            for field in ("input_sha256", "solver_sha256", "mode", "rc", "proof_sha256",
                          "proof_bytes", "checker_sha256", "verified"):
                self.assertEqual(trial[field], candidate[key][field])
            for field in ("checker", "checker_args"):
                self.assertEqual(ledger[field], candidate[key][field])

    def test_candidate_requires_fresh_measurements_with_its_own_manifest(self):
        rows = json.loads(uniform.CANDIDATE.read_text())
        self.assertEqual(uniform.config(candidate=True),
                         dict(uniform.config(), executable_sha256=uniform.CANDIDATE_RELEASE))
        self.assertEqual(uniform.manifest_digest(uniform.config()), uniform.CONFIG_HASH)
        self.assertEqual(Counter(r["result"] for r in rows), {"sat": 43, "unsat": 35})
        previous, undecided = uniform.gaps(rows, candidate=True)
        self.assertEqual((len(previous), len(undecided)), (280, 42))
        self.assertEqual(len(set(previous) & set(uniform.audit(self.rows))), 20)
        with self.assertRaisesRegex(ValueError, "build"):
            uniform.gaps([self.model], candidate=True)
        with self.assertRaisesRegex(ValueError, "build"):
            uniform.audit([rows[0]])
        with self.assertRaisesRegex(ValueError, "build"):
            uniform.gaps([dict(rows[0], config_sha256=uniform.CONFIG_HASH)], candidate=True)

    def test_candidate_attempts_cover_the_joint_proof_gap(self):
        candidate = json.loads(uniform.CANDIDATE.read_text())
        missing, _ = uniform.gaps(candidate, candidate=True)
        original_gaps = uniform.audit(self.rows)
        baseline = json.loads(uniform.LEDGER.with_name("sc2024-breaks-hall.json").read_text())
        targets = original_gaps.keys() - {r["instanceid"] for r in baseline["trials"]}
        self.assertEqual(len(targets), 22)
        originals, decisions = uniform.main.audit()
        settings = uniform.config(candidate=True)
        with uniform.LEDGER.with_name("sc2024-candidate-attempts.csv").open() as stream:
            rows = list(csv.DictReader(stream))
        self.assertEqual({r["instanceid"] for r in rows}, targets)
        self.assertEqual(len({r["trial_sha256"] for r in rows}), len(rows))
        attempts = Counter()
        latest = {}
        codes = {"timeout": -9, "memory": -9, "disk": -9, "unknown": 0, "no verdict": 1, "verified": 20}
        for r in rows:
            key = r["instanceid"]
            self.assertEqual(decisions[key][0], "unsat")
            self.assertEqual((r["name"], r["input_sha256"]), (original_gaps[key], originals[key]["input_sha256"]))
            self.assertTrue(uniform.main.SHA256.fullmatch(r["trial_sha256"]))
            self.assertIn(r["sleep"], ("yes", "no"))
            self.assertTrue(0 <= int(r["sampled_bytes"]) <= settings["cap_mib"] * 2**20)
            self.assertEqual(int(r["rc"]), codes[r["outcome"]])
            self.assertGreater(float(r["wall_s"]), 0)
            self.assertEqual(float(r["wall_s"]) >= settings["limit_s"], r["outcome"] == "timeout")
            attempts[key] += 1
            self.assertEqual(int(r["attempt"]), attempts[key])
            # An interrupted repeat must not erase a previous complete run.
            if r["sleep"] == "no" and r["outcome"] not in ("memory", "disk"):
                latest[key] = r

        self.assertEqual(sum(r["sleep"] == "yes" for r in rows), 3)
        self.assertEqual(latest.keys(), targets)
        self.assertEqual(Counter(r["outcome"] for r in rows),
                         {"timeout": 16, "unknown": 6, "memory": 9, "disk": 1, "no verdict": 2, "verified": 2})
        self.assertEqual(Counter(r["outcome"] for r in latest.values()),
                         {"timeout": 14, "unknown": 4, "no verdict": 2, "verified": 2})
        verified = {key for key, r in latest.items() if r["outcome"] == "verified"}
        self.assertEqual(targets - verified, original_gaps.keys() & missing.keys())
        for row in candidate:
            if row["instanceid"] in verified:
                trial = latest[row["instanceid"]]
                self.assertEqual(float(trial["wall_s"]), row["wall"])
                self.assertEqual(row["result"], "unsat")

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
                         {"staged": 1, "paired-cover-drat": 2, "heavy": 5})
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
