# SC2026 main-track coverage

Wassat has replayed a model for **every one of the 84 former assignment
lookups**. Starting at 52, the [two-second comparison](sc2026-layers.md)
added 23 and [longer searches](sc2026-exchanges.md) added nine. The
models are computed from the input. These experiments used public
benchmark instances during development.

Across the full track, **386 of 400** inputs have a replayed model, a
published UNSAT match or an independent UNSAT check. Wassat still has
14 open cases. Two results used [project scheduling hints](sc2026-frontier.md#project-scheduling)
derived from external PSPLIB descriptions and verified against each CNF.
The [coverage table](sc2026-coverage.csv) includes all 400
GBD identifiers, the published verdict where available and the individual
run times. Filter `checked_status` for `open` to get the remaining inputs.
The [follow-up report](sc2026-frontier.md) covers the 34 inputs that
were open at 366. The [next pass](#three-new-sat-models) added three
checked models for inputs without a published verdict. The
[latest trials](#coloring-and-row-splitting) added one SAT
model and one published UNSAT match.

## Two seconds per input

Each row below is one complete run. The release binaries used the
local [competition harness](../benchmarks/sc2026.py) in fast mode on
a shared developer laptop. SC2026 used a 5,000-second limit and different
hardware. These are local measurements. They include startup and exclude
the independent model and proof checks.

| Build | Replayed SAT | Published UNSAT matches | Scored / 400 | Unscored UNSAT | Timeouts | PAR-2 (s) | Former lookups / 84 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [Starting release](sc2026-arcs-main.csv) | 155 | 117 | 272 | 14 | 114 | 1.5431 | 51 |
| [Extended trajectories](sc2026-layers.md) | 181 | 117 | 298 | 14 | 88 | 1.2870 | 75 |
| Circular bounds (`qtr3`) | 182 | 121 | 303 | 18 | 79 | 1.2321 | 75 |
| Tensor rank (`rank2`) | 131 | 87 | 218 | 13 | 169 | 2.0982 | 47 |
| Even covers (`even4`) | 183 | 122 | 305 | 25 | 70 | 1.2149 | 74 |
| [Follow-up (`mask1`)](sc2026-frontier-main.csv) | 181 | 121 | 302 | 26 | 72 | 1.2062 | 75 |

The `mask1` run scored **302**. All 26 unscored UNSAT answers have
independent checks, giving **328 checked decisions**. Compared with
`even4`, it gained the 25-vertex Ramsey instance, `ex095_8`,
`ntil-90d-46` and openstacks. It missed six other inputs, including
two clique checks that took under 70 ms in `even4`. There were no
incorrect models or disagreements with published verdicts. The
[repeat trials](sc2026-frontier.md#full-sweep-and-shorter-retries) recovered all six
with the same binary and limit. They also solved the formula chain and
interval packing, bringing the two-second total across runs to 336.

The `even4` run scored **305**, up 33 from the starting release.
Its 25 unscored UNSAT answers all passed independent checks, giving
**330 checked decisions** in that run. Compared with `qtr3`, it gained
`13.normalised`, `shuffling-1` and the 7 by 9 square grid, plus seven
unscored UNSAT results. It missed `ntil-90d-46`, previously solved
in 1.43 seconds in the trajectory run.

The starting cohort solved 52 in isolation and 51 during the full run.
The `rank2` sweep overlapped severe system load, with timeouts even on
short inputs from earlier runs. Several searches and independent checks
shared the machine during `even4`. Timing and which worker wins can vary.

The regular Ramsey check was added after `even4`. A separate run
(`reg2-retired2`) solved 75 of 84 at two seconds.
No later result replaces a row from a complete run. Labels such as
`reg2` and `even4` identify local release builds.

The coverage table's `status_2s`, `solve_2s` and `lane_2s` refer to
`even4`. The [latest full run](sc2026-frontier-main.csv) uses the
same `instanceid` keys and preserves the harness scores. Columns in
the coverage table prefixed with `qtr3_` or `rank2_` give the corresponding
measurements for those builds. An empty lane indicates a timeout or a solver
response without a lane identifier. The harness scores SAT only after
model replay and UNSAT only against a published UNSAT verdict. An
`unsat-unverified` row gets the same four-second penalty as a timeout,
including when we check it separately. PAR-2 is the mean of the scored
durations and penalties. We kept the harness's elapsed times and timeout
decisions, including elapsed times just over two seconds when the subprocess
returned successfully.

## Coverage across runs

The [focused runs](sc2026-retries.csv) include unsuccessful attempts
from the same batches. Each row is keyed by run and full instance ID.
The [extended runs](sc2026-extended.csv) give separate grid and station
timings. The final six columns of the coverage table select one successful
run per input, preferring the shortest **external limit**, then the
full `even4` sweep at that limit. The selection uses multiple builds and
attempts. It has no single-run time or PAR-2. The two-second total
also includes the independently checked results listed below. `rank1-closing2`
records an inconclusive tensor trial. `rank2-confirm2` includes the
corrected decoder and all seven results of that retry.

| Limit | Additional replayed SAT | Additional published UNSAT matches | Additional offline UNSAT checks | Cumulative |
| ---: | ---: | ---: | ---: | ---: |
| 2 s | 187 | 126 | 26 | 339 |
| 10 s | 5 | 14 | 0 | 358 |
| 30 s | 0 | 1 | 0 | 359 |
| 60 s | 3 | 2 | 0 | 364 |
| 120 s | 0 | 1 | 0 | 365 |
| 180 s | 1 | 2 | 0 | 368 |
| 240 s | 0 | 4 | 1 | 373 |
| 300 s | 0 | 1 | 0 | 374 |
| 600 s | 8 | 0 | 1 | 383 |
| 900 s | 0 | 2 | 0 | 385 |
| 1,800 s | 1 | 0 | 0 | 386 |

All 191 published SAT instances have replayed models. Of the 163 published
UNSAT instances, 153 have matching results. Of the 46 inputs without
a published verdict, 14 have replayed models and 28 have independent
UNSAT checks. The remaining 14 comprise 10 published UNSAT and
four without a published verdict. Published matches alone do not establish
independent proof replay.

The single-worker `sqrt-mitern168` trial finished in 51.73 seconds
under a 120-second limit. A separate DRAT run produced a refutation.
Unhinted checking exceeded 180 seconds. After adding propagation hints,
Wrat verified all 222,690 additions in LRAT format. The proof run and
offline checking time are excluded from the trial.

Single-worker trials also matched the published UNSAT verdicts
on `newpol23-4` and `newpol32-4`
in 28.25 and 87.58 seconds. They had limits of 180 and 240 seconds.
`w19-20.0` timed out after 180 seconds. The single-worker run on
`coreMQTT_MQTT_ProcessLoop.dimacs` matched the published UNSAT
verdict in 296.17 seconds under a 300-second limit. The `T90`
and `T92` trials timed out at 300 seconds each. The Green–Tao trial
timed out at 240 seconds.

Of the 70 timeouts in `even4`, nine have a result in a different
two-second run. They are `ntil-90d-46`, the 25-vertex Ramsey instance,
the four short [follow-up results](sc2026-frontier.md) and the three
SAT results below.
Another 47 have results at higher limits. The
slowest of the additional SAT results was the size-47 grid at
523.03 seconds.

## Three new SAT models

The `orbit4-local2` release trial ran the three inputs separately with
the default fast portfolio and a two-second limit. Times exclude the
independent harness replay. All three inputs had timed out in `even4`.
The earlier `orbit3-terms180` runs on `AProVE07-01` and
`AProVE07-26-sc2007` both timed out after 180 seconds.

| Input | Search | Seconds | Clauses replayed |
| --- | --- | ---: | ---: |
| `soelberg_unit_223` | `unit_orbits` | 0.063768 | 328,719 |
| `MM-23-2-2-3-B` | `brent` | 0.622056 | 117,207 |
| `EDP3-60000` | `discrepancy` | 1.151089 | 4,571,725 |

* **Group-ring units.** The XOR components partition the pairwise AND
  gates by product. The identity row and column let Wassat recover
  inverses. It tries order-four symmetries motivated by
  [Gardam, section 4](https://arxiv.org/abs/2312.05240), cancels equal
  monomials over F2 and searches the remaining parity equations.
  On this input 55 Boolean choices and 92 search nodes yielded two
  supports of size 29.
* **Matrix multiplication.** The solver reconstructs the tensor axes
  from signed gates and parity equations. Starting from the 27 ordinary
  products, it applies flips and merges to reach rank 23. It then searches
  invertible changes of basis and matches terms to the forced coefficients
  using the symmetry described by
  [Palladinos, section 5](https://arxiv.org/abs/2607.29291). The eighth
  generated decomposition gave a match. The solver stores neither a
  decomposition nor a basis triple.
* **Discrepancy.** For completely multiplicative signs, the sum along
  stride `d` equals the ordinary prefix sum times the sign at `d`.
  [Konev and Lisitsa](https://cgi.csc.liv.ac.uk/~konev/pdf/KonevL15.pdf)
  study this restriction. Wassat starts with the nonprincipal character
  modulo three, assigning −1 to the prime three. It retains the last
  balanced prefix before a violation and searches for larger prime signs
  using bounds on the change to each prefix. This left 5,918 prime
  choices in a 60,057-variable CNF with 243,651 clauses. The solver
  reconstructs the original counters for every stride.

All three searches only propose models. An expired search, an inconsistent
restriction or a failed replay returns control to the rest of the solver.
To repeat the trial, use the [reproduction commands](sc2026-frontier.md#reproduction)
through the definition of `run_selection`, then run

```sh
select_run orbit4-local2
run_selection 2
```

## Coloring and row splitting

The `apex2-local60` release ran each input separately with the default
fast portfolio and a 60-second external limit. Both had timed out in
the two-second sweep. The public inputs informed the search settings.

| Input | Search | Seconds | Verification |
| --- | --- | ---: | --- |
| `GreenTao_2-3-7_13850` | `monochrome_walk` | 41.142564 | Model replay on all 5,739,033 clauses |
| `w19-20.0` | `row_split` | 17.444295 | Published UNSAT match |

**Green–Tao.** Treat false variables as selected vertices. Every negative
row needs at least one selected vertex, and no positive triple can have
three. Fixing pure positive variables to true leaves 739,436 triples and
1,671 negative rows in two components. The walk samples a violated row,
then favors flips that break fewer satisfied rows. When repairing a
triple it also favors flips that repair several triples at once. It
updates the affected pairs incrementally and shares a 64-million-flip
limit across components. The solver stores no coloring. An earlier
release (`apex1-local60`) also passed replay in 43.750119 seconds.
After a random renumbering of all 13,849 variables, the search used
the same 56,119,366 flips. Both the renumbered model and its translation
back to the original labels passed replay.

**Positive rows.** Unit propagation, probing both polarities and
removing clauses subsumed by binary exclusions reduced `w19-20.0`
from 2,079,807 clauses to 93,661 over 1,550 variables. Any model must
select at least one free variable in an unsatisfied positive clause.
Wassat uses trial propagation to choose such a clause and branches on
each choice. The cases may overlap. Propagation closed some branches
early, leaving 362 cases at depth six. Four workers reused learned
clauses across their own assumption queries. All 362 returned UNSAT.
The one-worker run (`apex2-one120`) matched in 115.702572 seconds.
The runs did not produce a proof for independent replay.

Both searches skip proof requests and finite conflict budgets.
To repeat the trials, follow the [reproduction commands](sc2026-frontier.md#reproduction)
through the definition of `run_selection`, then run

```sh
select_run apex2-local60
run_selection 60
select_run apex2-one120
WASSAT_SEQUENTIAL=1 run_selection 120
```

## Regression checks

The `apex2` build passed all seven new examples compiled and interpreted,
two sets of 172 differential cases, the structural checks and 104
[generated proposals](../benchmarks/model_proposal_test.py). Only the two
inputs above passed the initial size and clause distribution checks for
the new searches among the 400 original inputs. On 240 generated small
formulas, the row split returned 101 SAT
and 43 UNSAT decisions and declined 96 cases. The walk returned 38 models.
All decisions agreed with exhaustive enumeration. Both searches skipped
the two competition inputs with a one-conflict budget in fast and DRAT
modes.

The three `orbit4` searches passed 12 compiled and 12 interpreted examples.
The release passed two sets of 172 differential cases and all 96
[generated proposals](../benchmarks/model_proposal_test.py), including
signed, shuffled matrix circuits. A separately permuted and complemented
copy of the competition matrix input passed replay before and after
translation to the original numbering. All three inputs produced valid
models in DRAT mode, with no proof file left behind. With a one-conflict
limit, fast and DRAT modes skipped the searches and returned `UNKNOWN`.

The `reg2` build passed two sets of 150 [differential cases](../benchmarks/differential.py),
including model and proof checks. Five seeds produced 460
[proposal tests](../benchmarks/model_proposal_test.py). The
[signed-product test](../benchmarks/signed_product_test.py) compared
the solver and the independent verifier against exhaustive simulation
of five small miters and 15 faulty variants. Eight additional SAT
tests replayed the models on both the transformed CNFs and their originals.

## Additional algorithms

* [Binary counters](../lib/counter_cover/decoder.w) account for shortened
  XOR encodings. If forcing inputs to zero contradicts the circuit, at
  least one of them must be selected. An extra row of that form guided
  `shuffling-1` to a checked model. All three shuffling cases passed in
  one focused two-second run. The [split multiplier](../lib/split_adders.w)
  probes the carry behavior of isolated adders to recover bit weights
  when inputs are permuted. Every proposed factorization is evaluated on
  the intact circuit.
* [Even covers](../lib/even_cover.w) verify a hitting-set upper bound from
  local comparator truth tables. Summing the inequalities cancels internal
  wires. A vector in the nullspace of the incidence
  matrix over GF(2) splits each edge either 2 + 2 or 4 + 0. Enumerate
  sufficiently large independent subsets of one side. A mixed edge with
  two vertices present forbids its other pair. Swap the sides to cover
  every possible distribution of an independent set of the required size.
  On the 7 by 9 grid the counter permits 27 marked cells. Exhausting
  55,888 first-side subsets rules out 36 unmarked cells avoiding all 308
  squares. The sequential and parallel searches agreed. Another
  3,418 small cases matched exhaustive subset enumeration.
* [Regular Ramsey graphs](../lib/ramsey_regular.w) require complete clique
  families and [checked degree counters](../lib/ramsey_degrees.w). In a
  12-regular graph on 25 vertices without a four-clique or independent
  five, a vertex's neighbors form a triangle-free graph with degrees three
  or four. The degree-three vertices are independent. Enumeration with
  symmetry breaking leaves 63 local graphs. The search enumerates the
  possible connections from each of the remaining twelve vertices, then
  asks which multisets meet all degree requirements. Each of 222 such
  completions forces an adjacent pair to have more than four common
  neighbors. The earlier 240-second trial timed out. The new run took
  0.068 seconds. Seeds 19, 71 and 97 preserved both this result and the
  grid result under variable renaming. Six damaged Ramsey inputs failed
  the structural check.

## Independent checks for the 25 unscored answers in `even4`

The checks for additional inputs without published verdicts are in
the [follow-up report](sc2026-frontier.md#independent-checks).

The [earlier report](sc2026-crossings.md#reproduction) gives checks for
14 cases, including four Wrat replays and an exhaustive circuit check.
The other eleven use the original clauses as follows.

| Inputs | Check |
| --- | --- |
| `SC21_Timetable_C_512` | 34 courses need 88 events in 86 cells. |
| `genurq7Sat` | The vertex-cover demand across 98 cliques is 272. No vertex contributes to more than two, so 135 vertices supply at most 270. |
| `mp1-Nb7T08` | The binary tensor of shape 7 by 7 by 13 has a matrix flattening of rank 13. Eight products contribute rank at most eight. |
| `cabp-V` at gaps 331 and 333 | Two neighborhoods require 194 positions in 183 labels and 79 in 73 respectively. |
| `cabp-T` at gap 145 | In the 592-position circle, all six cyclic orders of the four forced classes exceed capacity. |
| Both `quad_res` cases | Eliminating carries gives a square congruence. The targets 763369627 modulo 23926813007 and 8045114537 modulo 49234146253 are quadratic nonresidues. |
| `smulo128` | Check all 16,384 product coefficients, sign handling and the equivalence of the overflow predicates. |
| `128.smt2` and `168.smt2` | Even allowing transitions from any stage, the 1,220 and 1,335 admissible initial values reach at most 12 of 14 and 18 of 19 required words. |

For the [quarter argument](../lib/cyclic_quarters.w), four mutually
separated positions around a circle of size 4q have gaps between k and
k + 4(q − k). Each step between two of the positions differs from an
integer number of quarters by at most 3(q − k). On a cycle of length L
with 3L(q − k) < q, the quarter advances must sum to zero modulo four.
The checker uses these short cycles to validate the class assignment.
Paths advancing one class in both directions within d steps leave at
most 2d(q − k) + 1 positions for one class. Each possible order violates
one of these bounds. The three additional `cabp-M` checks below verify
published results by bounding the total gap of a clique.

## Reproduction

Use the [verified main-track download](../README.md) and run from the
repository root. The current binary contains all of the searches above.
Build labels in the CSVs identify historical measurements.

```sh
bit=bits/tungsten-wassat
corpus=build/benchmarks/sc2026/main
export SC2026_CACHE=build/benchmarks/sc2026/metadata
bin/tungsten compile "$bit/bin/wassat.w" --out "$bit/bin/wassat" --release --lto --fast
python3 "$bit/benchmarks/sc2026.py" run --dir "$corpus" \
  --solver "$bit/bin/wassat" --solverid wassat --timeout 2
```

The [former cohort](sc2026-layers.md#reproduction) and the [nine longer
runs](sc2026-exchanges.md#reproduction) have dedicated commands. For
a retry, select its full identifiers from the focused CSV. Use the
recorded limit and set `WASSAT_SEQUENTIAL=1` for the single-worker runs
marked 1 in the `sequential` column. This example repeats the two new
structural checks.

```sh
selection=$(mktemp)
python3 - "$bit/docs/sc2026-retries.csv" reg2-local2 > "$selection" <<'PY'
import csv, sys
with open(sys.argv[1]) as stream:
    print("instanceid")
    for row in csv.DictReader(stream):
        if row["run"] == sys.argv[2]:
            print(row["instanceid"])
PY
python3 "$bit/benchmarks/sc2026.py" run --dir "$corpus" \
  --solver "$bit/bin/wassat" --solverid wassat-local --timeout 2 --cohort "$selection"
```

To repeat the eight perturbed model checks, run

```sh
python3 "$bit/benchmarks/assignment_regression_test.py" --dir "$corpus" \
  --seed 103 --timeout 10 --cases 001 Circuit_multiplier36 toughsat_22bits_0 \
  bench_1277.smt2 ACG-20-10p1 bp5_CSO.normalised ntil-90d-44 as-p41-l15-o10-567
```

Run the independent checks for the additional inputs separately.
The [other fourteen checks](sc2026-crossings.md#reproduction) require
the same corpus.

```sh
python3 "$bit/competition/check_bounds.py" timetable "$corpus"/SC21_Timetable_C_512*.cnf
python3 "$bit/competition/check_bounds.py" cover "$corpus"/genurq7*.cnf
python3 "$bit/competition/check_bounds.py" tensor "$corpus"/mp1-Nb7*.cnf
for input in "$corpus"/quad_res*.cnf
do
  python3 "$bit/competition/check_bounds.py" square "$input"
done
python3 "$bit/competition/check_signed_product.py" "$corpus"/smulo128*.cnf
for input in "$corpus"/128.smt2--*.cnf "$corpus"/168.smt2--*.cnf
do
  python3 "$bit/competition/check_word_reach.py" "$input"
done
for gap in 331 333 145 36 37 39
do
  python3 "$bit/competition/check_circular.py" "$corpus"/cabp-*-*rnd-k"$gap"--*.cnf --gap "$gap"
done
```
