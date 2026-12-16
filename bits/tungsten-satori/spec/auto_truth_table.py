#!/usr/bin/env python3
"""Check auto against truth tables: python3 auto_truth_table.py SATORI_BINARY.

Run from the Tungsten root. This independently checks every implication between
two formulas built from p, q, their negations, and one binary connective.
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
    formulas = base[:]
    operators = (
        ("∧", lambda p, q: p and q),
        ("∨", lambda p, q: p or q),
        ("→", lambda p, q: not p or q),
        ("↔", lambda p, q: p == q),
    )
    for (left, a), (right, b) in itertools.product(base, repeat=2):
        for symbol, op in operators:
            formulas.append((f"({left} {symbol} {right})", tuple(op(x, y) for x, y in zip(a, b))))

    cases = []
    for (left, a), (right, b) in itertools.product(formulas, repeat=2):
        cases.append((f"({left} → {right})", tuple(not x or y for x, y in zip(a, b))))

    with tempfile.TemporaryDirectory(prefix="satori-truth-table-") as tmp:
        source = Path(tmp) / "propositions.sat"
        source.write_text("".join(
            f"+ prop_{i} (p q : Prop) : {formula} := by auto\n"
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
    for line in result.stdout.splitlines():
        match = re.match(r"^✓ prop_(\d+) : ", line)
        if match:
            passed.add(int(match.group(1)))
            current = None
        match = re.match(r"^✗ line \d+ \(theorem prop_(\d+)\): ", line)
        if match:
            current = int(match.group(1))
            failed.add(current)
        match = re.fullmatch(r"  checked counterexample: p = (True|False), q = (True|False)", line)
        if match:
            valuation = tuple(value == "True" for value in match.groups())
            if current is None or cases[current][1][valuations.index(valuation)]:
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
