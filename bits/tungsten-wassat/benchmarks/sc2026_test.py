#!/usr/bin/env python3
"""Offline regressions for the main-track harness."""

from contextlib import redirect_stderr, redirect_stdout
import hashlib
from io import StringIO
import json
import lzma
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import sc2026


class FetchTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.args = SimpleNamespace(dir=self.root, all=True, jobs=2)
        self.index = self.root / "index.json"
        self.cnf = b"p cnf 1 1\n1 0\n"

    def fetch(self, data):
        def download(url, path=None, head=False):
            name = url.rsplit("/", 1)[-1]
            if head:
                return (f"HTTP/1.1 302 Found\r\nContent-Length: 12\r\n\r\n"
                        f"HTTP/1.1 200 OK\r\nContent-Disposition: attachment; filename={name}.cnf\r\n")
            path.write_bytes(data[name])

        field = {h: {"best": None, "verdict": "unknown"} for h in data}
        with patch.object(sc2026, "published", return_value=field), \
                patch.object(sc2026, "CACHE", self.root), \
                patch.object(sc2026, "curl", side_effect=download), \
                redirect_stdout(StringIO()), redirect_stderr(StringIO()):
            sc2026.cmd_fetch(self.args)

    def test_all_includes_streamed_files_without_content_length(self):
        self.fetch({"raw": self.cnf, "xz": lzma.compress(self.cnf)})
        self.assertEqual(set(json.loads(self.index.read_text())), {"raw--raw", "xz--xz"})
        for file in self.root.glob("*.cnf"):
            self.assertEqual(file.read_bytes(), self.cnf)
        self.assertIn("raw\t0\traw.cnf", (self.root / "inst_meta.tsv").read_text())

    def test_deep_check_detects_a_valid_but_different_formula(self):
        path = self.root / "instance.cnf"
        expected = hashlib.md5(b"1 -2 0 2 0", usedforsecurity=False).hexdigest()
        path.write_bytes(b"c fixture\r\np cnf 2 2\r\n1\t-2\nc split clause\n 0   2 0\n")
        self.assertIsNone(sc2026.dimacs_integrity(path, expected))
        path.write_bytes(b"p cnf 2 2\n1 2 0 2 0\n")
        self.assertIn("GBD ID", sc2026.dimacs_integrity(path, expected))

    def test_corrupt_downloads_never_become_completed_cnfs_or_replace_the_index(self):
        self.index.write_text("{}")
        with self.assertRaisesRegex(SystemExit, "failed to fetch 2"):
            self.fetch({"xz": lzma.compress(self.cnf)[:-2], "html": b"<html>", "ok": self.cnf})
        self.assertEqual(self.index.read_text(), "{}")
        self.assertEqual(list(self.root.glob("*.cnf")), [self.root / "ok--ok.cnf"])
        self.assertFalse(list(self.root.glob("*.partial")))
        self.assertFalse(list(self.root.glob("*.download")))
        # Reuse the completed CNF and recover a bad file from an older fetch.
        (self.root / "xz--xz.cnf").write_bytes(b"garbage")
        self.fetch({"xz": lzma.compress(self.cnf), "html": self.cnf, "ok": b"must skip"})
        self.assertEqual(len(json.loads(self.index.read_text())), 3)
        self.assertEqual((self.root / "xz--xz.cnf").read_bytes(), self.cnf)


class CompareTest(unittest.TestCase):
    def test_cohort_uses_ids_and_requires_every_requested_file(self):
        files = [Path("a.cnf"), Path("b.cnf"), Path("c.cnf")]
        index = {"a": {"hash": "1"}, "b": {"hash": "2"}, "c": {"hash": "3"}}
        with tempfile.TemporaryDirectory() as scratch:
            path = Path(scratch) / "cases.csv"
            path.write_text("# solver run\ninstanceid,status\n3,sat\n1,solver-timeout\n3,sat\n")
            self.assertEqual(sc2026.select_cohort(files, index, path), [files[0], files[2]])
            with self.assertRaisesRegex(SystemExit, "Missing 1"):
                sc2026.select_cohort(files[:2], index, path)
            with self.assertRaisesRegex(SystemExit, "Duplicate"):
                sc2026.select_cohort(files + [files[0]], index, path)
            path.write_text("name\na\n")
            with self.assertRaisesRegex(SystemExit, "instanceid"):
                sc2026.select_cohort(files, index, path)

    def test_backdoor_comparison_rotates_the_two_search_settings(self):
        runs = list(sc2026.backdoor_runs(["a", "b"], "local", True))
        self.assertEqual([(path, name, env["WASSAT_BACKDOOR_SEARCH"])
                          for path, name, _, env in runs],
                         [("a", "local/off", "0"), ("a", "local/search", "1"),
                          ("b", "local/search", "1"), ("b", "local/off", "0")])

    def test_unverified_unsat_and_timeouts_pay_the_full_penalty(self):
        rows = [{"status": status, "instanceid": name, "score": score, "runtime": 1}
                for status, name, score in [("sat", "a", 1), ("unsat-unverified", "b", 4),
                                            ("solver-timeout", "c", 4)]]
        with redirect_stdout(StringIO()) as text:
            sc2026.compare_rows({}, rows)
        self.assertIn("solved=1/3 mean_PAR2=3.000000s", text.getvalue())
        self.assertIn("unsat-unverified=1", text.getvalue())
        self.assertIn("solver-timeout=1", text.getvalue())


if __name__ == "__main__":
    unittest.main()
