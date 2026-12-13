# SC2026 finite-domain reductions

Wassat solved **249 of 400** inputs, up seven from the
[circuit sweep](sc2026-cubes.md). It kept every previous solve.
All [seven gains](sc2026-reductions-changes.csv) were SAT models that
passed replay on the original input. The number of former lookup targets
solved by search rose from **23 to 27 of 84**.

| Two seconds per input | Solved | Replayed SAT | Matched UNSAT | Timeouts | Unverified UNSAT | Mean PAR-2 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Circuit filtering | 242 | 124 | 118 | 144 | 14 | 1.776 s |
| Finite-domain reductions | 249 | 131 | 118 | 137 | 14 | 1.694 s |

The earlier full sweep predates the common-net change in `74d1b3e3`.
That change recovered one case. A second, `vdw_4_8_n145`, had varied
around the cutoff on earlier runs. The other five gains were two
station assignments, two baseball coverage problems and `x9-10032.sat`.

Both runs used release binaries with `--fast` and a two-second wall
limit per input on a shared Apple M3 Max. The public main-track inputs
informed the tuning. The official limit was 5,000 seconds on different
hardware. The harness checked every SAT model against the original
clauses and counted fast UNSAT only when a verified published verdict
agreed. It found no wrong answers. Timeouts and unverified UNSAT answers
each cost four seconds in PAR-2.

## Comparing with the landed build

Two refinements followed the build used for the full sweep. Wassat now
orders variables by their occurrences in four-row blocks. It also counts
how many values a single choice in a neighbouring domain can exclude.
The earlier calculation reversed this relationship and could leave a
domain with no value at restoration, missing a solution.

I ran the final release and `74d1b3e3` on the same
[18 inputs](sc2026-reductions-focused.csv) at the same two-second limit.
The final build solved **7 of 18**, up from **2 of 18**. The five gains
took 0.38–1.12 seconds each. The results on all 18 agreed with the full
sweep. The full-track table above uses the original sweep timings.

I repeated the five gains twice more on both builds. Including the first
comparison, the final build returned 15 checked models in 15 attempts.
The landed build returned two. The table gives elapsed seconds for each
trial. A dash means the harness timed out the solver.

| Input | `74d1b3e3` | Final build |
| --- | --- | --- |
| `51-136961` | — / — / — | 1.122 / 1.111 / 1.121 |
| `56-126575` | — / — / — | 0.981 / 0.980 / 0.969 |
| `baseballcover11with22_and2positions` | — / — / 2.014 | 0.385 / 0.325 / 0.326 |
| `baseballcover11with25_and6positions` | — / — / — | 0.377 / 0.327 / 0.319 |
| `x9-10032.sat` | — / 1.080 / — | 0.602 / 0.589 / 0.594 |

The harness sets a two-second subprocess timeout and measures elapsed
time around the call, including launch overhead. It accepted the
2.014-second result on the third trial. All solves in both full sweeps
finished within two seconds.

## Correctness of the four-row transformation

The four rows `A ∪ C`, `A ∪ B`, `B ∪ D`, `C ∪ D` require a value
in each row. That means either both A and D have selected values or
both B and C do. A third occupied quadrant is possible. The old lift
introduced one Boolean selector per block and assumed that every selected
value belonged to the same diagonal. On a constructed SAT formula that
requires three occupied quadrants, `74d1b3e3` returned UNSAT in fast mode.
The [generated test](../benchmarks/quad_lift_test.py) reproduces a false
UNSAT on case 6 with the default seed on that build. Setting
`WASSAT_COLORING=0` disables the transformation.

Wassat now checks each variable against the original negative binary
clauses. A variable must exclude every member of at least one quadrant
on the other diagonal. Thus choosing it makes that diagonal impossible.
Every original model then extends to the selectors. Repeated exclusions
count once. If the check fails, Wassat keeps the original formula.

For accepted blocks, the selector requires a value in each active
quadrant, covering all four rows. A selected value implies its selector
polarity, which rules out every pair across the two diagonals. These
implications let Wassat drop the original positive rows and those cross
pairs. It retains other exclusions and checks the projected assignment
against every original clause. This cuts the transformed formula for
`x9-10032.sat` from 6,298 clauses to 3,400.

Wassat sorts variables by the first and second quadrants that contain
them, assigning a number on first encounter. Distinct
pairs give a stable ordering even when the input variables are renamed.
The output step maps each choice back to its original variable.

The original numbering already followed this order on the three
four-row inputs in the focused run. A renumbered `x9-10032.sat` timed
out with the earlier order. With the new order, six permutations solved
in 0.68–0.75 seconds. Each model passed both the renamed and original
clause checks.

## Search changes

- **Coverage quotas.** A short search decodes aliases and sequential
  counters before Wassat builds large parity and gate indexes. A deadline
  miss can still use the longer search alongside CDCL. The worker checks
  its entire reconstructed model, including counter variables.
- **Sparse domains.** For each pair of domains, take the largest number
  of values in one that any single choice in the other can exclude.
  Sum those upper bounds over active neighbours. If the sum is smaller
  than the number of allowed values, this domain can always be filled
  later. Remove it, subtract its contributions from its neighbours and
  repeat. Restore the removed domains in reverse order. In a profile of
  `51-136961`, the search set aside 599 of 1,451 domains. On `56-126575`
  it set aside 669 of 1,393.
- **Conflict repair.** The first weighted walk temporarily forbids
  returning to a choice it just left, unless doing so beats the best
  conflict count. A move can now cross a plateau. The search keeps
  noisy restarts and verifies the restored model against the input.
- **Preprocessing.** Once Wassat verifies a partition into domains, it
  uses only exclusions between different domains to estimate whether
  bounded variable addition is worthwhile. The quadratic number of
  within-domain pairs had triggered over a second of work on formulas
  whose compressed versions Wassat ultimately discarded.
- **Boolean blocks.** When the only binary exclusions are the ones inside
  exact-one pairs, the block search has no other domains to prune.
  A limit on residual clause visits lets watched propagation take over
  earlier. Exhaustion leaves the formula undecided.

## Correctness checks

The [four-row test](../benchmarks/quad_lift_test.py) exhaustively checks
an eight-variable core with two overlapping blocks. Independent blocks
bring the input up to the normal size threshold. The test varies missing
and repeated exclusions and renumbers half the formulas. Both runs
agreed with the oracle on all 640 formulas. Wassat transformed 312 of
them and kept the other 328 in their original form. Each group included
both SAT and UNSAT cases.

All eight [renumbering cases](../benchmarks/assignment_regression_test.py)
passed. Two differential runs, at default settings and with `WASSAT_RAW_AT=0`,
each checked 86 SAT models and 62 UNSAT proofs. The bounded variable
addition test agreed with exhaustive search on 300 more formulas.

## Reproducing the checks

Run from the repository root with the unpacked main track and metadata
in the [benchmark directories](../README.md).

```sh
export SC2026_CACHE="$PWD/build/benchmarks/sc2026/metadata"
export WASSAT="$PWD/bits/tungsten-wassat/bin/wassat"
python3 bits/tungsten-wassat/benchmarks/quad_lift_test.py
CASES=512 SEED=20261212 python3 bits/tungsten-wassat/benchmarks/quad_lift_test.py
python3 bits/tungsten-wassat/benchmarks/assignment_regression_test.py \
  --dir build/benchmarks/sc2026/main --solver "$WASSAT" --timeout 2
python3 bits/tungsten-wassat/benchmarks/sc2026.py run \
  --dir build/benchmarks/sc2026/main --solver "$WASSAT" --timeout 2 \
  --cohort bits/tungsten-wassat/docs/sc2026-reductions-focused.csv
python3 bits/tungsten-wassat/benchmarks/sc2026.py run \
  --dir build/benchmarks/sc2026/main --solver "$WASSAT" --timeout 2
```
