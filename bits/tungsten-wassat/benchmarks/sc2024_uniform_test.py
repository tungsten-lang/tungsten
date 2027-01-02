import csv
import gzip
import hashlib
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

    def test_layer_proofs_use_one_separate_build_on_the_joint_gap(self):
        rows = json.loads(uniform.LAYERS.read_text())
        candidate = json.loads(uniform.CANDIDATE.read_text())
        missing = uniform.audit(self.rows).keys() & uniform.gaps(candidate, candidate=True)[0].keys()
        self.assertEqual(uniform.config(build="layers"),
                         dict(uniform.config(), executable_sha256=uniform.LAYERS_RELEASE))
        self.assertEqual(Counter(row["mode"] for row in rows), {"independent-drat": 4, "color-drat": 1, "heavy": 2})
        recovered, = [row for row in rows if "recovered_trial_sha256" in row]
        earlier, = [row for row in json.loads(uniform.CAPACITY.read_text())
                    if row["instanceid"] == recovered["instanceid"]]
        for field in ("input_sha256", "proof_sha256", "proof_bytes"):
            self.assertEqual(recovered[field], earlier[field])
        self.assertNotEqual(recovered["solver_sha256"], earlier["solver_sha256"])
        self.assertTrue(all(row["instanceid"] in missing for row in rows))
        previous, undecided = uniform.gaps(rows, build="layers")
        self.assertEqual((len(previous), len(undecided)), (351, 42))
        with self.assertRaises(ValueError):
            uniform.gaps(rows, candidate=True)
        with self.assertRaises(ValueError):
            uniform.gaps(rows + [self.model], build="layers")
        with self.assertRaises(ValueError):
            uniform.config(candidate=True, build="layers")

    def check_attempts(self, build, targets):
        originals, decisions = uniform.main.audit()
        settings = uniform.config(build=build)
        with uniform.LEDGER.with_name(f"sc2024-{build}-attempts.csv").open() as stream:
            rows = list(csv.DictReader(stream))
        self.assertLessEqual({r["instanceid"] for r in rows}, targets)
        self.assertEqual(len({r["trial_sha256"] for r in rows}), len(rows))
        attempts = Counter()
        latest = {}
        codes = {"timeout": -9, "memory": -9, "disk": -9, "paused": -9, "sleep": -9, "power": -9,
                 "unknown": 0, "no verdict": 1, "memory limit": 1, "verified": 20}
        for r in rows:
            key = r["instanceid"]
            self.assertEqual(decisions[key][0], "unsat")
            self.assertEqual((r["name"], r["input_sha256"]), (originals[key]["name"], originals[key]["input_sha256"]))
            self.assertTrue(uniform.main.SHA256.fullmatch(r["trial_sha256"]))
            self.assertIn(r["sleep"], ("yes", "no"))
            self.assertTrue(0 <= int(r["sampled_bytes"]) <= settings["cap_mib"] * 2**20)
            self.assertEqual(int(r["rc"]), codes[r["outcome"]])
            self.assertGreater(float(r["wall_s"]), 0)
            self.assertEqual(float(r["wall_s"]) >= settings["limit_s"], r["outcome"] == "timeout")
            attempts[key] += 1
            self.assertEqual(int(r["attempt"]), attempts[key])
            # An interrupted repeat must not erase a previous complete run.
            if r["sleep"] == "no" and r["outcome"] in ("timeout", "unknown", "no verdict", "memory limit", "verified"):
                latest[key] = r
        return rows, latest

    def test_candidate_attempts_cover_the_joint_proof_gap(self):
        candidate = json.loads(uniform.CANDIDATE.read_text())
        missing, _ = uniform.gaps(candidate, candidate=True)
        original_gaps = uniform.audit(self.rows)
        baseline = json.loads(uniform.LEDGER.with_name("sc2024-breaks-hall.json").read_text())
        targets = original_gaps.keys() - {r["instanceid"] for r in baseline["trials"]}
        self.assertEqual(len(targets), 22)
        rows, latest = self.check_attempts("candidate", targets)
        self.assertEqual(latest.keys(), targets)

        self.assertEqual(sum(r["sleep"] == "yes" for r in rows), 3)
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

    def test_capacity_proofs_match_uninterrupted_trials(self):
        capacity = json.loads(uniform.CAPACITY.read_text())
        candidate = json.loads(uniform.CANDIDATE.read_text())
        targets = uniform.audit(self.rows).keys() & uniform.gaps(candidate, candidate=True)[0].keys()
        self.assertEqual(len(targets), 20)
        self.assertEqual(uniform.config(build="capacity"),
                         dict(uniform.config(), executable_sha256=uniform.CAPACITY_RELEASE))
        rows, latest = self.check_attempts("capacity", targets)
        self.assertEqual(len({r["instanceid"] for r in rows}), 13)
        self.assertEqual(Counter(r["outcome"] for r in rows),
                         {"timeout": 9, "verified": 2, "memory": 3, "paused": 2})
        self.assertEqual(Counter(r["outcome"] for r in latest.values()), {"timeout": 9, "verified": 2})
        self.assertTrue(all(r["sleep"] == "no" for r in rows))
        verified = {key for key, r in latest.items() if r["outcome"] == "verified"}
        self.assertEqual({row["instanceid"] for row in capacity}, verified)
        previous, undecided = uniform.gaps(capacity, build="capacity")
        self.assertEqual((len(previous), len(undecided)), (358 - len(verified), 42))
        for row in capacity:
            self.assertEqual(row["wall"], float(latest[row["instanceid"]]["wall_s"]))
            self.assertEqual(row["result"], "unsat")
        with self.assertRaisesRegex(ValueError, "build"):
            uniform.gaps(capacity, build="layers")

    def test_layer_attempts_complete_the_joint_gap(self):
        candidate = json.loads(uniform.CANDIDATE.read_text())
        targets = uniform.audit(self.rows).keys() & uniform.gaps(candidate, candidate=True)[0].keys()
        verified = {row["instanceid"] for row in json.loads(uniform.LAYERS.read_text())}
        rows, latest = self.check_attempts("layers", targets - verified)
        self.assertEqual(latest.keys(), targets - verified)
        self.assertTrue(all(r["sleep"] == "no" for r in rows))
        self.assertEqual(Counter(r["outcome"] for r in rows),
                         {"timeout": 10, "no verdict": 3, "memory": 2, "disk": 1})
        self.assertEqual(Counter(r["outcome"] for r in latest.values()), {"timeout": 10, "no verdict": 3})
        for r in rows:
            if r["outcome"] in ("memory", "disk"):
                self.assertEqual(latest[r["instanceid"]]["outcome"], "timeout")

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

    def test_stream_limit_applies_to_archive_and_preserves_historical_runs(self):
        settings = uniform.config(build="stream")
        self.assertEqual(settings["cap_mib"], 65536)
        self.assertEqual(settings["env"]["WASSAT_PROOF_FIRST"], "1")
        for name in uniform.BUILDS.keys() - {"stream"}:
            self.assertEqual(uniform.config(build=name)["cap_mib"], 15360)
        row = dict(self.trimmed, solver_sha256=uniform.STREAM_RELEASE,
                   config_sha256=uniform.manifest_digest(settings), mode="direct",
                   compressed=True, written=16 * 2**30, proof_bytes=80 * 2**30)
        uniform.gaps([row], build="stream")
        for change in (dict(written=64 * 2**30 + 1), dict(compressed=False), dict(mode="heavy"),
                       dict(checker_args=[]), dict(wall=5000)):
            with self.subTest(change=change), self.assertRaises(ValueError):
                uniform.gaps([dict(row, **change)], build="stream")
        with self.assertRaises(ValueError):
            uniform.gaps([row], build="layers")
        with self.assertRaises(ValueError):
            uniform.audit([dict(self.trimmed, mode="direct", compressed=True)])

    def test_direct_archive_requires_all_gzip_members_even_for_large_proofs(self):
        with TemporaryDirectory() as directory:
            folder = Path(directory)
            proof = folder / "proof.drat.gz"
            data = b"1 0\n0\n"
            prefix = gzip.compress(data[:4])
            complete = prefix + gzip.compress(data[4:])
            (folder / "out.gz").write_bytes(gzip.compress(b"c portfolio: direct\ns UNSATISFIABLE\n"))
            (folder / "report").write_text("s VERIFIED\n")
            row = dict(mode="direct", result="unsat", compressed=True, verified="s VERIFIED",
                       output_sha256=uniform.main.digest(folder / "out.gz"),
                       report_sha256=uniform.main.digest(folder / "report"),
                       proof_sha256=hashlib.sha256(data).hexdigest(), proof_bytes=len(data))

            def check(written):
                receipt = dict(row, written=written)
                (folder / "ok.json").write_text(json.dumps(receipt))
                uniform.check_archive(folder, receipt)

            with self.assertRaisesRegex(ValueError, "missing DRAT"):
                check(16 * 2**30)
            proof.write_bytes(prefix)
            with self.assertRaisesRegex(ValueError, "size mismatch"):
                check(len(complete))
            with self.assertRaisesRegex(ValueError, "archive mismatch"):
                check(len(prefix))
            proof.write_bytes(complete)
            check(len(complete))

    def test_stream_ledger_matches_completed_runs_on_the_layer_gaps(self):
        with uniform.LAYERS.with_name("sc2024-layers-attempts.csv").open() as stream:
            targets = {r["instanceid"] for r in csv.DictReader(stream)}
        self.assertEqual(len(targets), 13)
        rows, latest = self.check_attempts("stream", targets)
        self.assertEqual(set(latest), targets)
        self.assertEqual(Counter(r["outcome"] for r in latest.values()),
                         {"verified": 3, "timeout": 9, "memory limit": 1})
        self.assertEqual(Counter(r["outcome"] for r in rows if r["outcome"] in ("sleep", "memory")),
                         {"sleep": 3, "memory": 2})
        limited, = [r for r in latest.values() if r["outcome"] == "memory limit"]
        self.assertGreater(int(limited["sampled_bytes"]), uniform.config()["cap_mib"] * 2**20)
        self.assertTrue(all(r["sleep"] == "yes" for r in rows if r["outcome"] == "sleep"))
        results = json.loads(uniform.STREAM.read_text())
        verified = {key for key, r in latest.items() if r["outcome"] == "verified"}
        self.assertEqual({r["instanceid"] for r in results}, verified)
        for r in results:
            attempt = latest[r["instanceid"]]
            self.assertEqual((r["mode"], r["wall"], r["written"]),
                             ("direct", float(attempt["wall_s"]), int(attempt["sampled_bytes"])))
            if "recovered_trial_sha256" in r:
                self.assertEqual(r["recovered_trial_sha256"], attempt["trial_sha256"])
        previous, undecided = uniform.gaps(results, build="stream")
        self.assertEqual((len(previous), len(undecided)), (358 - len(results), 42))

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
