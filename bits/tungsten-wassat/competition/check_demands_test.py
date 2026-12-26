"""Exercise the quotient and remainder bounds in the demand checker."""

from pathlib import Path
import subprocess
import tempfile
import unittest


def counter():
    # Rejecting both labels costs six. The root has one quotient
    # wire (12) and two remainder wires (13, 14) modulo three.
    rows = [[1, 6], [1, 7], [1, 8], [2, 9], [2, 10], [2, 11]]
    for label in (1, 2):
        rows.append([-label, 3, 4, 5])
        rows.extend([[-label, -x] for x in (3, 4, 5)])
    for a, q, p in ((6, 15, 25), (9, 18, 22)):
        b, c, carry = a+1, a+2, p+2
        rows.extend([[-a, p], [-b, p], [-a, -b, p+1],
                     [-p, carry, q+1], [-c, carry, q+1], [-p-1, carry, q+2],
                     [-p, -c, carry, q+2], [-p-1, -c, carry], [-carry, q]])
    rows.extend([[-16, 21, 13], [-17, 21, 14], [-19, 21, 13], [-20, 21, 14],
                 [-16, -19, 21, 14], [-16, -20, 21], [-17, -19, 21], [-17, -20, 13],
                 [-21, 12], [-15, 12], [-18, 12], [-15, -21], [-18, -21],
                 [-15, -18], [-15, -18, -21]])
    return rows


class DemandTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.folder = Path(temp.name)
        cls.binary = cls.folder / "checker"
        subprocess.run(["c++", "-std=c++17", Path(__file__).with_name("check_demands.cpp"),
                        "-o", cls.binary], check=True)

    def replay(self, rows, limit, valid):
        cnf, proof = self.folder / "input.cnf", self.folder / "proof"
        cnf.write_text(f"p cnf 27 {len(rows)}\n" + "".join(" ".join(map(str, r)) + " 0\n" for r in rows))
        proof.write_bytes(f"demands 1 5 6 3 1 {limit}\n1 1 1 2 2 2 \n".encode() + bytes([1, 0, 2, 0, 0]))
        result = subprocess.run([self.binary, cnf, proof], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode == 0, valid, result)
        self.assertEqual("s VERIFIED UNSAT" in result.stdout, valid, result)
        if not valid:
            self.assertIn("missing input clause", result.stderr)

    def test_full_remainder_still_needs_the_carry(self):
        rows = counter()
        self.replay(rows, 5, True)
        rows.remove([-21, 12])
        self.replay(rows, 5, False)

    def test_every_excess_remainder_must_be_excluded(self):
        exclusions = [[-12, -13], [-12, -14]]
        self.replay(counter() + exclusions, 3, True)
        for row in exclusions:
            self.replay(counter() + [row], 3, False)
        self.replay(counter() + [exclusions[1]], 4, True)


if __name__ == "__main__":
    unittest.main()
