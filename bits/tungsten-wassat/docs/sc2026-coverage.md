# SC2026 main-track coverage

The later [single-configuration run](sc2026-uniform.md) reached
400/400 in one fresh sweep, with a maximum of 2,495.752105 seconds.
The tables below preserve the earlier experiments across builds.

Wassat has replayed a model for **every one of the 84 former assignment
lookups**. Starting at 52, the [two-second comparison](sc2026-layers.md)
added 23 and [longer searches](sc2026-exchanges.md) added nine. The
models are computed from the input. These experiments used public
benchmark instances during development.

Across the full track, **400 of 400** inputs have checked results.
Wassat produced 207 replayed SAT models and 193 UNSAT decisions.
Of the UNSAT decisions, 163 matched published verdicts and the other 30
passed independent checks. The [coverage table](sc2026-coverage.csv)
lists the GBD identifier, evidence and timing for each result.

This is cumulative local coverage across builds, settings and time
limits. [Every selected run](#timed-retries) finished under the
5,000-second competition limit with that timeout or a shorter one.
Two scheduling runs used [hints](sc2026-frontier.md#project-scheduling)
from external PSPLIB descriptions, verified against each CNF.
One [GreenTao search](#greentao-progression-search) used a published
starting seed and historical ordering.

The [follow-up report](sc2026-frontier.md) covers the 34 inputs that
were open at 366. The [next pass](#three-new-sat-models) added three
checked models for inputs without a published verdict. The
[coloring and row splitting trials](#coloring-and-row-splitting) added one SAT
model and one published UNSAT match. [Circuit comparisons](#guarded-circuit-comparisons)
and [roster counting](#roster-counting) added two more UNSAT matches.
Longer T90, T92 and T97 runs, [guarded congruence closure](#guarded-congruence-closure),
[functional circuit elimination](#functional-circuit-elimination),
[product cancellation](#boolean-product-cancellation) and
[projected assertions](#projected-assertions) raised the total
to 205 SAT and 190 UNSAT. Two longer runs with stable search brought
the UNSAT total to 192. [Truth table circuits](#truth-table-circuits)
added the 206th replayed model. A [sorting network projection](#sorting-network-projection)
brought the UNSAT total to 193. GreenTao added the 207th model.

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
| 2 s | 187 | 126 | 27 | 340 |
| 10 s | 5 | 15 | 0 | 360 |
| 30 s | 0 | 1 | 0 | 361 |
| 60 s | 3 | 3 | 0 | 367 |
| 120 s | 0 | 2 | 0 | 369 |
| 180 s | 1 | 2 | 0 | 372 |
| 240 s | 0 | 4 | 1 | 377 |
| 300 s | 1 | 2 | 0 | 380 |
| 600 s | 8 | 1 | 1 | 390 |
| 900 s | 0 | 2 | 0 | 392 |
| 1,800 s | 1 | 0 | 0 | 393 |
| 3,600 s | 1 | 2 | 0 | 396 |
| 5,000 s | 0 | 3 | 1 | 400 |

All 191 published SAT instances have replayed models, and all 163
published UNSAT instances have matching results. Of the 46 inputs
without a published verdict, 16 have replayed models and 30 have
independent UNSAT checks. A published match alone does not establish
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
and `T92` trials timed out at 300 and 900 seconds each. A sequential
`crest2-t3600` run matched the published UNSAT verdicts for `T92.2.0`
in 1,991.417398 seconds and `T90.2.0` in 2,937.282849 seconds. The
harness reported no lane name for either result.
The Green–Tao trial timed out at 240 seconds.
At 5,000 seconds, `crest2-ser5000` timed out on `AProVE07-01`,
`g2-T97.2.1`, `grs-96-192` and `sat-bench-trig-bhaskara`. The
circuit searches below subsequently closed three of those four inputs.
For `g2-T97.2.1`, a sequential 10,000-second run with `spire6` also
timed out. The [`spire7-chrono10000` run](sc2026-frontier.md) used staged
preprocessing and chronological backtracking on the original CNF. It
matched the published UNSAT verdict in 6,425.401128 seconds, beyond
the 5,000-second competition limit. A separate stable-search run matched
that verdict in 11,712.983851 seconds. The harness reported no lane name
for either run.

With a 14,400-second limit, the `spire7-stable14400` run on
`b76b9699c2de` matched the published UNSAT verdict in 8,119.847521
seconds. The harness recorded the heavy-preprocessed arm of the raw
CDCL race. In sequential mode the workers run one at a time.

The same configuration timed out on `d9fe50de72fb`. The
[`spire7-stage18000` run](sc2026-frontier.md) used staged preprocessing
and stable search on the original CNF. It matched the published UNSAT
verdict in 13,925.191658 seconds. The harness reported no lane name.
These were the three inputs whose first successful runs exceeded the
competition time limit.

Of the 70 timeouts in `even4`, ten have a result in a different
two-second run. They are `ntil-90d-46`, the 25-vertex Ramsey instance,
the four short [follow-up results](sc2026-frontier.md), the three
SAT results below and `AProVE07-26-sc2007`.
The other 60 have results at higher limits. The slowest of the
additional SAT results was the GreenTao progression search at
550.772136 seconds.

## Timed retries

The [focused retries](sc2026-retries.csv) used the original files with
recomputed GBD identifiers, `--fast` and one worker at a time. The
harness enforced a 5,000-second wall-clock timeout on each process,
including parsing and preprocessing. Of 16 attempts, eight matched the
published UNSAT verdicts and eight timed out. The successful attempts
have no independent proof replay. Times on this shared M3 Max vary
with load.

| Input | Previous seconds | Selected retry | Selected seconds | Best seconds |
| --- | ---: | --- | ---: | ---: |
| `g2-T97.2.1` | 6,425.401128 | `limit4-chrono5000` | 3,236.054794 | 3,236.054794 |
| `b76b9699c2de` | 8,119.847521 | `limit1-heavy5000` | 3,500.826581 | 3,500.826581 |
| `d9fe50de72fb` | 13,925.191658 | `limit5-core5000` | 3,769.697281 | 2,899.772870 |

Both builds on `g2-T97.2.1` used the same staged preprocessing and
chronological backtracking as `spire7-chrono10000`. The Clang run
finished first. The Cinder run `limit1-chrono5000` took 4,659.106943
seconds. Both final searches propagated 21,601,257,316 literals in
1,058,599 conflicts and made 82,498,997 decisions.

The [search settings](sc2026-frontier.md#timed-retry-settings) for
`limit1-heavy5000` give the solver on the heavily preprocessed formula
more time per turn. That worker finished after 7,147,529 conflicts.
The Clang run `limit5-reserve5000` on the same input took 3,772.862048
seconds. With more space for watched literals and less vivification,
the worker rebuilt its watch lists 533 times compared with 46,490 in
the first run, but needed 11,008,688 conflicts.

On `d9fe50de72fb`, the original staged settings timed out with
Cinder and finished in 3,884.074867 seconds with Clang. The selected
retry `limit5-core5000` disabled promotion of learned clauses to lower
glue scores, doubled the initial watch pool capacity and reduced the
vivification budget. The final search took 11,368,947 conflicts.
All three selected retries used the existing clause reduction policy
without an age limit.

`limit5-share5000` took 3,228.708254 seconds on `d9fe50de72fb`.
It used the same watch reserve and vivification budget as `limit5-core5000`,
left glue promotion enabled and shared parity definitions as described
below. It finished after 8,527,560 conflicts and 1,143,292,453
propagations, compared with 2,428,617,391 propagations for
`limit5-core5000`. The measured difference includes both search changes
and variation in machine load.

**The fastest run on `d9fe50de72fb` took 2,899.772870 seconds.**
`limit6-short5000` kept learned clauses of up to six literals and
let longer ones expire after 16,000 conflicts without use. It used
the normal watch pool and no parity factoring. It took 22,288,248
conflicts but ended with only 25,617 live learned clauses, compared
with 116,110 for `limit5-core5000`. The coverage table retains the
first success at the same timeout. The retry table includes the
later improvements.

To check the cumulative result against the published metadata, run
the audit from the repository root. It checks both the elapsed time
and the enforced timeout of each selected run. Older attempts remain
in the retry records.

```sh
SC2026_CACHE="$PWD/build/benchmarks/sc2026/metadata" \
  python3 bits/tungsten-wassat/benchmarks/sc2026.py audit --within 5000
```

## Measuring the search

The two smaller inputs with long search times contain hundreds of
complete parity tables. [Sharing pair parities](detour-review.md#december-2026-follow-up)
reduced the prepared input for `d9fe50de72fb` from 30,109 clauses to
14,241 and for `b76b9699c2de` from 30,882 to 14,502. The starting counts
include units and equivalences from gate closure.

The table compares **350,000 conflicts** in each staged search. The
window is 16,000 conflicts since the last use. The last two rows per
input use the watch pool size and normal clause retention of
`limit5-share5000`. Changing only
parity factoring reduced propagations by 36% and 32% respectively.
Each run stopped without a decision. Only complete runs on the original
CNF count towards coverage.

The aggressive window protected only clauses of up to three literals
from expiration. It timed out on **both** inputs, with and without parity sharing.
On `d9fe50de72fb`, the Clang run with both options reached 66 million
conflicts without a verdict. Faster propagation can come at the cost
of having to rediscover useful clauses. Aging and parity factoring are
both opt-in. With aging enabled the solver now keeps the usual
six-literal protection unless explicitly overridden.

| GBD prefix | Search | Live learned clauses | Propagations |
| --- | --- | ---: | ---: |
| `d9fe50de72fb` | Baseline | 34,256 | 79,924,518 |
| `d9fe50de72fb` | Window, keep up to six literals | 12,630 | 82,117,497 |
| `d9fe50de72fb` | Aggressive window | 9,776 | 81,996,203 |
| `d9fe50de72fb` | Aggressive window and shared pairs | 9,634 | 53,279,036 |
| `d9fe50de72fb` | Double watch pool | 34,353 | 82,125,011 |
| `d9fe50de72fb` | Double pool and shared pairs | 33,791 | 52,517,222 |
| `b76b9699c2de` | Baseline | 33,428 | 76,931,238 |
| `b76b9699c2de` | Window, keep up to six literals | 12,127 | 83,538,349 |
| `b76b9699c2de` | Aggressive window | 9,974 | 73,660,586 |
| `b76b9699c2de` | Aggressive window and shared pairs | 9,841 | 50,933,883 |
| `b76b9699c2de` | Double watch pool | 33,480 | 75,731,912 |
| `b76b9699c2de` | Double pool and shared pairs | 33,586 | 51,534,753 |

To reproduce the comparison on either original CNF, set `cnf` to its path
and run from the checkout root. The budget applies only to the prepared
solver. The benchmark omits the CLI's scout.

```sh
bin/tungsten compile bits/tungsten-wassat/benchmarks/prop_bench.w \
  --out /tmp/prop-bench --clang --release --lto --fast
(
  export WASSAT_KSEARCH=1 WASSAT_KCHRONO=1 WASSAT_STABLE_ONLY=1
  export WASSAT_SEQUENTIAL=1 WASSAT_KVIVIFY_EFFORT=2
  unset WASSAT_WATCH_EXTRA
  export WASSAT_LEARNED_WINDOW=0 WASSAT_PARITY_FACTOR=0
  /tmp/prop-bench "$cnf" 350000 0 staged
  export WASSAT_LEARNED_WINDOW=16000 WASSAT_LEARNED_KEEP_SIZE=6
  /tmp/prop-bench "$cnf" 350000 0 staged
  export WASSAT_LEARNED_KEEP_SIZE=3
  /tmp/prop-bench "$cnf" 350000 0 staged
  WASSAT_PARITY_FACTOR=1 /tmp/prop-bench "$cnf" 350000 0 staged
  export WASSAT_LEARNED_WINDOW=0 WASSAT_WATCH_EXTRA=100
  /tmp/prop-bench "$cnf" 350000 0 staged
  WASSAT_PARITY_FACTOR=1 /tmp/prop-bench "$cnf" 350000 0 staged
)
```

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

## Guarded circuit comparisons

`oski15a01b15s_opt` previously timed out at 900 seconds. Two fast-mode
runs on the original CNF matched the published UNSAT verdict. Neither
run produced an independently replayable proof.

| Run | External limit | Seconds |
| --- | ---: | ---: |
| `crest1-local180` | 180 s | 91.661421 |
| `crest2-local120` | 120 s | 72.395220 |

The asserted output is a disjunction of 11 signals. One term has the
form `enable AND (left XOR right)`. With the enable signal off, only
the other terms can make the output true. With it on, the solver also
checks whether either conjunction can hold while the other fails.

For each value of the enable signal, Wassat simulates the circuit to
find candidate equivalences. It substitutes a signal only after ruling
out both possible disagreements using the gates that feed the pair.
It then expands disjunctions and checks the resulting literals with
incremental CDCL. The second build separates direct comparisons from
large disjunctions to reduce the number of unrelated decision variables.
Across both branches it closed all 27,608 checks. The public input
informed development and was the only input in the 400 to pass admission.

Use the [reproduction commands](sc2026-frontier.md#reproduction)
through the definition of `run_selection` with each corresponding release.

```sh
select_run crest2-local120
run_selection 120
select_run crest1-local180
run_selection 180
```

## Roster counting

On `atco_enc1_opt2_20_12`, the original clauses require at least 280
hours across 60 days. The checked work windows and a penalty budget
of 12 allow at most 278. This matches the published UNSAT verdict.
These fast-mode runs did not emit an independent clausal proof.

The existing counting worker finished in 14.464669 seconds in a
sequential `crest2` trial. A default retry timed out at 60 seconds.
The worker has its own ten-second deadline. It was scanning all
6,595,658 clauses repeatedly across 12 candidate rosters.

`spire1` indexes positive pairs and groups auxiliary clauses by
component. For each candidate it checks which components touch
unselected primary variables and skips those components. The final
bound still uses exact matches against original clauses. In isolated
release tests the counting step fell from 9.00 to 3.52 seconds.
With a 60-second external limit, the full default run took 13.294361
seconds and the sequential run took 13.760033 seconds.

After the [reproduction setup](sc2026-frontier.md#reproduction), run

```sh
select_run spire1-local60
run_selection 60
select_run spire1-ser60
WASSAT_SEQUENTIAL=1 run_selection 60
```

## Guarded congruence closure

The `spire2-local300` release run on `grs-96-192` matched published
UNSAT in 44.996368 seconds. This fast-mode result has no independent
proof replay.

The decoder verifies every clause of each gate. The 5,348 multiplexers
have four defining clauses apiece, just like the 272,349 parity gates.
Checking both data inputs distinguishes them. The solver splits on
frequently used controls, including a nested conditional. Within each
branch, it groups equalities by guard and builds separate equivalence
classes under the guard and its negation. When two literals agree in
both cases, the solver can merge them throughout that branch.

Those merges expose more equalities in successive shift stages.
Wassat rewrites the original clauses and runs CDCL on each remaining
formula. The standalone release check closed eight branches with
6,340 conflicts in total. Admission and testing used the public corpus.

After the [reproduction setup](sc2026-frontier.md#reproduction), run

```sh
select_run crest2-t3600
WASSAT_SEQUENTIAL=1 run_selection 3600
select_run spire2-local300
run_selection 300
```

## Functional circuit elimination

`AProVE07-01` matched the published UNSAT verdict in 6.599252 seconds
under a 60-second limit. A retry at ten seconds took 7.512853 seconds.
Both ran on the original CNF in fast mode without proof replay.

The [decoder](../lib/functional_circuit.w) checks the clauses of each
gate. It finds pairs of assertions that depend on the same input bits.
For each candidate output word it orders those bits last in a
[decision diagram](../lib/relation_bdd.w). After fixing the other
inputs, the remaining diagram must force each output bit in turn.
This check covers every assignment of the other inputs. A missing bit,
two possible values or no solution rules out that substitution.

Wassat replaced 68 words containing 286 of the 336 input bits. The
remaining assertions had no common solution over the 50 free bits.
The public input informed development. After the
[reproduction setup](sc2026-frontier.md#reproduction), run

```sh
select_run spire3-local10
run_selection 10
select_run spire3-local60
run_selection 60
```

## Boolean product cancellation

The `spire4-local2` release returned UNSAT on `AProVE07-26-sc2007`
in 0.281090 seconds. The earlier `spire2` build timed out after 5,000
seconds on the same input in sequential mode. With no published verdict,
the harness recorded `unsat-unverified` and charged the full timeout penalty.
The coverage table counts the result after separate certificate replay.

The [circuit decoder](../lib/product_circuit.w) checks binary aliases,
AND definitions and parity equations. It finds 223 assertions comparing
sums of Boolean products. A negated conjunction of 114 equality signals
requires at least one of 20 comparisons to be strict. Ordered decision
diagrams verify each comparison and the implications covering these
signals. The products are allowed to vary independently during this check.

Write a comparison as a difference that must be nonnegative. Multiplying
it by a product of input bits preserves this condition. The
[weight search](../lib/product_balance.w) looks for a nonnegative
combination of these differences in which every product cancels. Each
comparison covering the strict condition needs a positive weight without
a multiplier. The sum would therefore be strictly positive, contradicting
the cancellation. Wassat uses floating point to find candidate weights
and checks the final identity with integers.

The [independent checker](../benchmarks/verify_product_balance.py)
reads the original CNF and the solver's input wire choices and weighted
rows. It reconstructs the gates and minimizes each proposed difference
over all assignments satisfying the assertion. It also checks the
strict lower bounds and replays all cancellations with integers. The
certificate used 146 inequalities, 362 positive weights and 838 distinct
products. The public input informed development.

After the [reproduction setup](sc2026-frontier.md#reproduction), run

```sh
select_run spire4-local2
run_selection 2
set -- "$corpus"/AProVE07-26-sc2007--*.cnf
proof=$(mktemp)
WASSAT_PRODUCT_DUMP=1 "$bit/bin/wassat" --fast "$1" > "$proof" || test "$?" -eq 20
python3 "$bit/benchmarks/verify_product_balance.py" "$1" "$proof"
```

## Projected assertions

The `spire5-local1000` release matched the published UNSAT verdict on
`sat-bench-trig-bhaskara` in 289.354348 seconds. After a watch repair
fix, `spire6-local600` repeated that result in 225.381786 seconds.
The public input informed development. The earlier 900-second search
had timed out.

The [splitter](../lib/assertion_split.w) starts with a wide clause near
the circuit outputs. Complete AND definitions and signed aliases
expand its 14 literals into 45 alternatives. Each alternative implies
a set of unit assumptions. Wassat traces their dependencies back to
the inputs and keeps the associated constraints on arithmetic witnesses.
The largest case has 113,314 of the original 618,715 variables. A
refutation of this weaker formula excludes the alternative. All 45
closed with preprocessing and CDCL. The published match supplies the
external check for this fast-mode run.

After the [reproduction setup](sc2026-frontier.md#reproduction), run

```sh
select_run spire5-local1000
run_selection 1000
select_run spire6-local600
run_selection 600
```

## Truth table circuits

The sequential `spire10-table300` run found a model for `c615d49f3578`
in 50.737800 seconds under a 300-second limit. The harness replayed
the model against all 224,197 clauses of the original CNF. There is
no published verdict for this input.

The [circuit search](../lib/table_circuit.w) groups non-unit clauses
by the variable of their first literal. For each group it checks that
every assignment to the other variables forces exactly one output value.
It sorts definitions by dependency, folds constants and uses Shannon
expansion to evaluate the truth tables in blocks of up to 4,096 assignments.
Here 55,308 definitions leave 800 input variables, of which units fix
774. The search tests the 160 output assertions for each block. A cycle,
incomplete table, expired budget or exhausted search gives no verdict.
The [differential test](../benchmarks/table_circuit_test.py) shuffles
variable numbers and polarities and compares to exhaustive evaluation.

After the [reproduction setup](sc2026-frontier.md#reproduction), run

```sh
select_run spire10-table300
WASSAT_SEQUENTIAL=1 WASSAT_FLAT_64=1 WASSAT_TABLE_CIRCUIT_MS=299000 run_selection 300
```

## Sorting network projection

Four workers on one machine returned UNSAT on `snw_17_9_CCSpreOptEncpre`
in 1,576.679373 seconds. This `spire11-sorting5000` run had a 5,000-second
limit. An earlier single-worker build, `spire8-sorting24000`, finished
in 4,886.209362 seconds with a 24,000-second limit. Both runs refuted
45 cases. The input has no published verdict. Both retry rows retain
the harness status `unsat-unverified`. The independent check below is
the evidence for the coverage entry.

The [decoder](../lib/sorting_decode.w) proposed seven layers of
comparators on 17 wires. The formula need not require sorting every
binary input. Instead, the [projection](../lib/sorting_projection.w)
found 964 unsorted test patterns on an interval of 11 wires. Leading
zeros and trailing ones cannot move through ascending comparisons,
so a solution would sort these patterns with just the internal edges.

The check starts from the original clauses. Every two selectors using
one wire in the same layer must exclude each other. For each test and
wire value, the checker keeps literals implied by every way of producing
that value. It tries idle wires, comparisons with the fixed padding and
each internal comparator with all possible input bits. Unit propagation
eliminates contradictory alternatives. Intersecting the consequences of
the others gives a valid implication for the next layer. The projection
requires every incorrect final bit to be impossible.

The [first-layer cover](../lib/sorting_cover.w) adds the 12 sorted
words, which every comparator fixes. It enumerates all 35,696 matchings,
including partial ones. For each image B it finds a set A among 45 cases
and a wire permutation mapping A into B. A suffix sorting B would sort
A after relabeling. Reversed comparators can be put back in order by
exchanging their outgoing wire labels. The residual output permutation
must fix every sorted word in A and is therefore the identity.

The [six-layer formulas](../lib/sorting_suffix.w) use a restricted form
of the [last-layer argument for sorting networks](https://imada.sdu.dk/u/lcf/pubs/paper52.pdf#page=9).
Each pair of adjacent Hamming weights must form a connected graph under
single-bit changes. With two cuts untouched by all later layers, the
prefix before the first cut and suffix after the second conserve their
counts. When the sorted boundary lies between the cuts, a comparator
spanning both must output zero and one. Its input orientation cannot
change along a one-bit step there, by monotonicity. Connectivity and
the sorted words fix that orientation. An inversion outside this range
would persist along an inclusion path toward it. Thus the comparator
would be redundant. Removing redundant comparators leaves adjacent
comparisons in the final layer and bounds the penultimate span by three.

The [independent replay](../benchmarks/verify_sorting_bound.py) checked
the original 2,541,120 clauses, including 10,418 required exclusions,
and verified the 964 tests with bit-parallel propagation. It separately
checked all first-layer inclusions and regenerated the 45 formulas
byte for byte for the proof run. That run used a separately constructed
cover and Wassat's proof-producing search. A standalone reverse unit
propagation checker accepted all 12,108,739 additions across the 45
refutations. This is a mathematical reduction with 45 checked proofs.
It does not produce a single DRAT trace for the original formula.
The proof runs and replay time are outside the measured solve.

After the [reproduction setup](sc2026-frontier.md#reproduction), run

```sh
select_run spire11-sorting5000
WASSAT_FLAT_64=1 WASSAT_PROFILE=1 WASSAT_SORTING_BOUND_MS=4990000 \
  WASSAT_SORTING_WORKERS=4 run_selection 5000
select_run spire8-sorting24000
WASSAT_SEQUENTIAL=1 WASSAT_FLAT_64=1 WASSAT_PROFILE=1 \
  WASSAT_SORTING_BOUND_MS=23990000 run_selection 24000
set -- "$corpus"/snw_17_9_CCSpreOptEncpre--*.cnf
tmp=$(mktemp -d)
bin/tungsten compile "$bit/benchmarks/sorting_partition.w" --out "$tmp/partition" --release --fast
"$tmp/partition" "$1" > "$tmp/cases"
python3 "$bit/benchmarks/verify_sorting_bound.py" "$1" "$tmp/cases" "$tmp/proofs"
```

The reproduction uses the native cover, generates fresh DRAT proofs and
checks them with Wrat. Build `bits/tungsten-wrat/bin/wrat` first if needed.
The cover can use different wire permutations. To check the reduction
and write the smaller formulas without solving them, pass `--emit-only`.
That option reports no verdict.

## GreenTao progression search

Wassat found a model for `GreenTao_2-4-5_4231` in 550.772136 seconds
on one worker. The `spire12-novelty3600` trial used a 3,600-second
limit. Wassat and the harness separately checked the model against
all 100,397 original clauses on 4,229 variables. The input has no
published SC2026 verdict.

The [OKlibrary experiment log](https://github.com/OKullmann/oklibrary/blob/master/Experimentation/Investigations/RamseyTheory/GreenTaoProblems/plans/GreenTao_2-4-5.hpp#L1534-L1554)
reports one successful search in 806 attempts. We supplied its
32-bit seed as a run parameter. Wassat generated the initial values
and computed 1,395,519,084 flips from the CNF, reaching zero violations
at step 1,395,519,085 with initialization counted as step one.
The solver has no stored assignment, instance-specific seed or
target step. The timing covers this run, excluding exploratory
searches and the work to reconstruct the historical ordering.

The [Tungsten search](../lib/rnovelty.w) follows the
[R-Novelty rule](https://www.cs.ubc.ca/~hoos/SATLIB/ubcsat/algorithms/McaSelKau97.pdf#page=3)
with [UBCSAT's random walk](https://github.com/dtompkins/ubcsat/blob/v1.0/src/rnovelty.c).
It samples an unsatisfied clause. On about 1% of steps it flips a
randomly selected variable from that clause. Otherwise it minimizes
the change in the number of unsatisfied clauses, preferring older
variables. At noise 0.5, it takes the runner-up if the best variable
is the most recent and wins by exactly one. Wassat tracks the number
of true literals and the XOR of their variable IDs in each clause.
This lets a flip update scores through the two occurrence lists.
[The order of these updates](https://github.com/dtompkins/ubcsat/blob/v1.0/src/ubcsat-triggers.c#L922)
also determines how a random index maps to an unsatisfied clause.

Reconstructing the progression sets on the first 4,231 primes reproduced
the input exactly. Neither 2 nor 3 occurs in a progression of the required
length, so the competition file omits the first two variable numbers.
An offset of two consumes those initial draws and restores the numbering
for the [Maxima generator](https://github.com/OKullmann/oklibrary/blob/cc02f58cf0a7200636cfbfe984245ce282fb5c78/ComputerAlgebra/Satisfiability/Lisp/Generators/VanderWaerdenProblems.mac#L164-L166)
and [DIMACS output](https://github.com/OKullmann/oklibrary/blob/cc02f58cf0a7200636cfbfe984245ce282fb5c78/ComputerAlgebra/Satisfiability/Lisp/ClauseSets/BasicOperations.mac#L261-L268)
order. On a private copy Wassat sorts clauses lexicographically by
their numerically sorted signed literals, then orders the literals
within each clause by their signed decimal strings.

Two controls on related inputs checked the ordering and random stream.
Wassat matched the [4,500-prime minimum](https://github.com/OKullmann/oklibrary/blob/master/Experimentation/Investigations/RamseyTheory/GreenTaoProblems/plans/GreenTao_2-4-5.hpp#L1589-L1596)
of 63 violations at step 9,763,671 in ten million steps. It found a
[4,212-prime model](https://github.com/OKullmann/oklibrary/blob/master/Experimentation/Investigations/RamseyTheory/GreenTaoProblems/plans/GreenTao_2-4-5.hpp#L1336-L1338)
at step 100,302,888. Shuffling the clauses and literals of this
control produced a model at the same step. The harness replayed it
against both orders. Shuffling the competition input also preserved
the count at one million steps (73 violations) and the best count
so far (21 at step 902,448).

The [six examples](../spec/rnovelty_spec.w) passed
compiled and interpreted. A [direct recount](../benchmarks/rnovelty_test.py)
matched 800 models and their step counts over 29,543 flips. The test
also checks timeout fallback, proof mode and conflict limits.
With the search enabled and disabled, Wassat matched the expected
results on 118 small formulas. Both runs passed model and proof
checks for 68 SAT and 50 UNSAT results.

Use the [reproduction setup](sc2026-frontier.md#reproduction).
The differential tests also require `bits/tungsten-wrat/bin/wrat`.

```sh
select_run spire12-novelty3600
WASSAT_SEQUENTIAL=1 WASSAT_FLAT_64=1 WASSAT_PROFILE=1 \
  WASSAT_RNOVELTY_MS=3590000 WASSAT_RNOVELTY_SEED=2325178208 \
  WASSAT_RNOVELTY_ORDER=maxima WASSAT_RNOVELTY_OFFSET=2 run_selection 3600
CASES=400 python3 "$bit/benchmarks/rnovelty_test.py"
CASES=0 SMALL_CASES=96 SEED=20261214 python3 "$bit/benchmarks/differential.py"
CASES=0 SMALL_CASES=96 SEED=20261214 WASSAT_FLAT_64=1 \
  WASSAT_RNOVELTY_MS=10 WASSAT_RNOVELTY_ORDER=maxima \
  WASSAT_RNOVELTY_OFFSET=9 WASSAT_RNOVELTY_SEED=38470512 \
  python3 "$bit/benchmarks/differential.py"
```

## Regression checks

The single-worker `spire7-replay600` runs reproduced all six results
from the new comparison, roster, guard, functional, product and assertion
searches on the original CNFs. Five matched published UNSAT verdicts.
The independent checker accepted the product certificate again.
The slowest was `sat-bench-trig-bhaskara` at 155.372686 seconds.

When the learned clauses occupy a small fraction of a large formula,
Wassat can find the affected watch lists from each clause's first two
literals before compacting the arena. On `g2-T97.2.1` at 96,000 conflicts,
the final search rebuilt three watch pools with `spire7` and 18 with
`spire6`. The two processes used 47.62 and 54.97 CPU seconds respectively
with `WASSAT_SEQUENTIAL=1 WASSAT_KSEARCH=1`. Both returned UNKNOWN. The
search order also changed, so the timing includes different propagation
counts. The [storage tests](../spec/reduction_storage_spec.w) compare
the resulting lists to a full scan. All nine examples passed compiled
and interpreted. On 32 randomized formulas with at least 16,400 variables
the two releases agreed. Replay checked 15 models and 17 DRAT proofs.

Clause compaction could leave pending root assignments pointing to
stale watch entries. The [inprocessing tests](../spec/inprocess_spec.w)
cover both moved literals and reused clause indices. The compiler and
interpreter both passed all 22 examples and the 12 cancellation tests.
The repaired solver refuted the projected branch that exposed the failure
and passed two batches of 182 model and certificate checks, including
one with frequent reductions and inprocessing.

All four projected assertion examples passed compiled and interpreted.
The [generated cases](../benchmarks/assertion_split_test.py) matched
exhaustive evaluation on 1,600 circuits, including 800 replayed models.
With one conflict allowed, the trigonometry input returned UNKNOWN in
fast and DRAT modes.

All four product cancellation examples passed compiled and interpreted.
The [shuffled circuit checks](../benchmarks/product_circuit_test.py)
passed 120 cases and another 680 with `SEED=63`. The tests replayed 400
models and 400 certificates and rejected all 400 modified certificates.
With one conflict allowed, `AProVE07-26-sc2007` returned UNKNOWN in fast
and DRAT modes.

All four functional circuit examples passed compiled and interpreted.
The [generated circuit checks](../benchmarks/functional_circuit_test.py)
matched exhaustive evaluation with `CASES=600` and `SEED=5 CASES=1400`.
Wassat refuted 1,117 cases through the new path and the harness replayed
883 models. With one conflict allowed, `AProVE07-01` returned UNKNOWN
in fast and DRAT modes.

The four guarded closure examples passed in compiled and interpreted
runs. The [generated circuits](../benchmarks/guard_closure_test.py)
matched exhaustive evaluation on 210 cases and a second batch with
`SEED=2 CASES=1800`. Across both batches, the new search refuted 739
circuits and the harness replayed 1,271 models. With one conflict
allowed, the original roster and circuit inputs returned UNKNOWN in
fast and DRAT modes.

The roster specs passed 17 examples in compiled and interpreted runs.
The two-worker example checks that a relaxed first candidate cannot
hide the contradiction in the second candidate's clauses.

The `crest2` build passed six examples on each Tungsten engine, two
sets of 172 differential cases and the structural checks. Exhaustive
evaluation of 1,200 small circuits agreed with all 502 refutations
and all 698 declines. The [CLI check](../benchmarks/comparison_split_test.py)
generated 210 wider circuits. The new search refuted 87, and all 123
returned models passed replay. With `SEED=2 CASES=1200`, another 537
refutations and 663 models passed the same checks. With a one-conflict
cap the original competition input returned UNKNOWN in both fast and
DRAT modes.

The `apex2` build passed all seven new examples compiled and interpreted,
two sets of 172 differential cases, the structural checks and 104
[generated proposals](../benchmarks/model_proposal_test.py). Only the two
coloring and row-splitting inputs passed the initial size and clause distribution checks for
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
python3 "$bit/benchmarks/sc2026.py" audit
bin/tungsten compile "$bit/bin/wassat.w" --out "$bit/bin/wassat" --release --lto --fast
python3 "$bit/benchmarks/sc2026.py" run --dir "$corpus" \
  --solver "$bit/bin/wassat" --solverid wassat --timeout 2
```

The audit joins the 400 IDs to the published verdicts, checks the selected
times and verification labels against the recorded attempts, and reports
the cumulative counts. It rejects duplicate attempts, conflicting results
and missed successes at lower limits. Model and proof replay remain
separate checks.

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
