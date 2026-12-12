# Filtering partial assignments in 32-input circuits

Wassat solved **242 of 400**, up 14 from the [SAT search sweep](sc2026-search.md).
It gained 17 circuit refutations and missed three SAT cases near the
cutoff. The harness found no wrong answers. This matches the total of
the [old release with stored assignments](assignment-retirement.md).
The two releases solved 53 different inputs apiece. Of the 84 former
lookup targets, the circuit sweep solved 23, down from 25 in the SAT
search sweep.

| Two seconds per input | Solved | Replayed SAT | Matched UNSAT | Timeouts | Unverified UNSAT | Mean PAR-2 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| SAT search | 228 | 127 | 101 | 158 | 14 | 1.878 s |
| Circuit filtering | 242 | 124 | 118 | 144 | 14 | 1.776 s |

All 17 of the previously timed-out 32-input miters finished in **0.48–1.19
seconds**, with a median of **0.85 seconds**. They comprise two Booth
multiplier circuits, eleven other multiplier miters and four SBDP cases.
The [per-instance comparison](sc2026-cubes-changes.csv) includes solve
times, exact assignment counts and independent replay times.

The three losses were `1x1x13_1x3x6_pair_2_1_1_4_2_0`, `vdw_4_8_n145`
and `x9-11033.sat`. All three had timed out on repeats in the previous
study. The common-net search changed after the full sweep. Its results
below are reported separately.

Both runs used the 400 public SC2026 main-track inputs, a release build
with `--fast`, and a two-second wall limit per formula on a shared Apple
M3 Max. The public inputs informed the tuning. The official limit was
5,000 seconds on different hardware. The harness checked SAT models
against the original files and counted fast UNSAT only when a verified
published verdict agreed. Timeouts and unverified answers each cost four
seconds in PAR-2.

## How Wassat rules out assignments

The circuit recognizer groups original clauses by output wire. It checks
both output values on every row of each local truth table. An internal
gate must have a unique output. The last table records when the asserted
value is **allowed**, including a row that permits either value.

The new search uses two 64-bit masks per wire. A set bit in the first
mask means the wire could be zero. A set bit in the other means it could
be one. A free input starts with both bits set. Each gate collects all
outputs that its inputs permit. Correlated wires can make the resulting
set too large. They cannot remove any output a real assignment produces.
A missing bit in the final permission mask therefore rules out every
completion of that partial assignment.

Wassat samples 256 assignments to choose which inputs to leave free. If
more than a quarter survive, it retains the original exhaustive walk.
Sampling only affects the choice of search. Every refutation covers all
assignments, starting again from scratch.

1. Fix 23 inputs and check all 8,388,608 prefixes, 64 at a time.
2. Split each survivor on three more inputs. A byte holds the eight
   extensions, so one word checks eight surviving prefixes.
3. Pack up to 2,048 surviving assignments to the 26 fixed inputs. For
   each pack the existing Gray-code evaluator visits all 64 assignments
   to the remaining six inputs. Each transition updates just the gates
   downstream of the changed input.

Workers claim disjoint blocks, flush their last partially filled pack and
publish the number of prefixes covered. A satisfying assignment, a short
walk or incomplete coverage prevents a refutation. File-DRAT mode continues
to skip this search.

Across the 17 circuits the exact walk covered 3,788,521,984 distinct
assignments, or 5.19% of the full search space. The two filters ruled
out the other 94.81%. On `bdmbwm_28_94` the same release took 6.24 seconds
with the filter disabled and 0.57 seconds with it enabled. The sequential
filtered run took 5.49 seconds. Both filtered runs sent 2,567,013 groups
to the exact walk. All three produced identical certificates.

## Independent replay

Each of the 17 emitted certificates matched the previous exhaustive
solver byte for byte. The [standalone checker](../competition/check_circuit.py)
recomputes each gate from its original clauses. It expresses the same
Boolean functions as polynomials over GF(2) and enumerates the full input
space in binary order. It uses neither filter nor Gray-code traversal.

Python remains the default. The optional `--native` checker generates
C from validated wire numbers, masks and polynomial expressions, then
runs Clang in a temporary directory. It packs up to nine inputs into
512-bit vectors and checks the number of completed blocks. Compiler
failure, a counterexample, or an incomplete run fails verification.

All 17 native replays succeeded, covering **73,014,444,032** assignments
across **43,965** gates. They took 2.17–2.89 seconds each including
compilation. On `bdmbwm_28_94` the default Python replay also succeeded
and took 346 seconds. The native replay took 2.48 seconds. Replay time
is separate from the two-second solver budget.

## Checks

- [x] Compare each new certificate with the previous exhaustive walk.
- [x] Replay the 17 certificates independently against the original CNFs.
- [x] Check both possible-value masks against every partial input for all
  one-, two- and three-input truth tables, plus six four-input tables.
- [x] Check the last prefix, the sign bit, partial words and a pack boundary.
- [x] Confirm that a parity circuit retains the original input order
  when the filter cannot eliminate any groups.
- [x] Reject refutations of single-solution circuits with positive and
  negative output assertions. Eight additional shuffled, renumbered
  trials also declined certification.
- [x] Verify two generated contradictions. One sent a single group of
  64 assignments to the exact walk. The other sent none.
- [x] Run the focused circuit and common-net specs. The compiled run
  passed 63 examples. The interpreter passed 57 using the repository's
  DIMACS test double. Six CDCL completion examples require compiled code.
- [x] Check both replay engines, including failures to compile or complete
  the native checker. All seven checker tests passed.
- [x] Run normal and forced raw differential checks. Each verified 86 SAT
  models and 62 UNSAT certificates.

## Common-net follow-up

The common-net walk proposes a mapping of squares and rotations from
one box to the other. A block move follows edges that already agree
on both surfaces. Starting it on a square with the same destination and
rotation reproduces the current layout. The walk now scores its initial
layout and skips those moves, unchanged swaps and redundant rotations.
Completion and original-clause replay still precede publication.

Three paired runs on `1x1x13_1x3x6_pair_2_1_1_4_2_0` used an eight-second
timeout and profiling. All six returned the same model, checked against
the original CNF, after 302,216 steps. Geometry evaluations fell from
252,018 to 85,605. Median wall time fell from 2.54 to 1.37 seconds.
The new times ranged from 1.31 to 1.76 seconds. A separate renumbering
test on `1x1x14_1x2x9_pair_2_2_0_3_2_1` also passed.

Exactly 16 inputs met the common-net worker's size conditions. A
two-second rerun of all 16 recovered the missed case in 1.37 seconds
and retained the other win in 0.58 seconds. The other 14 timed out.
The 400-input table above retains the original sweep's rows.

In a second focused run the installed binary again solved all 17 new
circuits and three 28-input controls. All 20 finished within 1.17 seconds.
`vdw_4_8_n145` and `x9-11033.sat` timed out again.

## Reproduction

Run from the checkout root with the [verified corpus](../README.md) in
place. The solver exits 20 when it produces a refutation. Local run
logs are under `build/benchmarks/sc2026/replacements/`. The full runs
used `wassat-repair13.csv` and `wassat-cubes.csv`. The focused runs
used `wassat-nets.csv` and `wassat-nets-control.csv`.

```sh
bit=bits/tungsten-wassat
dir="$PWD/build/benchmarks/sc2026"
export SC2026_CACHE="$dir/metadata"
solver="$dir/wassat-filtered"
bin/tungsten compile "$bit/bin/wassat.w" --out "$solver" --release --lto --fast
python3 "$bit/benchmarks/sc2026.py" run --dir "$dir/main" --solver "$solver" --timeout 2 > "$dir/filtered.csv"
python3 "$bit/benchmarks/sc2026.py" compare "$dir/filtered.csv"

set -- "$dir"/main/bdmbwm_28_94--*.cnf
WASSAT_PROFILE=1 "$solver" certify "$1" --circuit "$dir/filtered.cert" || test "$?" = 20
python3 "$bit/competition/check_circuit.py" --native "$1" "$dir/filtered.cert"
WASSAT_MITER_CUBES=0 "$solver" certify "$1" --circuit "$dir/full.cert" || test "$?" = 20
cmp "$dir/full.cert" "$dir/filtered.cert"

python3 "$bit/competition/check_circuit_test.py"
python3 "$bit/benchmarks/structural_unsat_test.py" "$solver"
```
