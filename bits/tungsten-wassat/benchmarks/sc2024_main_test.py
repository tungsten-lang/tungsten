import gzip
import hashlib
import json
import tempfile
import unittest
from collections import Counter
from pathlib import Path

import sc2024_main as main


class MainTrackTest(unittest.TestCase):
    def test_accounts_for_initial_exclusions_and_published_only_results(self):
        corpus, decisions = main.audit()
        self.assertEqual(len(corpus), 400)
        self.assertEqual(Counter(v for v, _ in decisions.values()), {"sat": 152, "unsat": 206})
        replays = json.loads(main.CHECKS.read_text())
        self.assertEqual(Counter(row["mode"] for row in replays),
                         {"closure-drat": 9, "obligation-drat": 6, "bva-drat": 1, "demands": 8,
                          "regular": 1, "domains": 1, "domain-tree": 1, "tseitin": 2})
        self.assertEqual(sum(e == "published" for _, e in decisions.values()), 0)
        excluded = {h for h, row in corpus.items() if row["verdict"] == "excluded"}
        self.assertEqual(excluded & decisions.keys(), {h for h, _ in main.TRIALS.values()})
        self.assertEqual(len(corpus.keys() - decisions.keys()), 42)
        for h, row in corpus.items():
            if row["lane"] == "obligation_cover":
                self.assertIn(decisions[h][1], ("drat", "obligation-drat"))

    def test_direct_proofs_only_upgrade_published_unsat(self):
        _, before = main.audit(direct=None)
        corpus, after = main.audit()
        rows = json.loads(main.DIRECT.read_text())
        self.assertEqual(sum(e == "published" for _, e in before.values()), 64)
        self.assertEqual(Counter(r["mode"] for r in rows),
                         {"paired-cover-drat": 20, "scout": 13, "obligation-drat": 6, "heavy": 5, "mdd-drat": 5,
                          "staged": 5, "cases-drat": 2, "crossing-drat": 2, "mux-drat": 2,
                          "local-drat": 1, "rank-drat": 1, "sum-drat": 1,
                          "transition-drat": 1})
        self.assertEqual(before.keys(), after.keys())
        self.assertEqual({h for h in after if before[h] != after[h]}, {r["instanceid"] for r in rows})
        for row in rows:
            h = row["instanceid"]
            self.assertEqual(before[h], ("unsat", "published"))
            self.assertEqual(after[h], ("unsat", "drat"))
            bad = dict(instanceid="", input_sha256="", wall=row["limit_s"], limit_s=5001, size=0, rc=0,
                       env={}, mode="raw", trial="..", solver_sha256="", verified="s UNKNOWN",
                       checker_sha256="", checker_args=["-S"], replay_s=float("nan"), reason="resource",
                       report_sha256="", proof_sha256="", stdout_sha256="", cap_mib=0,
                       gzip_size=row["cap_mib"] * 2**20 + 1)
            for key, value in bad.items():
                with self.subTest(mode=row["mode"], field=key), self.assertRaises(ValueError):
                    main.validate_direct({**row, key: value}, corpus[h])
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "duplicate.json"
            path.write_text(json.dumps(rows + rows[:1]))
            with self.assertRaisesRegex(ValueError, "duplicate"):
                main.audit(direct=path)

    def test_direct_stream_limits_and_replay(self):
        corpus, _ = main.audit()
        rows = json.loads(main.DIRECT.read_text())
        row = next(r for r in rows if r["mode"] == "paired-cover-drat")
        original = corpus[row["instanceid"]]
        # Only the compressed bytes must fit the solver's file limit.
        cap = (row["gzip_size"] + 2**20 - 1) // 2**20
        self.assertLess(cap * 2**20, row["size"])
        main.validate_direct(dict(row, cap_mib=cap), original)
        with self.assertRaises(ValueError):
            main.validate_direct(dict(row, cap_mib=cap-1), original)
        with self.assertRaises(ValueError):
            main.validate_direct({k: v for k, v in row.items() if k != "gzip_size"}, original)
        with self.assertRaises(ValueError):
            main.validate_direct(row, {**original, "family": "argumentation"})
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            trial = folder / row["trial"]
            trial.mkdir()
            out = b"s UNSATISFIABLE\n"
            report = (row["verified"] + "\n").encode()
            proof = b"0\n"
            packed = gzip.compress(proof)
            (trial / "out").write_bytes(out)
            (trial / "report").write_bytes(report)
            (folder / "proof.drat.gz").write_bytes(packed)
            record = dict(row, size=len(proof), gzip_size=len(packed), proof_sha256=hashlib.sha256(proof).hexdigest(),
                          stdout_sha256=hashlib.sha256(out).hexdigest(), report_sha256=hashlib.sha256(report).hexdigest())
            (folder / "ok.json").write_text(json.dumps(record))
            main.check_direct_archive(folder, record)
            (folder / "proof.drat.gz").write_bytes(packed + gzip.compress(b""))
            with self.assertRaisesRegex(ValueError, "compressed DRAT size"):
                main.check_direct_archive(folder, record)

    def test_verification_cannot_create_or_replace_a_decision(self):
        corpus, decisions = main.audit()
        checks = json.loads(main.CHECKS.read_text())
        missing = next(iter(corpus.keys() - decisions.keys()))
        sat = next(h for h, (result, _) in decisions.items() if result == "sat")
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "checks.json"
            for h in (checks[0]["instanceid"], missing, sat):
                path.write_text(json.dumps(checks + [{**checks[0], "instanceid": h}]))
                with self.assertRaisesRegex(ValueError, "duplicate replay"):
                    main.audit(checks=path)

    def test_replay_requires_original_formula_and_verified_evidence(self):
        corpus, _ = main.audit()
        for row in json.loads(main.CHECKS.read_text()):
            bad = dict(input_sha256="0"*64, mode="", checker="", trial="..", verified="s UNKNOWN",
                       report_sha256="0"*64, checker_sha256="", replay_s=float("nan"))
            if "solver_sha256" in row:
                bad.update(solver_sha256="", env={}, evidence_sha256="", generation_s=5000, size=0)
            elif row["mode"] == "domain-tree":
                bad.update(solver_sha256=main.TABLE, generation_s=5000, size=row["size"]+1)
            else:
                bad.update(generation_s=1)
            if "raw_sha256" in row:
                bad.update(raw_sha256="")
            for key, value in bad.items():
                with self.subTest(mode=row["mode"], field=key), self.assertRaises(ValueError):
                    main.validate_replay({**row, key: value}, corpus[row["instanceid"]])

    def test_archive_filters_only_deletions(self):
        row = next(r for r in json.loads(main.CHECKS.read_text()) if r["mode"] == "bva-drat")
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            trial = path / row["trial"]
            trial.mkdir()
            (trial / "out").write_text("s UNSATISFIABLE\n")
            (trial / "report").write_text(row["verified"] + "\n")
            original = b"1 0\nd 2 0\n0\n"
            (path / "raw.gz").write_bytes(gzip.compress(original))
            row["raw_sha256"] = hashlib.sha256(original).hexdigest()
            for proof in (b"1 0\n0\n", b"0\n"):
                (path / "evidence.gz").write_bytes(gzip.compress(proof))
                row.update(size=len(proof), evidence_sha256=hashlib.sha256(proof).hexdigest())
                (path / "ok.json").write_text(json.dumps(row))
                if proof == b"0\n":
                    with self.assertRaisesRegex(ValueError, "deletion filtering"):
                        main.check_replay_archive(path, row)
                else:
                    main.check_replay_archive(path, row)

    def test_rejects_omissions_duplicates_and_wrong_inputs(self):
        rows = json.loads(main.REVIEW.read_text())
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "review.json"
            for changed in (rows[:-1], rows + rows[:1], [{**rows[0], "instanceid": rows[1]["instanceid"]}, *rows[1:]]):
                path.write_text(json.dumps(changed))
                with self.assertRaises(ValueError):
                    main.audit(path)

    def test_rejects_late_or_unverified_trials(self):
        corpus, _ = main.audit()
        for row in json.loads(main.REVIEW.read_text()):
            invalid = dict(wall=5000, seconds=5001, rc=0, env={}, args=[], binary_sha256="", input_sha256="",
                           checker_sha256="", stdout_sha256="", result="unknown")
            if row["result"] == "unsat":
                invalid.update(proof_sha256="", replay_s=float("nan"), report_sha256="")
            for key, value in invalid.items():
                with self.subTest(trial=row["trial"], field=key), self.assertRaises(ValueError):
                    main.validate({**row, key: value}, corpus[row["instanceid"]])


if __name__ == "__main__":
    unittest.main()
