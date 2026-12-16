#!/usr/bin/env python3
"""Write or replay a structural UNSAT certificate bound to an original CNF."""

import argparse
import hashlib
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "competition"))
import check_bounds
import check_circular
import check_signed_product
import check_word_reach
from check_output import parse_cnf

FAMILIES = ("words", "circular", "signed", "plane", "parity", "tensor", "square")


def evaluate(path, family, proof, replay):
    if family == "words":
        values, programs = check_word_reach.extract(*check_word_reach.unpack(path))
        check = check_word_reach.replay_reach if replay else check_word_reach.check_reach
        return check(values, programs, proof)
    if family == "circular":
        return check_circular.check_circular(path, proof["gap"], proof, replay=replay)
    if family == "signed":
        return check_signed_product.check_signed(parse_cnf(path)[1], proof, replay=replay)
    if family not in FAMILIES:
        raise ValueError("unsupported proof family")
    return check_bounds.CHECKS[family](*parse_cnf(path), certificate=proof, replay=replay)


def header(path, family):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return {"version": 1, "family": family, "cnf_sha256": digest.hexdigest()}


def generate(path, family, output, gap=None):
    certificate = header(path, family)
    proof = {}
    if family == "circular":
        if gap is None:
            raise ValueError("a circular proof requires --gap")
        proof["gap"] = gap
    message = evaluate(path, family, proof, False)
    if not proof:
        raise ValueError("no proof produced")
    with output.open("x") as stream:
        json.dump(dict(certificate, proof=proof), stream, separators=(",", ":"), sort_keys=True)
        stream.write("\n")
    return message


def verify(path, family, artifact):
    data = json.loads(artifact.read_text())
    proof = data.pop("proof")
    if data != header(path, family) or not isinstance(proof, dict) or not proof:
        raise ValueError("invalid certificate or wrong input")
    return evaluate(path, family, proof, True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("write", "replay"))
    parser.add_argument("family", choices=FAMILIES)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("artifact", type=Path)
    parser.add_argument("--gap", type=int, help="proposed minimum separation for writing a circular proof")
    args = parser.parse_args()
    if args.mode == "write":
        print("Generated", generate(args.cnf, args.family, args.artifact, args.gap))
    else:
        print("VERIFIED UNSAT", verify(args.cnf, args.family, args.artifact))
