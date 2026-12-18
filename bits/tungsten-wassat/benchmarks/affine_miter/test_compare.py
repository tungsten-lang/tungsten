"""Small exhaustive checks for the circuit reader and local DIMACS writer."""

import subprocess
import unittest
from itertools import product
from pathlib import Path
from tempfile import TemporaryDirectory

from compare import Graph


def evaluate(graph, assignment):
    values = {i: v for i, v in zip(sorted(graph.primary), assignment)}

    def get(x):
        return values[abs(x)] == (x > 0)

    for i, node in enumerate(graph.terms):
        if not node:
            continue
        if node[0] == 1:
            values[i] = all(map(get, node[1:]))
        elif node[0] == 2:
            values[i] = sum(map(get, node[1:])) % 2 == 1
        else:
            values[i] = bool(
                node[1] >> sum(get(x) << j for j, x in enumerate(node[2:])) & 1
            )
    return all(map(get, graph.left)), all(map(get, graph.right))


def formula(mask):
    # A four-input LUT feeding an asserted AND. Make the truth table
    # explicit so it is easy to drop a single required output polarity.
    rows = [[6], [-6, 5], [-6, 1], [6, -5, -1]]
    for t in range(16):
        rows.append(
            [5 if mask >> t & 1 else -5]
            + [-j if t >> (j - 1) & 1 else j for j in range(1, 5)]
        )
    return rows


def write(path, rows):
    with path.open("w") as out:
        print("p cnf", 6, len(rows), file=out)
        for row in rows:
            print(*row, 0, file=out)


class Check(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.work = Path(temp.name)
        cls.bin = cls.work / "circuit"
        subprocess.run(
            [
                "c++",
                "-O2",
                "-std=c++17",
                Path(__file__).with_name("circuit.cpp"),
                "-o",
                cls.bin,
            ],
            check=True,
        )

    def compare(self, first, second, expect=True):
        paths = [self.work / "left", self.work / "right"]
        for path, rows in zip(paths, (first, second)):
            write(path, rows)
        result = subprocess.run(
            [self.bin, *paths], cwd=self.work, capture_output=True, check=False
        )
        self.assertEqual(expect, result.returncode == 0, result.stderr)

    def test_truth(self):
        # Parity, irreducible and disjoint-support functions.
        for a, b in [(0x6996, 0x9669), (0x3EE3, 0x7CA5), (0x2882, 0x6CA9)]:
            self.compare(formula(a), formula(b))
            for name in ("before.dag", "after.dag"):
                graph = Graph(self.work / name)
                for vals in product([False, True], repeat=4):
                    t = sum(v << j for j, v in enumerate(vals))
                    self.assertEqual(
                        evaluate(graph, vals),
                        tuple(vals[0] and bool(x >> t & 1) for x in (a, b)),
                    )

    def test_reject_incomplete_gate(self):
        self.compare(formula(0x6996), formula(0x6996)[:-1], False)

    def test_reject_extra_constraint(self):
        self.compare(formula(0x6996), formula(0x6996) + [[1]], False)

    def test_reject_cycle(self):
        rows = formula(0x6996)
        for r in rows[4:]:
            r[1] *= 6
        self.compare(rows, formula(0x6996), False)

    def test_local_query(self):
        for mask in (0x6996, 0x3EE3, 0x7CA5):
            self.compare(formula(mask), formula(0x9669))
            graph = Graph(self.work / "after.dag")
            path = self.work / "query.cnf"
            graph.query(path, list(graph.left), list(graph.goals), compact=False)
            header, *rows = path.read_text().splitlines()
            n, m = map(int, header.split()[2:])
            self.assertEqual(m, len(rows))
            clauses = [list(map(int, r.split()[:-1])) for r in rows]
            inputs = sorted(graph.primary)
            accepted = set()
            for a in product((False, True), repeat=n):
                if all(any(a[abs(x) - 1] == (x > 0) for x in c) for c in clauses):
                    accepted.add(tuple(a[i - 1] for i in inputs))
            self.assertEqual(
                accepted,
                {
                    a
                    for a in product((False, True), repeat=4)
                    if evaluate(graph, a) == (True, False)
                },
            )


if __name__ == "__main__":
    unittest.main()
