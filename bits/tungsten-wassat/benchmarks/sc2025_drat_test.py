"""Integrity checks for the direct-proof ledger."""

import csv
import gzip
import hashlib
from pathlib import Path
import tempfile
import unittest

import sc2025_drat as drat


class DirectProofTest(unittest.TestCase):
    def setUp(self):
        self.rows = drat.audit()
        self.row = next(r for r in self.rows if r["status"] == "verified")

    def test_exact_unsat_set(self):
        self.assertEqual(len(self.rows), 216)
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "ledger.csv"
            for bad in (self.rows[1:], self.rows[1:] + self.rows[1:2]):
                with path.open("w", newline="") as f:
                    writer = csv.DictWriter(f, fieldnames=drat.FIELDS)
                    writer.writeheader()
                    writer.writerows(bad)
                with self.assertRaises(ValueError):
                    drat.audit(path)

    def test_verified_requirements(self):
        for key, value in (("wall_s", "5000"), ("wall_s", "nan"), ("check_s", "inf"),
                           ("generated", "0"), ("proof_sha256", ""), ("checker", "decision"),
                           ("proof_bytes", "0"), ("mode", "fast"), ("env", '{"HINT":"1"}'),
                           ("status", "unverified")):
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                drat.validate({**self.row, key: value})

    def test_separate_checker_budget(self):
        drat.validate({**self.row, "wall_s": "4999.99", "check_s": "6000"})

    def test_mode_specific_settings(self):
        case = {**self.row, "mode": "comparisons", "env": '{"WASSAT_SAVED_POS":"0"}'}
        drat.validate(case)
        with self.assertRaises(ValueError):
            drat.validate({**case, "mode": "drat"})

    def test_archive_digest_uses_original_bytes(self):
        proof = b"0\n"
        row = {**self.row, "proof_bytes": str(len(proof)),
               "proof_sha256": hashlib.sha256(proof).hexdigest()}
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / (row["instanceid"] + ".drat.gz")
            path.write_bytes(gzip.compress(proof))
            drat.check_archive(row, path.parent)
            path.write_bytes(gzip.compress(b"1\n"))
            with self.assertRaises(ValueError):
                drat.check_archive(row, path.parent)


if __name__ == "__main__":
    unittest.main()
