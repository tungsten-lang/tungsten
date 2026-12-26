#!/usr/bin/env python3
"""Audit the count split. Optionally replay every case with check_extensions."""

import argparse
from pathlib import Path
import subprocess


def header(stream):
    fields = stream.readline().split()
    if len(fields) != 4 or fields[:2] != [b"p", b"cnf"]:
        raise ValueError("expected DIMACS beginning with the header")
    n, m = map(int, fields[2:])
    if n < 1 or m < 0:
        raise ValueError("invalid DIMACS dimensions")
    return n, m


def additions(source, query):
    # The benchmark is canonical DIMACS. Require an identical clause
    # stream, including order, and a clean boundary before the new gates.
    with source.open("rb") as original, query.open("rb") as augmented:
        base, count = header(original)
        total, length = header(augmented)
        last = b""
        lines = 0
        while chunk := original.read(1 << 20):
            if augmented.read(len(chunk)) != chunk:
                raise ValueError("changed original clauses")
            lines += chunk.count(b"\n")
            last = chunk[-1:]
        if lines != count or last != b"\n":
            raise ValueError("expected one line per original clause")
        rows = []
        for line in augmented:
            row = list(map(int, line.split()))
            if not row or row.pop() != 0 or any(not 0 < abs(x) <= total for x in row):
                raise ValueError("invalid added clause")
            rows.append(row)
    if length != count + len(rows):
        raise ValueError("wrong clause count")
    return base, total, rows


def counter(base, total, rows, width):
    # Require a fresh, acyclic AND definition at every new variable.
    # No restriction on an original variable may be hidden among them.
    gates = {}
    i = 0
    for v in range(base + 1, total + 1):
        inputs = []
        while i < len(rows) and len(rows[i]) == 2 and rows[i][0] == -v:
            x = rows[i][1]
            if abs(x) >= v:
                raise ValueError("forward reference in counter")
            inputs.append(x)
            i += 1
        if not inputs or i >= len(rows) or rows[i] != [v, *(-x for x in inputs)]:
            raise ValueError("incomplete counter gate")
        gates[v] = inputs
        i += 1

    # A comparator inserts the larger Boolean at the current position
    # and carries the smaller one forward. Check both outputs, without
    # assuming the extracted instruction semantics are correct.
    first = total + 1 - width * (width - 1)
    if first not in gates or len(gates[first]) != 2:
        raise ValueError("missing first comparator")
    level = [-gates[first][0]]
    slots = level.copy()
    v = first
    for _ in range(1, width):
        if len(gates[v]) != 2:
            raise ValueError("missing insertion input")
        carry = -gates[v][1]
        slots.append(carry)
        updated = []
        for x in level:
            if gates[v] != [-x, -carry] or gates[v+1] != [x, carry]:
                raise ValueError("invalid OR/AND comparator")
            updated.append(-v)
            carry = v + 1
            v += 2
        level = updated + [carry]
    if len(set(slots)) != width or any(not base < x < first for x in slots):
        raise ValueError("expected distinct slot gates")
    return gates, level, rows[i:]


def audit(source, width, cases):
    if width < 2 or not cases:
        raise ValueError("expected width >= 2 and at least one query")
    common = None
    remaining = set(range(width + 1))
    for kind, k, query in cases:
        if not 0 < k <= width or kind not in ("exact", "upper") or (kind == "upper" and k == width):
            raise ValueError("invalid count condition")
        gates, level, units = counter(*additions(source, query), width)
        if common is not None and gates != common:
            raise ValueError("different counter definitions")
        common = gates
        expected = [[level[k-1]]] if kind == "exact" else []
        if k < width:
            expected.append([-level[k]])
        if units != expected:
            raise ValueError("unexpected threshold clauses")
        remaining.difference_update([k] if kind == "exact" else range(k+1))
    return sorted(remaining)


def verify(source, width, cases, checker):
    # Each model extends through the shared definitions and must satisfy
    # at least one condition. Only successful replay of *all* the supplied
    # refutations of these extensions justifies the unrestricted result.
    cases = list(cases)
    missing = audit(source, width, cases)
    if missing:
        raise ValueError(f"uncovered counts {missing}")
    proofs = [(query, query.with_suffix(".drat")) for _, _, query in cases]
    for _, proof in proofs:
        if not proof.is_file():
            raise ValueError(f"missing proof {proof}")
    for query, proof in proofs:
        result = subprocess.run([checker, query, proof], capture_output=True, text=True)
        if result.returncode or not result.stdout.startswith("s VERIFIED UNSAT ("):
            raise ValueError(f"failed proof for {query} ({result.stderr.strip() or 'no verification'})")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path)
    parser.add_argument("width", type=int)
    parser.add_argument("--verify-with", type=Path, metavar="CHECKER",
                        help="require complete coverage and run check_extensions on each .cnf and its addition-only .drat")
    for kind in ("upper", "exact"):
        parser.add_argument("--" + kind, nargs=2, action="append", default=[], metavar=("COUNT", "CNF"))
    args = parser.parse_args()
    cases = [(kind, int(k), Path(p)) for kind in ("upper", "exact") for k, p in getattr(args, kind)]
    if args.verify_with:
        verify(args.original, args.width, cases, args.verify_with.resolve())
        print("s VERIFIED UNSAT", args.original, "using", len(cases), "conditional proofs")
    else:
        missing = audit(args.original, args.width, cases)
        print("Audited queries", len(cases), "counts outside their conditions", missing)
        print("Each query still requires independent proof replay.")
