import csv
import gzip
import hashlib
import json
import tempfile
import unittest
from decimal import Decimal
from pathlib import Path

import sc2024_retry as ledger


class RetryAuditTest(unittest.TestCase):
    def test_counts_liveness_generation_and_replay_separately(self):
        with ledger.LIVENESS.open(newline="") as stream:
            rows = list(csv.DictReader(stream))
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "cases.csv"

            def write(cases):
                with path.open("w", newline="") as stream:
                    writer = csv.DictWriter(stream, fieldnames=rows[0])
                    writer.writeheader()
                    writer.writerows(cases)

            write([{**r, "generation_s": "0.1", "replay_s": "2"} for r in reversed(rows)])
            self.assertEqual(ledger.liveness_times(path), (Decimal("1.4"), Decimal("28")))
            for cases in (rows[:-1], rows + rows[:1]):
                write(cases)
                with self.assertRaises(ValueError):
                    ledger.liveness_times(path)
            for key, value in (("condition", "exact"), ("generation_s", "NaN"), ("generation_s", ""), ("replay_s", "0"),
                               ("mode", " "), ("additions", "0"), ("additions", "1.5"), ("rat_steps", "-1"),
                               ("rat_steps", str(int(rows[0]["additions"]) + 1)),
                               ("query_sha256", ""), ("additions_sha256", "bad")):
                write([{**rows[0], key: value}, *rows[1:]])
                with self.subTest(key=key), self.assertRaises(ValueError):
                    ledger.liveness_times(path)

    def test_rejects_missing_duplicate_late_and_unverified_decisions(self):
        rows, decisions, remaining = ledger.audit()
        self.assertEqual(len(decisions) + len(remaining), 5)
        self.assertFalse(decisions.keys() & remaining.keys())
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "retry.json"
            for tag, patch in (
                ("chunk81", {"proof_sha256": ""}),
                ("chunk81", {"rc": 10}),
                ("chunk81", {"check": {}}),
                ("schur136", {"check": {"checker": "other"}}),
                ("schur136", {"wall": 5000}),
                ("schur136", {"input_sha256": "0" * 64}),
                ("grouped20", {"wall": 5000}),
                ("grouped20", {"groups": 728}),
                ("grouped20", {"trace_sha256": ""}),
                ("grouped20", {"args": ["slots", "500000"]}),
                ("grouped20", {"env": {}}),
                ("grouped20", {"drat": True}),
                ("proof81", {"wall": float("nan")}),
            ):
                changed = [{**r, **patch} if r["trial"] == tag else r for r in rows]
                path.write_text(json.dumps(changed))
                with self.subTest(tag=tag, patch=patch), self.assertRaises(ValueError):
                    ledger.audit(path)
            for key, value in (("cases_sha256", "0" * 64), ("checker_sha256", ""), ("seconds", 1)):
                changed = json.loads(json.dumps(rows))
                next(r for r in changed if r["trial"] == "grouped20")["check"][key] = value
                path.write_text(json.dumps(changed))
                with self.subTest(key=key), self.assertRaises(ValueError):
                    ledger.audit(path)
            for key in ("witness_sha256", "checker_sha256", "report_sha256"):
                changed = json.loads(json.dumps(rows))
                guarded = next(r for r in changed if r["trial"] == "guarded11")
                del guarded["check"][key]
                path.write_text(json.dumps(changed))
                with self.subTest(key=key), self.assertRaises(ValueError):
                    ledger.audit(path)
            for changed in (rows[:-1], rows + rows[:1]):
                path.write_text(json.dumps(changed))
                with self.assertRaises(ValueError):
                    ledger.audit(path)

    def test_rejects_missing_or_repeated_group_in_trace(self):
        # Coefficients of (1 + x + x^2)^6, in order of survivor count.
        counts = [1, 6, 21, 50, 90, 126, 141, 126, 90, 50, 21, 6, 1]
        trace = "".join(f"c prof rank count={k} path={i}/{n}\n"
                        f"c prof rank step={k} probes=1 checks=9 proved=10 conflicts=1\n"
                        for k, n in enumerate(counts) for i in range(1, n + 1))
        row = dict(groups=729, conflicts=729, root_conflicts=0)
        ledger.check_grouped_trace(trace, row)
        for bad in (trace.replace("path=2/6", "path=1/6", 1), trace.replace("checks=9", "checks=8", 1),
                    trace.replace("conflicts=1", "conflicts=2", 1)):
            with self.assertRaises(ValueError):
                ledger.check_grouped_trace(bad, row)

    def test_compressed_and_plain_proof_have_the_same_identity(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "proof.drat"
            data = b"1 0\n0\n"
            expected = hashlib.sha256(data).hexdigest()
            path.with_suffix(".drat.gz").write_bytes(gzip.compress(data))
            self.assertEqual(ledger.digest(path), expected)
            path.write_bytes(data)
            self.assertEqual(ledger.digest(path), expected)


if __name__ == "__main__":
    unittest.main()
