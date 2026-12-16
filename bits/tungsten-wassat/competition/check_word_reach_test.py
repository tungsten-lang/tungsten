import unittest
from itertools import product

from check_word_reach import check_reach, identify, permitted, replay_reach


def conjunction(literals):
    nodes = []
    current = literals[0]
    for v in literals[1:]:
        nodes.append(("and", (current, v)))
        current = 44 + len(nodes)
    return nodes, {current}


class WordReachTest(unittest.TestCase):
    def test_gate_requires_both_implications(self):
        rows = ((3, -1, -2), (-3, 1), (-3, 2))
        self.assertEqual(identify(2, rows), ("and", (1, 2)))
        for omit in range(3):
            with self.assertRaises(ValueError):
                identify(2, rows[:omit] + rows[omit+1:])

    def test_signed_selector(self):
        rows = ((-4, -1, -3), (-4, 1, -2), (4, -1, 3), (4, 1, 2))
        self.assertEqual(identify(3, rows), ("ite", (1, -3, -2)))

    def test_control_boundaries(self):
        for a, b in product((0, 11, 12, 15), repeat=2):
            code = 16*a + b
            bits = [i if code & (1 << (20-i)) else -i for i in range(13, 21)]
            choices = list(permitted(conjunction(bits), [(0,)]))
            self.assertEqual(bool(choices), max(a, b) < 12)

    def test_no_leak_at_batch_boundary(self):
        cases = [(i,) for i in range(513)]
        self.assertEqual(list(permitted(conjunction([11, -12]), cases)), cases[2::4])

    def test_free_word_can_equal_an_operand(self):
        # Only even starts are admitted. Constant transitions reach zero.
        # Reaching one needs the free word and slot zero, both even.
        empty = ([], set())
        programs = [conjunction([-12, 13]), conjunction([-12, 14]), empty, empty]
        proof = {}
        self.assertIn("at most 1 of 2", check_reach([0, 1], programs, proof))
        replay_reach([0, 1], programs, proof)
        with self.assertRaisesRegex(ValueError, "missing or extra"):
            replay_reach([0, 1], programs, dict(proof, closed=proof["closed"][1:]))
        programs[3] = conjunction([12, -32, -44])
        with self.assertRaisesRegex(ValueError, "unclosed"):
            replay_reach([0, 1], programs, proof)
        with self.assertRaisesRegex(ValueError, "reaches all"):
            check_reach([0, 1], programs)


if __name__ == "__main__":
    unittest.main()
