"""Focused tests for the fixed SC2025 entry and its result accounting."""
import gzip
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import sc2025_entry
import sc2025_uniform


class EntryTest(unittest.TestCase):
    def test_standalone_executes_the_solver_with_no_helpers_or_overrides(self):
        with tempfile.TemporaryDirectory() as root:
            binary = Path(root).resolve() / "my-wassat"
            binary.write_bytes(b"test build")
            cnf = binary.parent / "example.cnf"
            manifest = dict(flags=["--fast", "--sequential"], timeout=5000,
                            env=sc2025_uniform.configuration(),
                            hashes={sc2025_uniform.STANDALONE: sc2025_uniform.sha(binary)})
            sc2025_uniform.check_manifest(manifest, standalone=True)
            with patch.dict("os.environ", {"WASSAT": str(binary), "AFFINE_EXPORTER": "export",
                                           "WASSAT_FLOAT_BOUND": "0"}, clear=True), patch("os.execve") as run:
                sc2025_uniform.replay(cnf, manifest, standalone=True)
                run.assert_called_once_with(binary, [str(binary), str(cnf), "--fast", "--sequential"],
                                            manifest["env"])
                binary.write_bytes(b"changed")
                with self.assertRaisesRegex(ValueError, "build"):
                    sc2025_uniform.replay(cnf, manifest, standalone=True)
            manifest["hashes"]["stp_simple"] = "1" * 64
            with self.assertRaisesRegex(ValueError, "standalone"):
                sc2025_uniform.check_manifest(manifest, standalone=True)

    def test_prefix_requires_two_complete_linked_conjunctions(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "arbitrary-name"
            gates = "c test\np cnf 5 6\n1 -2 -3 0\n-1 3 0\n-1 2 0\n2 -4 -5 0\n-2 4 0\n-2 5 0\n"
            path.write_text(gates)
            self.assertTrue(sc2025_entry.product_candidate(path))
            for src in ("", gates[:-7], gates.replace("-1 3", "-1 2"),
                        gates.replace("1 -2", "1 -4").replace("-1 2", "-1 4"),
                        gates.replace("-2 5", "bad")):
                path.write_text(src)
                self.assertFalse(sc2025_entry.product_candidate(path))

    def test_failed_comparison_cannot_report_unsat(self):
        with patch.dict("os.environ", {"AFFINE_CIRCUIT": "", "AFFINE_CHECKER": "",
                                       "AFFINE_EXPORTER": ""}), patch("subprocess.run") as run:
            for code, out in ((0, b""), (1, b"Affine miter UNSAT in 10 seconds\n"),
                              (0, b"inconclusive\n")):
                run.return_value = subprocess.CompletedProcess([], code, out)
                with patch("sys.stderr"):
                    self.assertFalse(sc2025_entry.compare(Path("test.cnf"), "solver"))


class LedgerTest(unittest.TestCase):
    def setUp(self):
        self.row = dict(instanceid="one", name="test", verdict="sat", exit="10",
                        output_sha256="f" * 64, wall_s="4999.999",
                        manifest_sha256="a" * 64, lane="adaptive_walk")

    def check_rows(self, rows):
        return sc2025_uniform.audit(rows, [self.row], "a" * 64)

    def test_limits_identity_and_verdict(self):
        counts, longest = self.check_rows([self.row])
        self.assertEqual(counts["sat"], 1)
        self.assertEqual(longest, (4999.999, "test"))
        for change in (dict(wall_s="5000"), dict(wall_s="nan"), dict(verdict="unsat"),
                       dict(exit="20"), dict(output_sha256=""), dict(manifest_sha256="b" * 64),
                       dict(lane="affine_miter"), dict(instanceid="other")):
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.check_rows([{**self.row, **change}])
        for rows in ([], [self.row, self.row]):
            with self.assertRaises(ValueError):
                self.check_rows(rows)

    def test_distinct_assisted_count(self):
        self.row.update(verdict="unsat", exit="20", lane="affine_miter")
        counts, _ = self.check_rows([self.row])
        self.assertEqual(counts, {"unsat": 1, "assisted": 1})
        with self.assertRaisesRegex(ValueError, "assisted"):
            sc2025_uniform.audit([self.row], [self.row], "a" * 64, standalone=True)
        self.row.update(lane="float_bound")
        counts, _ = sc2025_uniform.audit([self.row], [self.row], "a" * 64, standalone=True)
        self.assertEqual(counts, {"unsat": 1})

    def test_cutoff_is_neither_an_unattempted_input_nor_a_decision(self):
        self.row.update(verdict="open")
        missing = dict(self.row, verdict="unattempted", wall_s="", lane="", exit="",
                       output_sha256="", manifest_sha256="")
        self.assertEqual(self.check_rows([missing])[0], {"unattempted": 1})
        with self.assertRaisesRegex(ValueError, "missing standalone trial"):
            sc2025_uniform.audit([missing], [self.row], "a" * 64, standalone=True)
        trial = dict(self.row, verdict="timeout", wall_s="5000.01",
                     lane="", exit="-9", output_sha256="")
        counts, longest = self.check_rows([trial])
        self.assertEqual(counts, {"timeout": 1})
        self.assertEqual(longest, (0, ""))
        for change in (dict(wall_s="4999.9"), dict(exit="0"), dict(exit="10"),
                       dict(output_sha256="e" * 64), dict(lane="claimed")):
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, "timeout"):
                self.check_rows([{**trial, **change}])

    def test_saved_models_and_raw_records(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            settings = folder / "settings.json"
            settings.write_text("{}")
            pin = sc2025_uniform.sha(settings)
            output = b"s SATISFIABLE\nv 1 0\n"
            digest = hashlib.sha256(output).hexdigest()
            self.row.update(manifest_sha256=pin, output_sha256=digest)
            record = dict(hash="one", result="sat", rc=10, wall=4999.999,
                          lane="adaptive_walk", model_sha256=digest)
            records = folder / "results.jsonl"
            records.write_text(json.dumps(record) + "\n")
            model = folder / "one.model.gz"
            model.write_bytes(gzip.compress(output))
            sc2025_uniform.check_outputs(folder, [self.row], pin)
            model.write_bytes(gzip.compress(b"s UNKNOWN\n"))
            with self.assertRaisesRegex(ValueError, "model digest"):
                sc2025_uniform.check_outputs(folder, [self.row], pin)
            records.write_text("")
            with self.assertRaisesRegex(ValueError, "missing"):
                sc2025_uniform.check_outputs(folder, [self.row], pin)


if __name__ == "__main__":
    unittest.main()
