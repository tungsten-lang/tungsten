import unittest
from itertools import combinations, product
from pathlib import Path
from tempfile import TemporaryDirectory

from check_circular import check_circular, check_quarters


def packing(n, gap, edges):
    def cell(u, col):
        return u * n + col + 1

    def flag(u, col):
        return cell(u, col) + n * n

    labels = range(n)
    rows = [[cell(u, col) for u in labels] for col in labels]
    rows.extend([-cell(u, col), flag(u, col)] for u, col in product(labels, repeat=2))
    for u in labels:
        rows.extend([-flag(u, a), -flag(u, b)] for a, b in combinations(labels, 2))
    for u, v in edges:
        for a, b in product(labels, repeat=2):
            if min((a-b) % n, (b-a) % n) < gap:
                rows.append([-flag(v, b), -flag(u, a)])
    return rows


class CircularTest(unittest.TestCase):
    def check(self, n, rows, gap=3):
        with TemporaryDirectory() as directory:
            path = Path(directory) / "matrix.cnf"
            with path.open("w") as stream:
                print("p cnf", 2*n*n, len(rows), file=stream)
                for row in rows:
                    print(*row, 0, file=stream)
            proof = {}
            reason = check_circular(path, gap, proof)
            check_circular(path, gap, proof, replay=True)
            with self.assertRaises(ValueError):
                check_circular(path, gap, {"edges": []}, replay=True)
            return reason

    def test_clique(self):
        rows = packing(8, 3, [(0, 1), (1, 2), (2, 0)])
        self.assertIn("3 gaps", self.check(8, [[4, 5, 6]] + rows + [[2, 3, 4]]))

    def test_even_distance(self):
        rows = packing(7, 3, [(0, i) for i in range(1, 5)])
        self.assertIn("at most 3 labels", self.check(7, rows))

    def test_overlapping_four_cliques(self):
        edges = [(u, v) for u in range(3) for v in range(u+1, 8)]
        rows = packing(8, 2, edges)
        self.assertIn("six orders", self.check(8, rows, 2))
        with self.assertRaises(ValueError):
            self.check(8, rows[:-1], 2)

    def test_one_valid_order_is_enough(self):
        # Use the natural labeling on 40 vertices. Join positions from
        # different classes whenever the two gaps can fit a four-clique
        # in the natural order. Other orders give false overcrowding.
        graph = [set() for _ in range(40)]
        for a, b in combinations(range(40), 2):
            r = b // 10 - a // 10
            if r and 9*r <= b-a <= 40-9*(4-r):
                graph[a].add(b)
                graph[b].add(a)
        with self.assertRaisesRegex(ValueError, "order survives"):
            check_quarters(graph, 9)

    def test_long_cycle_alone_cannot_fix_a_color(self):
        # A ring of overlapping four-cliques. The asserted edge
        # displacements around the whole ring may wind an extra quarter.
        graph = [set() for _ in range(40)]
        for i in range(10):
            clique = (i, (i+1) % 10, 10+i, 20+i, 30+i)
            for a, b in combinations(clique, 2):
                graph[a].add(b)
                graph[b].add(a)
        with self.assertRaisesRegex(ValueError, "unresolved cycle"):
            check_quarters(graph, 9)

    def test_missing_clause(self):
        rows = packing(6, 3, [(0, 1), (0, 2)])
        self.assertIn("at most 1 labels", self.check(6, rows))
        for i in range(len(rows)):
            with self.subTest(omit=i), self.assertRaises(ValueError):
                self.check(6, rows[:i] + rows[i+1:])

    def test_duplicate_cell(self):
        rows = packing(7, 3, [(0, i) for i in range(1, 5)])
        rows[1][0] = rows[0][0]
        with self.assertRaisesRegex(ValueError, "duplicate cell"):
            self.check(7, rows)

    def test_looser_gap_and_smaller_graph(self):
        for n, k, edges in [(8, 2, [(0, 1), (1, 2), (2, 0)]),
                            (7, 3, [(0, 1), (0, 2)])]:
            with self.assertRaises(ValueError):
                self.check(n, packing(n, 3, edges), k)


if __name__ == "__main__":
    unittest.main()
