#!/usr/bin/env python3
"""Check the compact search against the original signed gate definitions."""

import argparse
from pathlib import Path
import subprocess
import tempfile


def prefix_replay(solver, checker, cnf, proof):
    # The six repeated gates require fresh definitions. Outputs 11 and
    # 12 both require 9 and -1, regardless of the value of input 10.
    rows = []
    for v in range(4, 10):
        rows.extend([[1, -v], [2, -v], [3, -v], [-1, -2, -3, v]])
    rows += [[9, -11], [-1, -11], [10, -11], [-9, 1, -10, 11],
             [-10, -12], [-1, -12], [9, -12], [10, 1, -9, 12],
             [9, -13], [10, -13], [-9, -10, 13], [-13], [-1, -2, 3]]
    header = f"p cnf 13 {len(rows)}\n"
    body = "".join(" ".join(map(str, row)) + " 0\n" for row in rows)
    cnf.write_text(header + body)
    result = subprocess.run([solver, "prefix", "1000", cnf, proof],
                            capture_output=True, text=True, timeout=10)
    assert result.returncode == 10 and "c blocked 11 12 0" in result.stdout.splitlines(), result
    assert cnf.read_text() == header + body
    # The negative output unit forbids both inputs together. It
    # cannot exclude 11 and 12 on its own by unit propagation.
    cnf.write_text(f"p cnf 13 {len(rows)+1}\n" + body + "11 12 0\n")
    empty = proof.with_name("empty.drat")
    empty.write_text("0\n")
    control = subprocess.run([checker, cnf, empty, "-f", "-w"],
                             capture_output=True, text=True, timeout=10)
    assert "s VERIFIED" not in control.stdout.splitlines(), control
    with proof.open("a") as stream:
        stream.write("0\n")
    replay = subprocess.run([checker, cnf, proof, "-f", "-w"],
                            capture_output=True, text=True, timeout=10)
    assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), replay


def rank_replay(solver, checker, cnf, proof, query_bin, proof_bin):
    rows = []
    n = 0

    def conjunction(*inputs, negate=False):
        nonlocal n
        n += 1
        y = -n if negate else n
        rows.extend([x, -y] for x in inputs)
        rows.append([-x for x in inputs] + [y])
        return n

    def mux(c, x, y):
        nonlocal n
        n += 1
        rows.extend([[-x, -c, n], [x, -c, -n], [-y, c, n], [y, c, -n]])
        return n

    def buffer(cycles):
        nonlocal n
        rows.clear()
        n = 1 + 4 * cycles
        valid = 1
        redirects = list(range(2 + 3 * cycles, n + 1))
        for i, redirect in enumerate(redirects):
            stall, choice, pred = range(2 + 3*i, 5 + 3*i)
            single = conjunction(-stall, choice)
            dual = conjunction(-stall, -choice)
            hold = conjunction(valid, -redirect)
            pair = conjunction(-pred, -redirect)
            valid = mux(stall, hold, mux(single, -redirect, mux(dual, pair, valid)))
        for _ in range(4):
            causes = [conjunction(-redirects[-2], -redirects[-1], x) for x in (2, 4, 5, 7)]
            redirects.append(conjunction(*[-x for x in causes], negate=True))
        return valid

    def run(mode="rank"):
        body = "".join(" ".join(map(str, row)) + " 0\n" for row in rows)
        cnf.write_text(f"p cnf {n} {len(rows)}\n" + body)
        return subprocess.run([solver, mode, "1000", cnf, proof],
                              capture_output=True, text=True, timeout=10)

    # Check a single stream against the original formula with no counter
    # assumptions. Repeated pairs force sharing across comparison groups.
    for cycles, zero_open in ((7, False), (2, True)):
        buffer(cycles)
        bad = conjunction(2, -2)
        groups = []
        for _ in range(2 * cycles):
            x = conjunction(3, 4, 5)
            y = conjunction(3, 4, 6)
            same = conjunction(-x, -y, bad, negate=True)
            groups.append(conjunction(same, -9 if zero_open else -bad))
        top = conjunction(*[-x for x in groups], negate=True)
        rows.append([-top])
        for mode, fixed in (("slots", cycles), ("grouped", cycles - 1)):
            result = run(mode)
            if zero_open:
                # Every nonempty slot pattern implies -9. Setting 9 makes
                # every comparison false and is a model with zero survivors.
                assert result.returncode == 0 and "s UNKNOWN" in result.stdout, result
                assert not proof.exists()
            else:
                assert result.returncode == 20 and "s UNSATISFIABLE" in result.stdout, result
                stream = proof.read_text().splitlines()
                assert stream.count("c wassat paths") == stream.count("c wassat cover") == 1
                assert not any(line.startswith("d ") for line in stream)
                blocks = stream[stream.index("c wassat paths")+1:stream.index("c wassat cover")]
                assert sum(len(line.split()) == 2 for line in blocks) == 3**fixed
                replay = subprocess.run([checker, cnf, proof, "-f", "-w"],
                                        capture_output=True, text=True, timeout=10)
                assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), replay
            decision = subprocess.run([solver, mode, "1000", cnf], capture_output=True, text=True, timeout=10)
            assert decision.returncode == result.returncode, decision

    # With both redirects and all their causes clear, input 6 decides
    # whether the final cycle contributes one instruction or two. Only
    # that ending admits a model. Skipping its checks would be unsound.
    for choice in (6, -6):
        buffer(2)
        witness = conjunction(-8, -9, -2, -4, -5, choice, -7)
        bad = conjunction(2, -2)
        groups = [conjunction(-witness, -bad) for _ in range(4)]
        top = conjunction(*[-x for x in groups], negate=True)
        rows.append([-top])
        assert run().returncode == 10
        result = run("grouped")
        assert result.returncode == 0 and "s UNKNOWN" in result.stdout, result
        assert not proof.exists()

    valid = buffer(2)
    before = len(rows)
    original_n = n
    if query_bin is not None:
        # The unrestricted formula is satisfiable when redirect 9
        # suppresses every slot. A count of two forces -9. Only the
        # second comparison can then contradict the negative unit.
        impossible = conjunction(2, -2)
        # Both comparisons offer a write-control probe on 1. The
        # first is allowed to fail, the second is a tautology.
        term = conjunction(mux(1, 2, 3), 4)
        partial = conjunction(-term, -2, -3, -4, -5, negate=True)
        complete = conjunction(-term, -2, -3, -4, impossible, negate=True)
        groups = [conjunction(complete, -9) if i == 1 else conjunction(partial, impossible)
                  for i in range(4)]
        top = conjunction(*[-x for x in groups], negate=True)
        rows.append([-top])
        control = run()
        assert control.returncode == 10 and not proof.exists(), control
        question = cnf.with_name("exact.cnf")
        exact = subprocess.run([query_bin, "exact", "2", cnf], capture_output=True, text=True, timeout=10)
        assert exact.returncode == 0 and exact.stdout.startswith("p cnf "), exact
        question.write_text(exact.stdout)
        for mode in ([], ["paths"], ["terms"], ["basis"], ["selectors"], ["fanout"], ["writes"], ["components"]):
            result = subprocess.run([proof_bin, *mode, "2", "1000", cnf, proof],
                                    capture_output=True, text=True, timeout=10)
            assert result.returncode == 0 and "c excluded count 2" in result.stdout, result
            replay = subprocess.run([checker, question, proof, "-f", "-w"],
                                    capture_output=True, text=True, timeout=10)
            assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), replay
            with_slot = subprocess.run([proof_bin, *mode, "1", "1000", cnf, proof],
                                       capture_output=True, text=True, timeout=10)
            assert with_slot.returncode == 0 and "c count 1 open" in with_slot.stdout, with_slot
            assert not proof.exists()
        del rows[before:]
        n = original_n

    rows.extend([[valid], [2, 3], [-2, 3], [2, -3], [-2, -3]])
    closed = run()
    assert closed.returncode == 20, closed
    replay = subprocess.run([checker, cnf, proof, "-f", "-w"],
                            capture_output=True, text=True, timeout=10)
    assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), replay
    rows.pop()
    opened = run()
    assert opened.returncode == 10 and not proof.exists(), opened
    model = next(line.split()[1:] for line in opened.stdout.splitlines() if line.startswith("v "))
    assignment = list(map(int, model[:-1]))
    assert sorted(map(abs, assignment)) == list(range(1, n + 1))
    assert all(any(lit in assignment for lit in row) for row in rows)
    # Damage the last redirect gate. Recognition should now decline.
    rows.pop(-5)
    unknown = run()
    assert unknown.returncode == 0 and "s UNKNOWN" in unknown.stdout and not proof.exists(), unknown


def gates():
    # Several layers of shared pairs. Gates 8 and 9 have opposite signs.
    inputs = [1, -2, 3, -4, 5, -6, 7]
    rows = []
    for v in range(8, 21):
        y = v if v % 2 else -v
        rows.extend([x, -y] for x in inputs)
        rows.append([-x for x in inputs] + [y])
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("solver", type=Path)
    parser.add_argument("drat_trim", type=Path)
    parser.add_argument("--rank-tools", type=Path, nargs=2, metavar=("QUERY", "PROOF"))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        cnf = Path(tmp) / "input.cnf"
        proof = Path(tmp) / "proof.drat"

        def run(rows, budget, output=proof):
            text = f"p cnf 20 {len(rows)}\n" + "".join(" ".join(map(str, row)) + " 0\n" for row in rows)
            cnf.write_text(text)
            result = subprocess.run([args.solver.resolve(), "whole", str(budget), cnf, output],
                                    capture_output=True, text=True, timeout=10)
            assert cnf.read_text() == text
            return result

        rows = gates() + [[9, -8], [-9, 8]]
        closed = run(rows, 1000)
        assert closed.returncode == 20 and "s UNSATISFIABLE" in closed.stdout, closed
        assert proof.read_text().splitlines()[-1] == "0"
        replay = subprocess.run([args.drat_trim.resolve(), cnf, proof, "-f", "-w"],
                                capture_output=True, text=True, timeout=10)
        assert replay.returncode == 0 and "s VERIFIED" in replay.stdout.splitlines(), replay

        # Reusing the output path must not leave the preceding proof in place.
        opened = run(rows[:-1], 1000)
        assert opened.returncode == 10 and not proof.exists(), opened
        model = next(line.split()[1:] for line in opened.stdout.splitlines() if line.startswith("v "))
        assert model[-1] == "0"
        assignment = list(map(int, model[:-1]))
        assert sorted(map(abs, assignment)) == list(range(1, 21))
        assert all(any(lit in assignment for lit in row) for row in rows[:-1])

        proof.write_text("stale\n")
        limited = run(rows, 1)
        assert limited.returncode == 0 and "s UNKNOWN" in limited.stdout and not proof.exists(), limited
        alias = run(rows, 1000, cnf)
        assert alias.returncode not in (0, 10, 20), alias
        assert not list(Path(tmp).glob("*.tmp.*"))
        prefix_replay(args.solver.resolve(), args.drat_trim.resolve(), cnf, proof)
        tools = [p.resolve() for p in args.rank_tools] if args.rank_tools else [None, None]
        rank_replay(args.solver.resolve(), args.drat_trim.resolve(), cnf, proof, *tools)
    print("Verified DRAT proofs, rank splits, prefix exclusions, original model, conflict cutoff and output protection")


if __name__ == "__main__":
    main()
