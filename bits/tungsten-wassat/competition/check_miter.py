"""Independently check a small ordered circuit with a disjunction of mismatches."""

import argparse
from pathlib import Path

from check_output import parse_cnf


def verify(nvars, clauses):
    # Group short clauses by their last variable in topological order.
    # For every assignment, the other literals of a clause either satisfy
    # it or force this variable. We need no gate types or solver trace.
    if not 1 <= nvars <= 8192:
        raise ValueError("unsupported variable count")
    constraints = [[] for _ in range(nvars + 1)]
    assertion = None
    for row in clauses:
        if len(row) >= 4 and assertion is None:
            assertion = row
            continue
        if len(row) not in (2, 3):
            raise ValueError("expected short definitions and a single output clause")
        v = max(map(abs, row))
        rest = [x for x in row if abs(x) != v]
        if len(rest) != len(row) - 1:
            raise ValueError("repeated output")
        constraints[v].append((v in row, rest))
    if not assertion:
        raise ValueError("missing output clause")
    inputs = [v for v in range(1, nvars + 1) if not constraints[v]]
    if len(inputs) > 24:
        raise ValueError("too many inputs")
    gates = [v for v in range(1, nvars + 1) if constraints[v]]
    # Python integers represent up to 65,536 assignments at once.
    low = min(16, len(inputs))
    mask = (1 << (1 << low)) - 1
    values = [0] * (nvars + 1)
    for i, v in enumerate(inputs[:low]):
        width = 1 << i
        values[v] = (mask // ((1 << width) + 1)) << width
    for batch in range(1 << (len(inputs) - low)):
        for i, v in enumerate(inputs[low:]):
            values[v] = mask if batch & (1 << i) else 0
        for v in gates:
            forced = [0, 0]
            for polarity, rest in constraints[v]:
                active = mask
                for x in rest:
                    active &= ~values[x] if x > 0 else values[-x]
                forced[polarity] |= active
            if forced[0] ^ forced[1] != mask:
                raise ValueError(f"variable {v} lacks a unique value")
            values[v] = forced[1]
        if any(values[x] if x > 0 else mask ^ values[-x] for x in assertion):
            raise ValueError("satisfying assignment in output comparison")
    return 1 << len(inputs)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    total = verify(*parse_cnf(parser.parse_args().cnf))
    print(f"s VERIFIED UNSAT ({total} assignments)")
