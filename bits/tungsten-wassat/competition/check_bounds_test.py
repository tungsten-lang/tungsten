import unittest
from itertools import combinations, product

from check_bounds import (check_cover, check_parity, check_plane, check_rectangle,
                          check_square, check_tensor, check_timetable, check_transitions, check_tseitin, check_words)


def grid(n, k):
    def choice(i, j, c):
        var = k * (n * i + j) + c + 1
        return var if var % 3 else -var

    rows = []
    for i, j in product(range(n), repeat=2):
        cell = [choice(i, j, c) for c in range(k)]
        rows.append(cell)
        rows.extend([-x, -y] for x, y in combinations(cell, 2))
    for a, b in product(combinations(range(n), 2), repeat=2):
        for c in range(k):
            rows.append([-choice(i, j, c) for i, j in product(a, b)])
    return n * n * k, rows


def transitions():
    rows = [[-1], [-2], [-3], [22], [23]]
    for t in (0, 10):
        for i in range(1, 4):
            rows.append([-(t + 10 + i), t + 2 * i + 3, t + 2 * i + 4, t + i])
        rows.extend([-(t + x), t + 1] for x in (7, 8))
        rows.extend([-(t + a), -(t + b)] for a, b in combinations(range(5, 11), 2))
    return 23, rows


def timetable():
    rows = []
    events = {}
    for g in range(3):
        a = g * 12
        rows.extend([[-a-3, a+1], [-a-4], [-a-6, a+3],
                     [-a-5, a+3, a+2], [-a-6, a+4, a+2], [a+6], [a+7, a+8]])
        for slot, col in product(range(2), repeat=2):
            v = a + 9 + 2 * slot + col
            rows.append([-a-1-slot, -a-7-col, v])
            for h in range(g):
                rows.append([-events[h, slot, col], -v])
            events[g, slot, col] = v
    return 36, rows


class BoundTest(unittest.TestCase):
    def test_parity_needs_every_sign_and_every_distributed_clause(self):
        # x == y == z and x != z.
        rows = [[1, -2], [-1, 2], [2, -3], [-2, 3], [1, 3], [-1, -3]]
        pairs = []
        for row in rows:
            terms = [((2*x-1, 2*x),) if x > 0 else ((2*x,), (2*x+1,)) for x in row]
            pairs.extend([*a, *b] for a, b in product(*terms))
        for kind, clauses in (("original", rows), ("paired OR", pairs)):
            self.assertIn(kind, check_tseitin(6, clauses))
            for i in range(len(clauses)):
                rest = clauses[:i] + clauses[i+1:]
                with self.subTest(kind=kind, omitted=i), self.assertRaises(ValueError):
                    check_tseitin(6, rest + [rest[0], rest[0][::-1]])

    def test_each_transition_needs_its_own_exclusions_and_preconditions(self):
        _, rows = transitions()
        self.assertIn("3 required events in 2", check_transitions(23, rows))
        for clause in ([-17, -19], [-17, 11], [-12, 7, 8, 2], [-1], [23]):
            with self.subTest(clause=clause), self.assertRaises(ValueError):
                check_transitions(23, [c for c in rows if c != clause])

    def test_tensor_needs_every_product_and_parity_clause(self):
        def circuit(rank):
            rows = []
            for i, j, k in product(range(2), range(2), range(4)):
                n = 25 + 3*(8*i+4*j+k)
                for t in range(3):
                    x, y, z = 1+3*i+t, 7+3*j+t, 13+3*k+t
                    rows.extend([[n+t, -x, -y, -z], [x, -n-t], [y, -n-t], [z, -n-t]])
                for a, b, c in product(range(2), repeat=3):
                    if (a ^ b ^ c) != (k == 2*i+j and k < rank):
                        rows.append([(-1 if bit else 1)*(n+r) for r, bit in enumerate((a, b, c))])
            return rows[::-1]

        rows = circuit(4)
        proof = {}
        self.assertIn("rank 4 exceeds 3", check_tensor(72, rows, proof))
        check_tensor(72, rows, proof, replay=True)
        proof["dual"][0] = 0
        with self.assertRaisesRegex(ValueError, "left inverse"):
            check_tensor(72, rows, proof, replay=True)
        with self.assertRaises(ValueError):
            check_tensor(72, circuit(3))
        for i in range(16):
            with self.assertRaises(ValueError):
                check_tensor(72, rows[:i]+rows[i+1:])

    def test_square_identity(self):
        # Construct the AND, carry, XOR and inverter by excluding each
        # wrong truth-table row. Compare (x+2y)^2 against 3z+b.
        def trial(b):
            rows = []
            for v, inputs, fn in [(4, [1, 2], lambda a, b: a & b),
                                  (5, [2, 4], lambda a, b: a & b),
                                  (6, [4, 2], lambda a, b: a ^ b),
                                  (7, [3], lambda a: 1-a)]:
                for bits in product(range(2), repeat=len(inputs)):
                    rows.append([v if fn(*bits) else -v] +
                                [-x if y else x for x, y in zip(inputs, bits)])
            for left, right in zip([1, 8, 6, 5], [3, 7, 3, 9] if b == 2 else [7, 8, 3, 9]):
                rows.extend([[-left, right], [left, -right]])
            return rows + [[-8], [-9]]

        rows = trial(2)
        proof = {}
        self.assertIn("modulo 3", check_square(9, rows, proof))
        check_square(9, rows, proof, replay=True)
        proof["residue"] = 1
        with self.assertRaisesRegex(ValueError, "wrong residue"):
            check_square(9, rows, proof, replay=True)
        with self.assertRaisesRegex(ValueError, "residue not excluded"):
            check_square(9, trial(1))
        for i in range(len(rows)):
            with self.subTest(omit=i), self.assertRaises(ValueError):
                check_square(9, rows[:i] + rows[i+1:])

    def test_capacity_needs_minimums_choices_and_pairwise_exclusions(self):
        _, rows = timetable()
        self.assertIn("6 events", check_timetable(36, rows))
        for i in range(len(rows)):
            with self.subTest(i=i), self.assertRaises(ValueError):
                check_timetable(36, rows[:i] + rows[i+1:])

    def test_forbidden_words(self):
        # Both words must be nonzero. Exclude every remaining combination.
        rows = [[1, 2], [3, 4]]
        rows.extend([i, j, k, l] for i, j, k, l in product((1, -1), (2, -2), (3, -3), (4, -4))
                    if min(i, j) < 0 and min(k, l) < 0)
        check_words(4, rows)
        for i in range(len(rows)):
            with self.subTest(i=i), self.assertRaises(ValueError):
                check_words(4, rows[:i] + rows[i + 1:])

    def test_plane_needs_all_comparisons_and_exclusions(self):
        # Build a six-round grid of three-bit words on 36 players.
        # The extra vertical comparisons only align the player indices.
        rows = []
        flag = 3 * 216

        def compare(u, v):
            nonlocal flag
            flag += 1
            for signs in product((-1, 1), repeat=3):
                rows.append([flag] + [s * (3 * w + j) for w in (u, v)
                                      for j, s in enumerate(signs, 1)])
            return flag

        for i in range(216):
            rows.append([-3*i-1, -3*i-2])
            if i >= 36:
                compare(i - 36, i)
        for a, b in combinations(range(36), 2):
            events = [compare(a + r, b + r) for r in range(0, 216, 36)]
            if a // 6 == b // 6:
                rows.extend([-e] for e in events)
            else:
                rows.extend([-x, -y] for x, y in combinations(events, 2))
        proof = {}
        check_plane(flag, rows, proof)
        check_plane(flag, rows, proof, replay=True)
        proof["rounds"][1]["agreements"][0] *= -1
        with self.assertRaisesRegex(ValueError, "missing agreement"):
            check_plane(flag, rows, proof, replay=True)
        for length in (1, 2, 7):
            i = next(i for i, row in enumerate(rows) if len(row) == length)
            with self.subTest(length=length), self.assertRaises(ValueError):
                check_plane(flag, rows[:i] + rows[i + 1:])

    def test_triangle_at_most_one(self):
        rows = [[1, 2], [1, 3], [2, 3], [-1, 4], [-2, 5], [-4, 5], [-2, -4], [-3, -5]]
        check_cover(5, rows)
        for i in range(len(rows)):
            with self.subTest(i=i), self.assertRaises(ValueError):
                check_cover(5, rows[:i] + rows[i + 1:])

    def test_rectangle_strict_and_tight(self):
        for n, reason in [(12, "exceed capacity"), (11, "equality requires")]:
            size, rows = grid(n, 3)
            self.assertIn(reason, check_rectangle(size, rows[::-1]))
            with self.assertRaises(ValueError):
                check_rectangle(size, rows[:-1])
            with self.assertRaises(ValueError):
                check_rectangle(size, rows[1:])

    def test_colorable_square(self):
        with self.assertRaisesRegex(ValueError, "no rectangle"):
            check_rectangle(*grid(6, 3))

    # At most one of the four error bits 3..6. Each of two hidden bits
    # must agree with two observations except where an error bit is set.
    bound = [
        [-4, -7], [-3, -7], [-5, -8], [-8, 7], [-4, -3, -9],
        [-10, 9], [-10, -5, 7], [-11, 10], [-11, -6, 8], [11],
    ]

    def test_all_observations(self):
        for bits in product((0, 1), repeat=4):
            rows = self.bound.copy()
            for i, bit in enumerate(bits):
                x = 1 + i // 2
                e = (3 + i) * (1 if bit else -1)
                rows.extend([[x, e], [-x, -e]])
            with self.subTest(bits=bits):
                if bits[0] != bits[1] and bits[2] != bits[3]:
                    proof = {}
                    check_parity(11, rows, proof)
                    check_parity(11, rows, proof, replay=True)
                    proof["xor"][0][1].pop()
                    with self.assertRaisesRegex(ValueError, "XOR derivation"):
                        check_parity(11, rows, proof, replay=True)
                    for i in range(len(rows)):
                        with self.assertRaises(ValueError):
                            check_parity(11, rows[:i] + rows[i + 1:])
                else:
                    with self.assertRaisesRegex(ValueError, "low-weight"):
                        check_parity(11, rows)


if __name__ == "__main__":
    unittest.main()
