#!/usr/bin/env python3
"""Check set proofs and refutations on all Boolean functions of two memberships."""

from itertools import product
from pathlib import Path
import random
import re
import subprocess
import sys
import tempfile


def cases():
    # Bit i is the value at (A x, B x) = (i >> 1, i & 1).
    terms = [
        "set.empty", "set.compl (A ∪ B)", "set.diff B A", "set.compl A",
        "set.diff A B", "set.compl B", "set.diff (A ∪ B) (A ∩ B)", "set.compl (A ∩ B)",
        "A ∩ B", "(A ∩ B) ∪ set.compl (A ∪ B)", "B", "set.compl A ∪ B",
        "A", "A ∪ set.compl B", "A ∪ B", "set.univ",
    ]
    for a, b in product(range(16), repeat=2):
        for op in ("⊆", "="):
            bad = a & ~b if op == "⊆" else a ^ b
            for premise, allowed in (("", 15), (" (h : A ⊆ B)", 11)):
                yield f"(A B : set α){premise} : ({terms[a]}) {op} ({terms[b]})", bad & allowed


def quantifier_cases():
    # In this fragment a point is completely described by P x and Q x.
    # Enumerate all nonempty subsets of the four possible pairs. Repeating
    # a pair cannot change the value of a formula without equality.
    domains = [[(bool(i & 2), bool(i & 1)) for i in range(4) if mask & (1 << i)]
               for mask in range(1, 16)]
    operators = {"∧": lambda a, b: a and b, "∨": lambda a, b: a or b,
                 "→": lambda a, b: not a or b, "↔": lambda a, b: a == b}
    binders = {"∀": all, "∃": any}

    def compare(left, right, rows):
        yield f"{left} → {right}", all(not a or b for a, b in rows)
        yield f"{right} → {left}", all(not b or a for a, b in rows)
        yield f"{left} ↔ {right}", all(a == b for a, b in rows)

    for q, r, s, op in product(binders, binders, binders, operators):
        first, second, third = binders[q], binders[r], binders[s]
        combine = operators[op]
        for symbol, outer in operators.items():
            left = f"({q} x, P x {op} Q x)"
            right = f"(({r} x, P x) {symbol} ({s} x, Q x))"
            rows = [(first(combine(x, y) for x, y in points),
                     outer(second(x for x, _ in points), third(y for _, y in points))) for points in domains]
            yield from compare(left, right, rows)

        left = f"({q} x, {r} y, P x {op} Q y)"
        right = f"({s} y, {q} x, P x {op} Q y)"
        rows = [(first(second(combine(x, y) for _, y in points) for x, _ in points),
                 third(first(combine(x, y) for x, _ in points) for _, y in points)) for points in domains]
        yield from compare(left, right, rows)


def compound_cases():
    # Each mask is the truth table of a unary formula. One domain is a
    # nonempty subset of the four (P x, Q x) rows. The prover never sees
    # the masks or the expected answers.
    terms = [
        "False", "¬(P x ∨ Q x)", "Q x ∧ ¬P x", "¬P x", "P x ∧ ¬Q x",
        "¬Q x", "¬(P x ↔ Q x)", "¬(P x ∧ Q x)", "P x ∧ Q x", "P x ↔ Q x",
        "Q x", "P x → Q x", "P x", "Q x → P x", "P x ∨ Q x", "True",
    ]
    forms = list(product("∀∃", range(1, 15)))
    ops = {"∧": lambda x, y: x and y, "∨": lambda x, y: x or y,
           "→": lambda x, y: not x or y, "↔": lambda x, y: x == y}

    def value(q, mask, domain):
        return domain & ~mask == 0 if q == "∀" else bool(domain & mask)

    # Sample four different quantified statements. Exercise
    # implication and nested negation of every connective.
    for negate, count in ((False, 1024), (True, 1200)):
        rng = random.Random(112358)
        for i in range(count):
            parts = rng.sample(forms, 4)
            op, other = rng.choices(list(ops), k=2)
            a, b, c, d = [f"({q} x : α, {terms[m]})" for q, m in parts]
            left = negate and i % 3 < 2
            right = negate and i % 3 > 0
            claim = f"{'¬' if left else ''}({a} {op} {b}) → {'¬' if right else ''}({c} {other} {d})"
            for domain in range(1, 16):
                w, x, y, z = [value(q, mask, domain) for q, mask in parts]
                if ops[op](w, x) != left and ops[other](y, z) == right:
                    yield claim, False
                    break
            else:
                yield claim, True


    # Also choose a single x before seeing y. The domain for x and y
    # must be the same subset. Its elements here are one-hot row masks.
    for a, b, op in product(range(16), range(16), ops):
        right = terms[b].replace(" x", " y")
        claim = f"∃ x : α, ∀ y : α, ({terms[a]}) {op} ({right})"
        for mask in range(1, 16):
            domain = [row for row in (1, 2, 4, 8) if row & mask]
            if not any(all(ops[op](bool(a & x), bool(b & y)) for y in domain) for x in domain):
                yield claim, False
                break
        else:
            yield claim, True


def check(binary, source):
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "sets.sat"
        path.write_text(source, encoding="utf-8")
        run = subprocess.run([binary, "check", "--no-cache", str(path)],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=90)
    if run.returncode != 1:
        raise SystemExit(run.stdout[-1200:])
    return run.stdout


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: auto_set_algebra.py SATORI_BINARY")
    binary = str(Path(sys.argv[1]).resolve())
    examples = list(cases())
    source = "".join(f"+ row{i} {claim} := by auto\n" for i, (claim, _) in enumerate(examples))
    output = check(binary, source)
    proofs = set(re.findall(r"^✓ row(\d+) :", output, re.M))
    failures = dict(re.findall(r"\(theorem row(\d+)\): [^\n]*auto failed\n"
                               r"  checked counterexample: ([^\n]+)", output))
    for i, (claim, bad) in enumerate(examples):
        if bad == 0:
            if str(i) not in proofs:
                raise SystemExit(f"missed valid claim {i} {claim}")
            continue
        values = failures.get(str(i), "")
        parsed = re.fullmatch(r"A = set\.(empty|univ), B = set\.(empty|univ)", values)
        if not parsed:
            raise SystemExit(f"missing refutation {i} {claim}")
        row = 2 * (parsed[1] == "univ") + (parsed[2] == "univ")
        if not bad & (1 << row):
            raise SystemExit(f"wrong model {i} {claim} at {values}")
    if len(proofs) + len(failures) != len(examples) or proofs.intersection(failures.keys()):
        raise SystemExit("unexpected result count")
    print(f"{len(proofs)} proofs, {len(failures)} independently verified counterexamples")
    formulas = list(quantifier_cases()) + list(compound_cases())
    source = "".join(f"+ row{i} (P Q : α → Prop) : {claim} := by auto\n"
                     for i, (claim, _) in enumerate(formulas))
    output = check(binary, source)
    proofs = set(re.findall(r"^✓ row(\d+) :", output, re.M))
    rejected = set(re.findall(r"\(theorem row(\d+)\): [^\n]*auto failed", output))
    for i, (claim, valid) in enumerate(formulas):
        if (str(i) in proofs) != valid or (str(i) in rejected) == valid:
            raise SystemExit(f"wrong result for row{i} {claim} (valid={valid})")
    print(f"{len(proofs)} quantified proofs, {len(rejected)} invalid formulas rejected")


if __name__ == "__main__":
    main()
