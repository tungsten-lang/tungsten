#!/usr/bin/env python3
"""Generate or replay a complete split tree on DIMACS forbidden tuples."""

import argparse
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "competition"))
from check_bounds import check_words, word_domains
from check_output import parse_cnf


def replay(nvars, clauses, trace):
    # Each byte selects one unassigned word. Visit every surviving value
    # in ascending order, closing a child only on a domain wipeout.
    # The verifier needs neither the generator's scores nor its ordering.
    _, domains, allowed = word_domains(nvars, clauses)
    nodes = 0

    def visit(remaining):
        nonlocal nodes
        split = trace.read(1)
        if not split or split[0] not in remaining:
            raise ValueError(f"missing or invalid split at node {nodes}")
        nodes += 1
        a = split[0]
        mask = remaining.pop(a)
        while mask:
            bit = mask & -mask
            mask ^= bit
            compatible = allowed[a][bit.bit_length() - 1]
            child = {}
            for b, domain in remaining.items():
                values = compatible[b] & domain
                if not values:
                    break
                child[b] = values
            else:
                if not child:
                    raise ValueError("unrefuted assignment")
                visit(child)

    visit(dict(enumerate(domains)))
    if trace.read(1):
        raise ValueError("trailing split")
    return nodes


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("write", "replay"))
    parser.add_argument("formula", type=Path)
    parser.add_argument("proof", type=Path)
    args = parser.parse_args()
    problem = parse_cnf(args.formula)
    if args.mode == "write":
        with args.proof.open("xb") as out:
            print(check_words(*problem, trace=out))
    else:
        with args.proof.open("rb") as src:
            print("VERIFIED UNSAT, splits", replay(*problem, src))
