#!/usr/bin/env python3
"""Check auto against truth tables: python3 auto_truth_table.py SATORI_BINARY.

Run from the Tungsten root. This independently checks every implication between
two formulas built from p, q, their negations, and one binary connective,
plus eight-variable formulas that require more than one machine word.
Exercise overlapping equivalences, signed cycles, three-way choices, nested
clauses, reordered equivalences and repeated compound propositions.
Also test equivalent circuits with free inputs and wide formulas with
a unique falsifying assignment.
For every false implication also verify the reported falsifying valuation.
"""

import itertools
import re
import subprocess
import sys
import tempfile
from pathlib import Path


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: auto_truth_table.py SATORI_BINARY")
    binary = str(Path(sys.argv[1]).resolve())
    valuations = list(itertools.product((False, True), repeat=2))
    atoms = [
        ("p", tuple(p for p, _ in valuations)),
        ("q", tuple(q for _, q in valuations)),
    ]
    base = atoms + [(f"¬{s}", tuple(not v for v in values)) for s, values in atoms]
    operators = (
        ("∧", lambda p, q: p and q),
        ("∨", lambda p, q: p or q),
        ("→", lambda p, q: not p or q),
        ("↔", lambda p, q: p == q),
    )

    def combine(left, operator, right):
        a, xs = left
        b, ys = right
        symbol, op = operator
        return f"({a} {symbol} {b})", tuple(op(x, y) for x, y in zip(xs, ys))

    formulas = base[:]
    for left, right in itertools.product(base, repeat=2):
        for operator in operators:
            formulas.append(combine(left, operator, right))

    cases = []
    for (left, a), (right, b) in itertools.product(formulas, repeat=2):
        cases.append((f"({left} → {right})", tuple(not x or y for x, y in zip(a, b))))
    audit(binary, "pq", valuations, cases)

    # Vary four connective positions. Compare the two operand orders
    # on all 256 valuations, including noncommutative implications.
    names = "abcdefgh"
    valuations = list(itertools.product((False, True), repeat=len(names)))
    a, b, c, d, e, f, g, h = zip(names, zip(*valuations))
    cases = []
    for x, y, z, outer in itertools.product(operators, repeat=4):
        left = combine(combine(a, x, b), y, combine(c, z, d))
        right = combine(combine(e, z, f), y, combine(g, x, h))
        forward = combine(left, outer, right)
        reverse = combine(right, outer, left)
        cases.append((f"({forward[0]} ↔ {reverse[0]})",
                      tuple(x == y for x, y in zip(forward[1], reverse[1]))))
    audit(binary, names, valuations, cases)

    # Test elimination against ordinary Boolean evaluation. Each row
    # shares variables with its neighbours. Try all premise signs and
    # both conclusions, including a consequence requiring all four rows.
    def equivalence(terms):
        left = terms[0]
        for term in terms[1:]:
            left = combine(left, operators[3], term)
        return left

    def signed(term, negate):
        text, values = term
        return (f"¬{text}", tuple(not x for x in values)) if negate else term

    rows = list(map(equivalence, [(a, b, c), (c, d, e), (e, f, g), (a, g, h)]))
    targets = list(map(equivalence, [
        (c, b, a), (e, d, c), (g, f, e), (h, a, g),
        (a, b, d, e), (c, d, f, g), (h, a, f, e), (h, f, d, b),
    ]))
    cases = []
    for signs in itertools.product((False, True), repeat=len(rows)):
        premises = [signed(row, sign) for row, sign in zip(rows, signs)]
        for target in targets:
            for sign in (False, True):
                formula = signed(target, sign)
                for premise in reversed(premises):
                    formula = combine(premise, operators[2], formula)
                cases.append(formula)
    audit(binary, names, valuations, cases)

    # Every edge of a cycle can enforce agreement or disagreement.
    # No individual variable is fixed. Refuting a cycle requires paths
    # in both directions between a literal and its negation.
    cycle = [a, b, c, d, e, f, g, h, a]
    edges = [combine(x, operators[3], y) for x, y in zip(cycle, cycle[1:])]
    cases = []
    for signs in itertools.product((False, True), repeat=len(edges)):
        formula = ("False", (False,) * len(valuations))
        for edge, sign in zip(edges, signs):
            formula = combine(signed(edge, sign), operators[2], formula)
        cases.append(formula)
    audit(binary, names, valuations, cases)

    # Two three-way choices give nine combinations. Vary all input
    # signs, the intermediate conclusion and whether one rule is absent.
    # Evaluate the actual implications independently of clause search.
    conj, disj, implies, iff = operators
    cases = []
    for signs in itertools.product((False, True), repeat=8):
        x, y, z, u, v, w, result = [
            signed(term, sign) for term, sign in zip((a, b, c, d, e, f, g), signs)
        ]
        premises = [combine(x, disj, combine(y, disj, z)), combine(combine(u, disj, v), disj, w)]
        for index, (left, right) in enumerate(itertools.product((x, y, z), (u, v, w))):
            if signs[7] and index == 4:
                continue
            if index % 2:
                premises.append(combine(left, implies, combine(right, implies, result)))
            else:
                premises.append(combine(combine(left, conj, right), implies, result))
        premises.append(combine(result, implies, h))
        formula = h
        for premise in reversed(premises):
            formula = combine(premise, implies, formula)
        cases.append(formula)
    audit(binary, names, valuations, cases)

    # A choice between two compound formulas should imply the target
    # through either arm. Reverse one rule in half the cases. Evaluate
    # both polarities of shared subformulas without introducing variables.
    cases = []
    for x, y, z, w in itertools.product(operators, repeat=4):
        left, right = combine(a, x, b), combine(c, y, d)
        mid, goal = combine(e, z, f), combine(g, w, h)
        via_right = combine(right, implies, mid) if w in (conj, disj) else combine(mid, implies, right)
        formula = goal
        for premise in (combine(mid, implies, goal), via_right,
                        combine(left, implies, mid), combine(left, disj, right)):
            formula = combine(premise, implies, formula)
        cases.append(formula)
    audit(binary, names, valuations, cases)

    # Reorder four independent pairs and optionally drop the last one.
    # Check both directions under a premise and under negation, using
    # the original truth functions to validate all reported witnesses.
    operands = [(a, b), (c, d), (e, f), (g, h)]
    cases = []
    for flags in itertools.product((False, True), repeat=8):
        *flips, swap, drop, negate, assume = flags
        inner, outer = (conj, disj) if swap else (disj, conj)
        pairs = [(signed(x, flip), y) for (x, y), flip in zip(operands, flips)]
        original = [combine(x, inner, y) for x, y in pairs]
        reverse = [combine(y, inner, x) for x, y in pairs]
        left = combine(combine(original[0], outer, original[1]), outer,
                       combine(original[2], outer, original[3]))
        right = combine(reverse[1], outer, combine(reverse[2], outer, reverse[0]))
        if not drop:
            right = combine(right, outer, reverse[3])
        formula = signed(combine(left, iff, signed(right, negate)), negate)
        if assume:
            formula = combine(a, implies, formula)
        cases.append(formula)
    audit(binary, names, valuations, cases)

    # Keep the outer law fixed while its repeated operands change.
    # Flipping a connective breaks the law. A failing abstract row must
    # still yield a genuine witness for the original eight variables.
    cases = []
    for x, y, z in itertools.product(operators, repeat=3):
        p = combine(a, x, b)
        q = combine(combine(c, y, d), z, combine(e, x, f))
        r = combine(g, y, h)
        for inner in (conj, disj):
            left = combine(combine(q, inner, p), implies, r)
            right = combine(p, implies, combine(q, implies, r))
            cases.append(combine(left, iff, right))
            left = combine(p, conj, combine(q, disj, r))
            right = combine(combine(p, inner, q), disj, combine(r, conj, p))
            cases.append(combine(left, iff, right))
    audit(binary, names, valuations, cases)

    # Compare two circuits without fixing any input. Each gate has a
    # different implementation on the right. Evaluate both circuits on
    # all 256 input rows, including the intermediate values in witnesses.
    columns = list(zip(names, zip(*valuations)))
    wires = [(term, term) for term in columns]
    equations = []
    comparisons = []
    for i in range(56):
        x, u = wires[-1]
        # The final parity chain keeps many input choices live.
        y, v = wires[-5] if i < 40 and i % 3 == 0 else wires[i % 8]
        op = operators[i % 4] if i < 40 else iff
        left = combine(x, op, y)
        if op == conj:
            right = signed(combine(signed(v, True), disj, signed(u, True)), True)
        elif op == disj:
            right = combine(signed(v, True), implies, u)
        elif op == implies:
            right = combine(v, disj, signed(u, True))
        else:
            right = combine(signed(v, True), iff, signed(u, True))
        out = (f"u{i}", left[1]), (f"v{i}", right[1])
        columns.extend(out)
        wires.append(out)
        equations.extend([f"u{i} ↔ {left[0]}", f"{right[0]} ↔ v{i}"])
        comparisons.append(combine(out[0], iff, out[1]))
    cases = []
    for i in range(8):
        claim = comparisons[i]
        for pair in comparisons[i + 8::8]:
            claim = combine(claim, conj, pair)
        cases.extend([claim, signed(claim, True)])

    # Transfer conditions on one circuit's outputs to the other one.
    # Pick distinct truth columns so replacing OR by AND is always wrong.
    for x, u in wires[-8:]:
        y, v = next(pair for pair in reversed(wires[8:-8]) if pair[0][1] != x[1])
        cases.append(combine(x, implies, u))
        cases.append(combine(signed(u, True), implies, signed(x, True)))
        for op in operators:
            cases.append(combine(combine(x, op, y), implies, combine(u, op, v)))
        cases.append(combine(combine(x, disj, y), implies, combine(v, conj, u)))

    # Cross the table's column and premise limits. Alternate circuits
    # at each implication, then require the result on the opposite side.
    for width in (8, 16, 24, 40):
        xs, ys = zip(*wires[-width:])
        some, every = xs[0], xs[0]
        other_some, other_every = ys[0], ys[0]
        chain = ys[-1]
        for i in range(1, width):
            some = combine(some, disj, xs[i])
            every = combine(every, conj, xs[i])
            other_some = combine(ys[i], disj, other_some)
            other_every = combine(ys[i], conj, other_every)
            step = combine(ys[i - 1], implies, xs[i])
            chain = combine(step, implies, chain)
        cases.append(combine(xs[0], implies, chain))
        cases.append(combine(every, implies, other_every))
        cases.append(combine(some, implies, other_some))
        cases.append(combine(some, implies, other_every))
    circuit_names, values = zip(*columns)
    audit(binary, circuit_names, list(zip(*values)), cases, reversed(equations))

    # Compare the same functions with different intermediate gates.
    # Name every wire, so a proof must connect the definitions and a
    # counterexample must give every intermediate value correctly.
    columns = list(zip(names, zip(*valuations)))
    equations = []

    def gate(left, op, right):
        formula, values = combine(left, op, right)
        name = f"w{len(equations)}"
        equations.append(f"{name} ↔ {formula}")
        columns.append((name, values))
        return name, values

    x = y = columns[0]
    cases = []
    for i in range(20):
        p, q, r = (columns[(i + j) % 8] for j in (1, 2, 3))
        if i % 4 == 0:
            x = gate(gate(x, iff, p), iff, q)
            y = gate(y, iff, gate(q, iff, p))
        elif i % 4 == 1:
            x = gate(x, conj, gate(p, disj, q))
            y = gate(gate(y, conj, p), disj, gate(q, conj, y))
        elif i % 4 == 2:
            neg = signed(p, True)
            x = gate(gate(p, conj, x), disj, gate(neg, conj, q))
            y = gate(gate(p, implies, y), conj, gate(neg, implies, q))
        else:
            x = gate(gate(x, iff, p), iff, gate(q, iff, r))
            y = gate(gate(y, iff, r), iff, gate(p, iff, q))
        claim = combine(x, iff, y)
        cases.extend([claim, signed(claim, True)])
    circuit_names, values = zip(*columns)
    audit(binary, circuit_names, list(zip(*values)), cases, reversed(equations))

    # Denying a late output forces the previous output and every
    # side input. Evaluate all 256 rows independently, including each
    # shared intermediate signal. Reverse both equations and their order.
    columns = list(zip(names, zip(*valuations)))
    equations = []
    target = 0b01011011
    for i in range(96):
        op = conj if i % 2 else disj
        inputs = (columns[-1], columns[i % 8], columns[(i + 3) % 8],
                  columns[i // 2], columns[i // 3])
        # The target row forces both arms of each binary operation.
        terms = [signed(t, t[1][target] != (op == conj)) for t in inputs]
        body = terms[0]
        for term in terms[1:]:
            body = combine(body, op, term)
        flip = i % 3 == 0
        deny = i % 4 == 0
        wire = f"g{i}", signed(body, flip != deny)[1]
        columns.append(wire)
        a, b = signed(wire, flip), body
        eq = combine(a, iff, b) if i % 2 else combine(b, iff, a)
        formula, satisfied = signed(eq, deny)
        assert all(satisfied)
        equations.append(formula)
    circuit_names, values = zip(*columns)
    rows = list(zip(*values))
    cases = [signed(t, t[1][target]) for t in columns[-8:]]
    # Force the same outputs indirectly. Each rule must transmit the
    # value of its trigger before the circuit inputs can be inferred.
    for trigger, output in zip(columns[:4], columns[-4:]):
        a = signed(trigger, not trigger[1][target])
        b = signed(output, not output[1][target])
        na, nb = signed(a, True), signed(b, True)
        rules = (combine(a, implies, b), combine(nb, implies, na),
                 combine(na, disj, b), signed(combine(nb, conj, a), True))
        for rule in rules:
            cases.append(combine(rule, implies, na))
    # Neither side of the rule need be a literal. Denying the outer
    # implication fixes the inputs of its guard, including negated ones.
    for p, q, output in zip(columns[:4], columns[4:8], columns[-4:]):
        a = signed(p, not p[1][target])
        b = signed(q, not q[1][target])
        y = signed(output, not output[1][target])
        guard = combine(a, conj, b)
        opposite = signed(guard, True)
        rules = (combine(guard, implies, y), combine(signed(y, True), implies, opposite),
                 combine(opposite, disj, y), signed(combine(y, iff, opposite), True))
        for rule in rules:
            cases.append(combine(rule, implies, opposite))
    assert all(values.count(False) == 1 for _, values in cases)
    # In the other direction, a known output forces each original input.
    # A flipped conclusion must fail on exactly the row that enables it.
    for signal, output in zip(columns[:8], columns[-8:]):
        enabled = signed(output, not output[1][target])
        required = signed(signal, not signal[1][target])
        valid = combine(enabled, implies, required)
        altered = combine(enabled, implies, signed(required, True))
        assert all(valid[1]) and altered[1].count(False) == 1
        cases.extend([valid, altered])
    for premises in (equations, reversed(equations)):
        audit(binary, circuit_names, rows, cases, premises)

    # Each output supplies a choice and the fact that resolves it.
    # Only the first gate reads the initial input, so recovering its
    # value requires following the entire chain in reverse.
    columns = list(zip(names, zip(*valuations)))
    equations = []
    initial = previous = signed(columns[0], not columns[0][1][target])
    cases = []
    for i in range(96):
        side = columns[1 + i % 7]
        signal = signed(side, not side[1][target])
        if i % 4 == 0:
            choice = combine(signal, implies, previous)
        elif i % 4 == 1:
            choice = combine(previous, disj, signed(signal, True))
        elif i % 4 == 2:
            choice = signed(combine(signal, conj, signed(previous, True)), True)
        else:
            choice = combine(previous, iff, signal)
        previous = gate(choice, conj, signal) if i % 3 else gate(signal, conj, choice)
        if i >= 88:
            valid = combine(previous, implies, initial)
            altered = combine(previous, implies, signed(initial, True))
            assert all(valid[1]) and altered[1].count(False) == 1
            cases.extend([valid, altered])
    circuit_names, values = zip(*columns)
    rows = list(zip(*values))
    for premises in (equations, reversed(equations)):
        audit(binary, circuit_names, rows, cases, premises)

    # Each disjunction is false only when every literal is false.
    # The implication chain requires the opposite signs on all but
    # the final literal. Both have the same unique failing row, so
    # we can verify all 128 values without enumerating 2**128 rows.
    names = [f"p{i}" for i in range(128)]
    rows = [pattern * 32 for pattern in itertools.product((False, True), repeat=4)]
    cases = []
    for row in rows:
        false_at_row = [f"¬{p}" if v else p for p, v in zip(names, row)]
        true_at_row = [p if v else f"¬{p}" for p, v in zip(names, row)]
        values = tuple(candidate != row for candidate in rows)
        cases.append((" ∨ ".join(false_at_row), values))
        cases.append((" → ".join(true_at_row[:-1] + false_at_row[-1:]), values))
    audit(binary, names, rows, cases)

    # Falsifying the first 112 literals fixes the inputs. Each remaining
    # variable must equal an expression of seven of those inputs. Evaluate
    # these dependencies independently, reversing some equivalences.
    inputs = [row[:112] for row in rows]
    columns = list(zip(names, zip(*inputs)))
    constraints = []
    outputs = []
    for i, name in enumerate(names[112:]):
        a, b, c, d, e, f, g = columns[7 * i:7 * i + 7]
        left = combine(combine(a, operators[i % 4], b), iff, combine(c, implies, d))
        right = combine(e, operators[i // 4], combine(f, disj, g))
        expr, values = combine(left, iff, right)
        outputs.append(values)
        constraints.append(f"¬({expr} ↔ {name})" if i % 2 else f"¬({name} ↔ {expr})")
    rows = [xs + ys for xs, ys in zip(inputs, zip(*outputs))]
    cases = []
    for row in rows:
        literals = [f"¬{p}" if v else p for p, v in zip(names, row[:112])]
        # The inputs determine the same outputs even when their literals
        # come after every expression that depends on them.
        values = tuple(candidate != row for candidate in rows)
        cases.append((" ∨ ".join(literals + constraints), values))
        cases.append((" ∨ ".join(constraints + literals), values))
    audit(binary, names, rows, cases)

    # Compute 104 dependent outputs in forward order, then give Satori
    # the equations backwards. Each of the 24 input literals is fixed
    # by denying the conclusion. This leaves exactly one possible row.
    columns = columns[:24]
    equations = []
    for i, name in enumerate(names[24:]):
        a, b, c, d, e, f = columns[6 * (i % 4):6 * (i % 4) + 6]
        left = combine(combine(columns[-1], iff, columns[-2]), iff, combine(a, operators[i % 4], b))
        right = combine(combine(c, implies, d), operators[(i // 4) % 4], combine(e, disj, f))
        expr, values = combine(left, iff, right)
        columns.append((name, values))
        equations.append(f"{expr} ↔ {name}" if i % 2 else f"{name} ↔ {expr}")
    rows = list(zip(*(values for _, values in columns)))
    cases = []
    for row in rows:
        literals = [f"¬{p}" if v else p for p, v in zip(names, row[:24])]
        different = tuple(candidate != row for candidate in rows)
        cases.append((" ∨ ".join(literals), different))

        # Under those inputs all 104 outputs must match the independently
        # computed row. Negating the last output must give that row back.
        inputs = [p if v else f"¬{p}" for p, v in zip(names, row[:24])]
        outputs = [p if v else f"¬{p}" for p, v in zip(names[24:], row[24:])]
        given = " ∧ ".join(inputs)
        result = " ∧ ".join(outputs)
        cases.append((f"({given}) → ({result})", (True,) * len(rows)))
        cases.append((f"({given}) → ¬({outputs[-1]})", different))
    audit(binary, names, rows, cases, reversed(equations))


def audit(binary, names, valuations, cases, premises=()):
    context = "".join(f" (h{i} : {p})" for i, p in enumerate(premises))
    with tempfile.TemporaryDirectory(prefix="satori-truth-table-") as tmp:
        source = Path(tmp) / "propositions.sat"
        source.write_text("".join(
            f"+ prop_{i} ({' '.join(names)} : Prop){context} : {formula} := by auto\n"
            for i, (formula, _) in enumerate(cases)
        ), encoding="utf-8")
        result = subprocess.run(
            [binary, "check", "--no-cache", str(source)],
            capture_output=True, text=True, timeout=60, check=False,
        )

    passed = set()
    failed = set()
    witnesses = set()
    current = None
    witness = re.compile("  checked counterexample: " + ", ".join(f"{name} = (True|False)" for name in names))
    for line in result.stdout.splitlines():
        match = re.match(r"^✓ prop_(\d+) : ", line)
        if match:
            passed.add(int(match.group(1)))
            current = None
        match = re.match(r"^✗ line \d+ \(theorem prop_(\d+)\): ", line)
        if match:
            current = int(match.group(1))
            failed.add(current)
        match = witness.fullmatch(line)
        if match:
            valuation = tuple(value == "True" for value in match.groups())
            if current is None or valuation not in valuations or cases[current][1][valuations.index(valuation)]:
                raise SystemExit(f"incorrect witness for prop_{current}: {valuation}")
            witnesses.add(current)
    expected = {i for i, (_, values) in enumerate(cases) if all(values)}
    all_cases = set(range(len(cases)))
    if result.returncode != 1 or passed != expected or failed != all_cases - expected:
        bad = sorted(passed - expected)
        missed = sorted(expected - passed)
        missing = sorted(all_cases - passed - failed)
        print(f"truth-table audit failed: invalid accepted={bad}, valid missed={missed}, missing={missing}", file=sys.stderr)
        print(result.stderr, file=sys.stderr)
        raise SystemExit(1)
    if failed != witnesses:
        raise SystemExit(f"missing witnesses for {len(failed - witnesses)} cases")
    print(f"auto truth tables passed: {len(cases)} formulas, {len(expected)} valid, {len(witnesses)} checked witnesses")


if __name__ == "__main__":
    main()
