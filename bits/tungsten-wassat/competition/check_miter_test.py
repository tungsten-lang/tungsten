import unittest

from check_miter import verify


class MiterTest(unittest.TestCase):
    def test_all_batches_and_both_signs(self):
        # Two identical AND gates on inputs 1 and 17. Their XOR is false.
        gates = [[18, -1, -17], [1, -18], [17, -18],
                 [19, -17, -1], [17, -19], [1, -19],
                 [-20, 18, 19], [-20, -18, -19], [20, -18, 19], [20, 18, -19]]
        self.assertEqual(verify(20, gates + [[20] * 4]), 1 << 17)
        with self.assertRaisesRegex(ValueError, "satisfying"):
            verify(20, gates + [[-20] * 4])
        # Only the second batch permits a mismatch with the constant zero.
        with self.assertRaisesRegex(ValueError, "satisfying"):
            verify(20, gates[:3] + [[-19, 1], [-19, -1]] + gates[6:] + [[20] * 4])

    def test_rejects_partial_and_inconsistent_gates(self):
        for gate in ([[2, -1]], [[2, -1], [-2, -1]]):
            with self.assertRaisesRegex(ValueError, "unique value"):
                verify(2, gate + [[2] * 4])


if __name__ == "__main__":
    unittest.main()
