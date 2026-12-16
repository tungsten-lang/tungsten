"""Small positive and negative tests for the offline SC2026 proof tools."""

import csv
from io import BytesIO
from itertools import product
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from sc2026_proofs import DOCS, FIELDS, cohort, inventory
from check_bounds import check_words
from check_bounds_test import grid, timetable, transitions
from check_signed_product import check_signed
from signed_product_test import circuit
import counting_proof
import tuple_proof


class ProofTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def test_coverage_is_by_full_id(self):
        results = DOCS / "sc2026-no-hints.csv"
        with results.open() as stream:
            ids = [row["instanceid"] for row in csv.DictReader(s for s in stream if not s.startswith("#"))
                   if row["status"] == "unsat-unverified"]
        record = self.root / "manifest.csv"

        def check(keys):
            with record.open("w") as out:
                writer = csv.DictWriter(out, fieldnames=FIELDS)
                writer.writeheader()
                writer.writerows({"instanceid": key} for key in keys)
            return cohort(results, record)

        self.assertEqual(len(check(ids[::-1])), 30)
        for bad in [ids[1:], ids[1:] + [ids[1]], ids[1:] + [ids[0][:12]], ids + ids[:1]]:
            with self.assertRaises(ValueError):
                check(bad)

    def test_inventory_binds_paths_and_bytes(self):
        a, b = self.root / "a", self.root / "b"
        a.write_bytes(b"abc")
        first = inventory(self.root)
        a.rename(b)
        self.assertNotEqual(first, inventory(self.root))
        b.rename(a)
        a.write_bytes(b"abd")
        self.assertNotEqual(first, inventory(self.root))
        b.symlink_to(a)
        with self.assertRaises(ValueError):
            inventory(self.root)

    def test_incomplete_split_rejected(self):
        rows = [[1, 2], [3, 4]]
        rows.extend([i, j, k, l] for i, j, k, l in product((1, -1), (2, -2), (3, -3), (4, -4))
                    if min(i, j) < 0 and min(k, l) < 0)
        stream = BytesIO()
        check_words(4, rows, stream)
        trace = stream.getvalue()
        self.assertEqual(tuple_proof.replay(4, rows, BytesIO(trace)), len(trace))
        for bad in [trace[:-1], trace + b"\0", b"\xff" + trace[1:]]:
            with self.assertRaises(ValueError):
                tuple_proof.replay(4, rows, BytesIO(bad))
        with self.assertRaises(ValueError):
            tuple_proof.replay(4, rows[:-1], BytesIO(trace))

    def test_signed_wiring_must_match_the_miter(self):
        _, rows, *_ = circuit(5)
        proof = {}
        check_signed(rows, proof)
        check_signed(rows, proof, replay=True)
        proof["x"] = proof["y"]
        with self.assertRaisesRegex(ValueError, "wiring"):
            check_signed(rows, proof, replay=True)

    @unittest.skipUnless(shutil.which("veripb"), "requires VeriPB 3")
    def test_counting_proofs_on_original_clauses(self):
        # The last two columns give three rows no place to go.
        # Reading stops at the first extension. No extension clause
        # or empty clause should be needed in the input trace.
        matrix = [[1, 2], [3, 4], [5, 6]]
        pairs = [[-i, -i-2] for i in range(1, 5)] + [[-1, -5], [-2, -6]]
        prefix = self.root / "prefix.drat"
        prefix.write_text("".join(f"{a} {b} 0\n" for a, b in pairs) + "7 -1 0\n")

        def pigeonhole(proof, nv, rows):
            counting_proof.pigeonhole(proof, nv, rows, prefix)

        triangle = [[1, 2], [1, 3], [2, 3], [-1, 4], [-2, 5], [-4, 5], [-2, -4], [-3, -5]]
        odd_cycle = [[1, 2], [1, 3], [2, 3], [-1, -2], [-1, -3], [-2, -3]]
        parity = [[1, 2], [-1, -2], [1, -2], [-1, 2]]
        for method, (nv, rows) in [(counting_proof.cover, (5, triangle)),
                                   (counting_proof.exact_partition, (3, odd_cycle)),
                                   (counting_proof.buckets, (6, matrix + pairs)),
                                   (counting_proof.gaussian, (2, parity)),
                                   (pigeonhole, (6, matrix + pairs)),
                                   (counting_proof.timetable, timetable()),
                                   (counting_proof.transitions, transitions()),
                                   (counting_proof.rectangle, grid(11, 3)),
                                   (counting_proof.rectangle, grid(12, 3))]:
            cnf, pbp = self.root / "input.cnf", self.root / "proof.pbp"
            with pbp.open("w") as out:
                proof = counting_proof.Proof(out, nv, len(rows))
                method(proof, nv, rows)
                proof.finish()
            for valid in (True, False):
                with cnf.open("w") as out:
                    print("p cnf", nv, len(rows), file=out)
                    for row in rows:
                        print(*(row if valid else [1]), 0, file=out)
                result = subprocess.run(["veripb", "--cnf", cnf, pbp], text=True, capture_output=True)
                self.assertEqual(result.returncode == 0, valid, result.stderr[:300])
                self.assertEqual("s VERIFIED UNSATISFIABLE" in result.stdout.splitlines(), valid)


if __name__ == "__main__":
    unittest.main()
