import csv
import gzip
import hashlib
import tempfile
import unittest
from pathlib import Path

import sc2024_long as ledger


class LongAuditTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rows, cls.decisions = ledger.audit()
        cls.original = {r["instanceid"]: r for r in ledger.baseline()}

    def test_verification_records(self):
        for kind, change in (
                ("model", {"evidence_sha256": ""}),
                ("model", {"result": "unsat"}),
                ("model", {"seconds": "nan"}),
                ("drat", {"generation_s": "5000"}),
                ("drat", {"evidence": "published"}),
                ("drat", {"proof_solver_sha256": ""}),
                ("drat", {"generator": "other"}),
                ("drat", {"checker_sha256": "a" * 64}),
                ("project", {"replay_s": "inf"}),
                ("project", {"evidence": "drat"}),
                ("forks", {"checker": "check_box_plan"}),
                ("board", {"lane": "edge_cover_tree"}),
                ("network", {"solver_sha256": "0" * 64}),
                ("ordered", {"generator": "project"}),
                ("", {"evidence": "published"})):
            row = next(r for r in self.rows if r["evidence"] == kind)
            with self.subTest(kind=kind, change=change), self.assertRaises(ValueError):
                ledger.validate({**row, **change}, self.original[row["instanceid"]])

    def test_compressed_proof_uses_the_original_digest(self):
        with tempfile.TemporaryDirectory() as folder:
            proof = Path(folder) / "case.drat"
            packed = proof.with_suffix(".drat.gz")
            data = b"-1 0\n0\n"
            packed.write_bytes(gzip.compress(data))
            self.assertEqual(ledger.evidence_digest(proof), hashlib.sha256(data).hexdigest())
            proof.write_bytes(b"0\n")
            self.assertEqual(ledger.evidence_digest(proof), hashlib.sha256(b"0\n").hexdigest())
            proof.unlink()
            packed.write_bytes(packed.read_bytes()[:-1])
            with self.assertRaises(EOFError):
                ledger.evidence_digest(proof)

    def test_trial_set(self):
        row = next(iter(self.decisions.values()))
        original = next(r for r in self.original.values() if r["verdict"] == "sat")
        foreign = {**row, **{k: original[k] for k in ledger.FIELDS[:3]}}
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "trials.csv"
            for rows in (self.rows + [row], self.rows + [foreign],
                         [r for r in self.rows if r["instanceid"] != row["instanceid"]]):
                with path.open("w", newline="") as stream:
                    writer = csv.DictWriter(stream, fieldnames=ledger.FIELDS)
                    writer.writeheader()
                    writer.writerows(rows)
                with self.assertRaises(ValueError):
                    ledger.audit(path)


if __name__ == "__main__":
    unittest.main()
