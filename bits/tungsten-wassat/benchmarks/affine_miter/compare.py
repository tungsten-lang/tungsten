"""Prove the conjunction on the left of a shared DAG implies the right.

All SAT calls run Wassat. drat-trim checks each answer before the next
obligation. A missing operand, unsupported layout or failed check is fatal.
"""

import hashlib
import subprocess
from pathlib import Path


def require(ok, msg="unexpected Boolean term"):
    if not ok:
        raise ValueError(msg)


def digest(path):
    with Path(path).open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def operands(node):
    if not node:
        return ()
    return node[1:] if node[0] <= 2 else node[2:]


class Graph:
    def __init__(self, path):
        self.terms = [(), ()]
        self.primary = set()
        with Path(path).open() as stream:
            left, right = map(int, next(stream).split())
            for line in stream:
                i, *node = map(int, line.split())
                require(i == len(self.terms))
                if not node:
                    self.primary.add(i)
                else:
                    require(1 <= node[0] <= 4)
                    args = operands(node)
                    require(len(args) >= 2 and all(1 < abs(x) < i for x in args))
                    if node[0] > 2:
                        require(
                            node[0] == len(args) and 0 <= node[1] < 1 << (1 << node[0])
                        )
                self.terms.append(node)
        require(self.terms[left][0] == self.terms[right][0] == 1)
        self.left = set(operands(self.terms[left]))
        self.right = set(operands(self.terms[right]))
        self.goals = self.right - self.left

    def supports(self):
        # Bit masks are used only for choosing a small set of assumptions.
        self.bits = [0, 0]
        for i in range(2, len(self.terms)):
            if i in self.primary:
                z = 1 << (i - 2)
            else:
                z = 0
                for v in operands(self.terms[i]):
                    z |= self.bits[abs(v)]
            self.bits.append(z)
        self.available = {i: self.bits[abs(i)] for i in self.left}

    def candidates(self, target):
        z = self.bits[abs(target)]
        size = z.bit_count()
        previous = None
        for ratio in (100, 88, 74, 66, 45, 30, 15, 5):
            selected = [
                i
                for i, a in self.available.items()
                if (z & a).bit_count() * 100 >= ratio * a.bit_count()
                or (a & z == z and a.bit_count() <= 2 * size)
            ]
            if previous != selected:
                yield selected
                previous = selected

    def clauses(self, i):
        node = self.terms[i]
        if not node:
            return
        kind = node[0]
        args = operands(node)
        if kind == 1:
            yield [i] + [-x for x in args]
            for x in args:
                yield [-i, x]
        elif kind == 2:
            p = args[0]
            for j, q in enumerate(args[1:], 2):
                if j == len(args):
                    out = i
                else:
                    self.last += 1
                    out = self.last
                yield [p, q, -out]
                yield [-p, -q, -out]
                yield [p, -q, out]
                yield [-p, q, out]
                p = out
        else:
            for t in range(1 << kind):
                yield [i if node[1] >> t & 1 else -i] + [
                    -x if t >> j & 1 else x for j, x in enumerate(args)
                ]

    def query(self, path, pins, targets, compact=True):
        # A subset of the left conjuncts is a weakening, so any resulting
        # refutation still establishes the desired implication.
        require(self.left.issuperset(pins))
        require(targets and self.goals.issuperset(targets))
        self.last = len(self.terms) - 1
        seen = set()

        def visit(i):
            if i in seen:
                return
            seen.add(i)
            for x in operands(self.terms[i]):
                yield from visit(abs(x))
            yield from self.clauses(i)

        def generate():
            for x in pins + targets:
                yield from visit(abs(x))
            for x in pins:
                yield [x]
            yield [-x for x in targets]

        ids = {}
        with Path(path).open("w") as f:
            f.write(" " * 56 + "\n")
            for count, row in enumerate(generate(), 1):
                if compact:
                    row = [
                        ids.setdefault(abs(x), len(ids) + 1) * (1 if x > 0 else -1)
                        for x in row
                    ]
                print(*row, 0, file=f)
            f.seek(0)
            f.write(f"p cnf {len(ids) if compact else self.last} {count}")


def validate(checker, cnf, proof):
    check = subprocess.run(
        [checker, cnf, proof], check=False, capture_output=True, timeout=180
    )
    require(
        check.returncode == 0 and b"s VERIFIED" in check.stdout.splitlines(),
        check.stdout[-500:],
    )


def prove_primary(graph, checker):
    goals = sorted((x for x in graph.goals if abs(x) in graph.primary), key=abs)
    if goals:
        cnf = Path("primary.cnf")
        proof = Path("primary.drat")
        graph.query(cnf, list(graph.left), goals, compact=False)
        with proof.open("w") as f:
            for x in goals:
                print(x, 0, file=f)
            print(0, file=f)
        validate(checker, cnf, proof)
        print("Primary", len(goals), digest(cnf), digest(proof), flush=True)
    return set(goals)


def prove_local(graph, solver, checker, proven):
    graph.supports()
    cnf = Path("local.cnf")
    proof = Path("local.drat")
    pending = sorted(graph.goals - proven, key=abs)
    for target in pending:
        for pins in graph.candidates(target):
            graph.query(cnf, pins, [target])
            proof.unlink(missing_ok=True)
            res = subprocess.run(
                [solver, cnf, "--sequential", "--drat", proof, "--conflicts", "70000"],
                check=False,
                capture_output=True,
                timeout=90,
            )
            if res.returncode == 20:
                validate(checker, cnf, proof)
                print(
                    "Wassat", target, len(pins), digest(cnf), digest(proof), flush=True
                )
                proven.add(target)
                break
            require(res.returncode in (0, 10), res.stderr[-500:])
        else:
            raise ValueError(f"inconclusive implication {target}")
    require(graph.right <= graph.left | proven)
    print(
        "All",
        len(graph.goals),
        "implications verified, including",
        len(pending),
        "local Wassat proofs",
        flush=True,
    )
