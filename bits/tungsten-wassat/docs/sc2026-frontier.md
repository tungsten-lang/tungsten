# SC2026 follow-up on the 34 open inputs

Starting with 366 checked decisions, Wassat added **15 UNSAT results**.
Twelve agree with published verdicts. The openstacks input,
`vdw_4_8_n147` and `j3037_9_rggt_bm1` have no published verdict and
passed separate checks. Two of the 15 runs used external scheduling
hints checked against the original CNF. This pass left 19 inputs open.
[Three later SAT results](sc2026-coverage.md#three-new-sat-models)
reduced that count to 16. [Two further results](sc2026-coverage.md#coloring-and-row-splitting)
left 14 open. [A circuit comparison](sc2026-coverage.md#guarded-circuit-comparisons)
reduced that count to 13. [Roster counting](sc2026-coverage.md#roster-counting)
left 12 open. A longer run on T92 and
[guarded congruence closure](sc2026-coverage.md#guarded-congruence-closure)
left 10 open. A longer run on T90 and
[functional circuit elimination](sc2026-coverage.md#functional-circuit-elimination)
reduced that count to 8. [Product cancellation](sc2026-coverage.md#boolean-product-cancellation)
left 7 open. [Projected assertions](sc2026-coverage.md#projected-assertions)
left 6 open. The longer `g2-T97.2.1` run matched its published UNSAT
verdict, leaving 5 open. Stable search with default and staged
preprocessing matched the final two published UNSAT verdicts.
A [truth table search](sc2026-coverage.md#truth-table-circuits) then found
a model for another input. A [sorting network projection](sc2026-coverage.md#sorting-network-projection)
refuted one of the two remaining inputs. A
[GreenTao search](sc2026-coverage.md#greentao-progression-search) with
a published seed found the final model, bringing cumulative coverage
to 400 of 400. The [coverage table](sc2026-coverage.csv) selects one
run per input across
release builds and budgets. The [retry log](sc2026-retries.csv) retains
the other attempts and timeouts. The public inputs informed development.

## New results

Times include startup and exclude offline verification. The selected
run has the lowest external timeout among successful trials. At equal
limits the table retains the earlier result. Runs used a shared developer
laptop with variable load. These local fast-mode results have no combined
competition score or PAR-2.

| Input | Selected run | Limit (s) | Solve (s) | Method |
| --- | --- | ---: | ---: | --- |
| `FmlaImplyChain_3_7_8` | `chain1-local2` | 2 | 0.239 | Formula chain |
| `E00X23` | `pack1-local2` | 2 | 0.341 | Interval packing |
| `ex095_8` | `tree1-local2` | 2 | 1.051 | Treewidth minor |
| `openstacks-…-p30_1.035` | `plan1-local2` | 2 | 0.148 | Transition capacity |
| `vdw_3_13_n160` | `mask1-all34` | 10 | 3.487 | Progression cover |
| `vdw_3_13_n161` | `mask1-all34` | 10 | 3.554 | Progression cover |
| `mp1-bsat201-707` | `mask1-all34` | 10 | 3.631 | Ternary search |
| `vdw_4_7_n109` | `mask1-all34` | 10 | 4.336 | Progression cover |
| `vdw_4_7_n110` | `mask1-all34` | 10 | 4.379 | Progression cover |
| `GreenTao_2-3-5_528` | `mask1-all34` | 10 | 4.912 | Odd-prime progression cover |
| `af-synthesis_stb_50_120_4_unsat` | `front1-confirm900` | 900 | 215.121 | Weighted demands |
| `DLTM_twitter634_77_13` | `front1-confirm900` | 900 | 272.146 | Threshold diffusion |
| `vdw_4_8_n147` | `proj1-m9-600` | 600 | 350.404 | Progression cover |
| `j3045_4_rggt_bm1` | `proj2-p4-30` | 30 | 3.887 | Project scheduling |
| `j3037_9_rggt_bm1` | `proj2-p9-240` | 240 | 99.779 | Project scheduling |

The earlier `reg2` release timed out on all eight inputs in
`reg2-serial900` and both in `reg2-serial1200`. Each process used one
worker. Several processes ran concurrently. Four of these inputs now
have a result, including the 201-variable 3-CNF and the weighted demand
case. In two retries of all 34 inputs with default options at two
seconds, `front1-2` solved the formula chain and `pack1-2` also solved
the interval packing. The later `plan1-local4` run reproduced all four
short results with one release and default options. `tree1-confirm900`
reproduced all eleven published matches with one release and the same
four search budgets enabled throughout. The three larger compact inputs
in `plan1-wide45` timed out after 45 seconds each with the wide parser.

## Full sweep and shorter retries

The [complete two-second run](sc2026-frontier-main.csv) of `mask1`
scored 302 of 400 and returned 26 more independently checked UNSAT
answers. It finished `ex095_8` in 0.486 seconds and openstacks in
0.119 seconds. It timed out on six inputs solved by `even4` and on
the formula chain and interval packing. Several of those timeouts
coincided with heavy system load.

The same binary solved all eight in separate two-second retries.
`mask1-short2` tested both DSC125 clique instances, both DivS cases
and the four new short results. `mask1-repeat2` tested the remaining
two misses. The clique checks took 0.039 and 0.047 seconds. These
retries and the full run together reproduce the 336 decisions in
the [two-second coverage total](sc2026-coverage.md#coverage-across-runs)
at the end of this pass.
The full run retains its original timeout rows and PAR-2.

With eight workers and a 60-second limit, `mask1-m8-60` matched the
five published progression results in 2.60 to 5.36 seconds each.
The `mask1-all34` trial used the same settings across all 34 inputs
with a ten-second limit per input. It solved **10 of 34**, including
all five of those progression cases. Nine matched published verdicts
and openstacks passed the separate check. The other 24 timed out.
The diffusion and weighted demand results in the table come from
longer searches on an earlier build.

## The 147-point progression

All four runs below used nine workers and returned UNSAT. Wall time
comes from the harness. CPU time sums user and system time for the
whole command, including the harness. System load varied between runs.

| Run | Limit (s) | Wall (s) | CPU (s) |
| --- | ---: | ---: | ---: |
| `ap2-m9-3600` | 3,600 | 3,396.565 | unavailable |
| `mask1-m9-3600` | 3,600 | 1,257.414 | 8,180.10 |
| `slice1-m9-3600` | 3,600 | 457.952 | 2,638.98 |
| `proj1-m9-600` | 600 | 350.404 | 2,502.44 |

The last two builds use the same progression search. At the same
3,600-second limit, moving from `mask1` to `slice1` cut wall time
by 64% and CPU time by 68%. The 600-second retry finished 9.7 times
as fast as the original `ap2` run. All five shorter progression cases
also matched their published results in `proj1-m8-60`. In paired
single-worker checks the old and new searches visited identical node
counts on each of the five. User CPU time fell on all five.

## How the bounds work

* **Formula chain.** The [decoder](../lib/formula_chain.w) checks the
  selectors, leaf implications and both endpoint witnesses. The first
  positive leaf can belong to any child of the initial OR. The endpoint
  units can be permuted. The last clause gives a cheap filter before the
  scout reserves memory. A refutation still requires the full check.
* **Interval packing.** The [interval clauses](../lib/interval_packing.w)
  force every item to occupy a nonempty interval on each axis. Binary
  clauses require disjoint intervals on at least one axis for each pair.
  A positive clique clause rules out placing its entire vertex set
  disjointly on that axis. The [scale search](../lib/packing_scale.w)
  groups vertices by incidence and counts distinct forbidden sets.
  A vector of class counts is directly excluded only if every subset
  with those counts is forbidden. The scale must fit every allowed vector.
  Placing each item after its longest chain of predecessors preserves
  separation. For `E00X23` the resulting 23 rectangles have area 400
  in a 20 by 20 board. The [tiling search](../lib/rectangle_tiling.w)
  visited 594,925 placements and subproblems before ruling out a tiling.
* **Treewidth.** The [same clause checks](../lib/treewidth.w) now read
  32-bit literals and consecutive offsets directly. The check scans
  12,965,490 clauses including 718 unused symmetry units, contracts the
  181-vertex graph to 24 vertices and exhausts 18,495 search nodes to
  rule out width eight. The wide parser control (`WASSAT_FLAT_64=1`)
  also succeeded at 30 seconds. Its earlier two-second trial timed out.
* **Progressions.** In each [connected component](../lib/monochrome_cover.w),
  choose a set meeting every long progression without completing a
  forbidden triple or quadruple. A vertex outside all targets can use
  the other color. A reflection restriction requires closure of both
  progression families under reversal. Parallel workers partition
  the search at depth three, or four above 256 targets. A refutation
  requires matching coverage counts and complete searches by all workers.
  The arithmetic decoder
  checks each progression against the input coordinates, including the
  convention that omits the prime two. The `mask1` release indexes the
  targets containing each vertex. A worker clears those targets in a
  bitset when it selects the vertex. At 1,471 targets on 147 vertices
  this reduces the per-worker target stack from 876,716 to 28,416 bytes.
  Starting with `slice1`, five more bitsets store 32 minus the number
  of remaining choices for each target. Excluding a point increments
  63 counters together. A carry out of the fifth bit detects an empty
  target. The solver clears newly hit targets first. The extra bitsets
  bring the target stack to 170,496 bytes per worker. Batches of 63
  forbidden quadruples also share the checks for previously red points.
* **Ternary search.** The [search](../lib/ternary_search.w) stores the
  other two literals of each occurrence. It propagates just those pairs
  affected by a falsified literal. The branching score combines the
  residual occurrences of both signs with extra weight for binaries.
  SAT answers require model replay.
* **Weighted demands.** Each dropped positive label forces particular
  input wires true. The [modulo totalizer](../lib/modulo_totalizer.w)
  verifies the low and high digits, carry and overflow clauses of
  867 merges over 868 wires. The input permits at most 116 charges.
  For each [conditional demand](../lib/weighted_demands.w), either
  drop its guard or drop the labels incompatible with one of its
  options. Even this relaxation on 50 labels and 2,024 demands exceeds
  the bound.
* **Threshold diffusion.** The [network decoder](../lib/threshold_diffusion.w)
  checks the initial and final counters, gates, thresholds and all
  repeated layers. Giving seeds unlimited time to propagate can only
  enlarge the reachable set. Even with that relaxation, 13 seeds cannot
  reach 61 of the 77 sites. A successful relaxation or an interrupted
  search leaves the original formula undecided.

## Independent checks

For openstacks, [Wassat](../lib/transition_capacity.w) verifies the
repeated transition clauses and traces the final goals through necessary
preconditions. There are 60 distinct facts that start false and must
become true. Their 1,800 possible actions are disjoint by fact. Binary
implications exclude every other selected action when any one is chosen.
Only 35 steps are available.

The separate [Python checker](../competition/check_bounds.py) reads
the original DIMACS, finds producers and shared preconditions in each
actual layer, then propagates all singleton assumptions together as
bitsets. It checks the exclusions separately at each time. The harness
retains the raw `unsat-unverified` classification and its timeout penalty.

An [independent interval coloring search](../benchmarks/verify_vdw.cpp)
checks that the input contains every required pair and progression.
It branches on the rightmost red point in an uncovered progression,
without reflection pruning. For `vdw_4_8_n147` it exhausted all 185
prefixes in 3,432,054,926 nodes. Wassat reached the same result using
nine workers and reflection pruning. The harness records this input
as `unsat-unverified` too. The independent search also confirmed the
published 109- and 110-point results in 24,437,342 and 24,466,470 nodes.
These are exhaustive checks. The fast searches emit no clausal proof.

## Project scheduling

The [hint generator](../benchmarks/project_hints.py) reads the DIMACS
and the corresponding multi-mode project from the
[PSPLIB j30 data](https://www.om-db.wi.tum.de/psplib/getdata.php?mode=mm).
It proposes job durations, resource requirements, precedence edges,
the locations of mode and start-time variables, and nonnegative prices.
It supplies no start times or mode selections. Hint generation runs
outside the timer. All verification and search in Wassat are timed.

The [projection check](../lib/project_verify.w) verifies exactly one
mode per job, ordered start thresholds, every occupied slot and the
required precedences by unit propagation. It proves that each minimal
renewable overload is impossible at every applicable slot. Ternary
decision diagrams check that each project budget violation forces a
forbidden overflow literal through Horn clauses. The solver recomputes
the maximum price of a feasible set of simultaneous jobs in each slot.
Rounding or a poor choice of prices can weaken a bound without making
it unsound.

The [event search](../lib/project_schedule.w) tries all subsets of ready
jobs and their modes at time zero and at job completions. In a schedule
minimizing the sum of start times, a job starting at any other time
could move one slot earlier. Each search node checks critical paths,
remaining budgets and a lower bound on the cost of unfinished work.
An earlier refuted state with the same waiting jobs and running modes
and durations can rule out a later one with less budget. Parallel workers
split at the second completion. Incomplete coverage, a failed check,
timeout or feasible schedule gives no verdict from this search.

For `j3045_4` the generator optimizes a single price per mode with
SciPy. Using uniform prices on `j3037_9` timed out at 300 seconds.
For the successful runs the generator read the 13 time-dependent price
profiles from the [earlier proof](sc2026-j3037-scheduling.md). It
discards that proof's branch restrictions and cost bounds. Wassat
solves the original 58-slot problem from the root. We regenerated all
nine event traces and checked 195,906,614 nodes using the
[independent verifier](../benchmarks/j3037/README.md). The raw
harness classification remains `unsat-unverified` on this input.

## Reproduction

Use the [verified main-track download](../README.md) and run from the
repository root. Build labels in the CSVs describe historical trials.

```sh
bit=bits/tungsten-wassat
corpus=build/benchmarks/sc2026/main
export SC2026_CACHE=build/benchmarks/sc2026/metadata
bin/tungsten compile "$bit/bin/wassat.w" --out "$bit/bin/wassat" --release --lto --fast
selection=$(mktemp)
select_run() {
  python3 - "$bit/docs/sc2026-retries.csv" "$1" > "$selection" <<'PY'
import csv, sys
with open(sys.argv[1]) as stream:
    print("instanceid")
    for row in csv.DictReader(stream):
        if row["run"] == sys.argv[2]:
            print(row["instanceid"])
PY
}
run_selection() {
  python3 "$bit/benchmarks/sc2026.py" run --dir "$corpus" \
    --solver "$bit/bin/wassat" --solverid wassat-local --timeout "$1" --cohort "$selection"
}
select_run plan1-local4
run_selection 2

select_run mask1-all34
WASSAT_ARITH_COVER_MS=9000 WASSAT_ARITH_COVER_WORKERS=8 \
WASSAT_TERNARY_MS=9000 WASSAT_DIFFUSION_MS=9000 WASSAT_DEMAND_MS=9000 \
  run_selection 10

select_run tree1-confirm900
WASSAT_ARITH_COVER_MS=899000 WASSAT_ARITH_COVER_WORKERS=4 \
WASSAT_TERNARY_MS=899000 WASSAT_DIFFUSION_MS=899000 WASSAT_DEMAND_MS=899000 \
  run_selection 900

select_run proj1-m9-600
WASSAT_ARITH_COVER_MS=599000 WASSAT_ARITH_COVER_WORKERS=9 run_selection 600

python3 "$bit/competition/check_bounds.py" transitions "$corpus"/openstacks-*--*.cnf
c++ -O3 -std=c++17 -pthread "$bit/benchmarks/verify_vdw.cpp" -o build/verify_vdw
python3 "$bit/benchmarks/verify_vdw_test.py" build/verify_vdw
for n in 109 110
do
  build/verify_vdw "$corpus"/vdw_4_7_n"$n"--*.cnf "$n" 7 2
done
build/verify_vdw "$corpus"/vdw_4_8_n147--*.cnf 147 8 4
```

The extended searches set each relevant internal budget one second below
the external limit. The 60- and 120-second progression trials used eight workers.
`ap1-660` preceded the reflection and worker changes. The `sequential`
column denotes `WASSAT_SEQUENTIAL=1`. The `spire6-k5000` and
`spire7-k5000` trials also set `WASSAT_KSEARCH=1`. The `spire6-pre5000` runs add
`WASSAT_FLAT_64=1 WASSAT_STAGE_PRE=1 WASSAT_BVE_MARGIN=0` to those
two settings. The `spire7-chrono10000` run also set `WASSAT_KCHRONO=1`
on top of the `spire6-pre5000` settings. The `spire7-port10000` runs
used `wassat portfolio input.cnf --fast --threads 2` with clause sharing.
The `spire7-stable14400` runs set `WASSAT_SEQUENTIAL=1 WASSAT_KSEARCH=1`
and `WASSAT_STABLE_ONLY=1 WASSAT_KCHRONO=1` with the default preprocessing policy.
The `spire7-stage18000` runs added `WASSAT_FLAT_64=1 WASSAT_STAGE_PRE=1`
to those four settings. The `spire7-shrink10000` runs used the
`spire7-stable14400` settings with `WASSAT_SHRINK=1` and
`WASSAT_SEQ_HEAVY_WEIGHT=24`.
Runs labeled `wide` set `WASSAT_FLAT_64=1`.
Elapsed times vary with load and worker admission.

For the project runs, use the shell functions above. Set `PSPLIB` to
the directory containing `j3037_9.mm` and `j3045_4.mm` from the j30
multi-mode archive. The uniform pricing step requires SciPy. The
time-dependent pricing step uses the Python standard library.

```sh
hints=$(mktemp -d)
python3 "$bit/benchmarks/project_hints.py" "$corpus"/j3045_4_rggt_bm1--*.cnf \
  "$PSPLIB/j3045_4.mm" 48 > "$hints/48"
select_run proj2-p4-30
WASSAT_PROJECT_HINTS="$hints/48" WASSAT_PROJECT_MS=29000 \
  WASSAT_PROJECT_WORKERS=4 run_selection 30

prices="$bit/benchmarks/j3037/verified58/replay/selprice58.txt"
python3 "$bit/benchmarks/project_hints.py" "$corpus"/j3037_9_rggt_bm1--*.cnf \
  "$PSPLIB/j3037_9.mm" 58 --prices "$prices" > "$hints/58"
select_run proj2-p9-240
WASSAT_PROJECT_HINTS="$hints/58" WASSAT_PROJECT_MS=239000 \
  WASSAT_PROJECT_WORKERS=9 run_selection 240
```

## Timed retry settings

The [5,000-second retries](sc2026-coverage.md#timed-retries) used
`--release --lto --fast` builds. The `limit1` trials used the Cinder
build of `01547adc`. The `limit3` trials used Cinder with the experimental
search changes. The `limit4`, `limit5` and `limit6` builds added
`--clang`. Starting with `limit5`, parity factoring checks the deadline
while counting pairs and clears its counters on entry. The `limit6`
build added the option to protect larger clauses from expiration.

All runs used `--fast` with `WASSAT_PROFILE=1 WASSAT_SEQUENTIAL=1`
and `WASSAT_KSEARCH=1 WASSAT_KCHRONO=1`. The middle part of each run
name gives the additional settings. The table abbreviates variable
names by omitting the `WASSAT_` prefix. Each row inherits just the
settings named in its second column.

| Run suffix | Start with | Add |
| --- | --- | --- |
| `chrono5000` | Common | `FLAT_64=1 STAGE_PRE=1 BVE_MARGIN=0` |
| `heavy5000` | Common | `STABLE_ONLY=1 SEQ_HEAVY_WEIGHT=64` |
| `stage5000` | Common | `STABLE_ONLY=1 FLAT_64=1 STAGE_PRE=1` |
| `window5000` | `stage5000` | `LEARNED_WINDOW=16000 LEARNED_KEEP_SIZE=3 KVIVIFY_EFFORT=2` |
| `factor5000` | `window5000` | `PARITY_FACTOR=1` |
| `reserve5000` | `heavy5000` | `WATCH_EXTRA=200 KVIVIFY_EFFORT=2` |
| `core5000` | `stage5000` | `KPROMOTE=0 WATCH_EXTRA=100 KVIVIFY_EFFORT=2` |
| `share5000` | `stage5000` | `PARITY_FACTOR=1 WATCH_EXTRA=100 KVIVIFY_EFFORT=2` |
| `short5000` | `stage5000` | `LEARNED_WINDOW=16000 LEARNED_KEEP_SIZE=6 KVIVIFY_EFFORT=2` |

For a repeat with a single Clang build, use the shell functions from
[Reproduction](#reproduction) and the original corpus. This selects the
Clang comparison on `b76b9699c2de`. The coverage table retains the
earlier Cinder success at the same limit.

```sh
bin/tungsten compile "$bit/bin/wassat.w" --out "$bit/bin/wassat" \
  --clang --release --lto --fast
(
  export WASSAT_PROFILE=1 WASSAT_SEQUENTIAL=1 WASSAT_KSEARCH=1 WASSAT_KCHRONO=1
  select_run limit4-chrono5000
  WASSAT_FLAT_64=1 WASSAT_STAGE_PRE=1 WASSAT_BVE_MARGIN=0 run_selection 5000

  export WASSAT_STABLE_ONLY=1 WASSAT_KVIVIFY_EFFORT=2
  select_run limit5-reserve5000
  WASSAT_SEQ_HEAVY_WEIGHT=64 WASSAT_WATCH_EXTRA=200 run_selection 5000

  select_run limit6-short5000
  WASSAT_FLAT_64=1 WASSAT_STAGE_PRE=1 WASSAT_LEARNED_WINDOW=16000 \
    WASSAT_LEARNED_KEEP_SIZE=6 run_selection 5000

  # Two alternative settings for the last input.
  select_run limit5-core5000
  WASSAT_FLAT_64=1 WASSAT_STAGE_PRE=1 WASSAT_KPROMOTE=0 \
    WASSAT_WATCH_EXTRA=100 run_selection 5000

  select_run limit5-share5000
  WASSAT_FLAT_64=1 WASSAT_STAGE_PRE=1 WASSAT_PARITY_FACTOR=1 \
    WASSAT_WATCH_EXTRA=100 run_selection 5000
)
```

## Regression checks

The `plan1` and `mask1` releases passed two batches each of 150 and 172
model and certificate differential tests respectively, including a
forced raw-solver run. Both passed the structural proof checks.
Generated tests covered 48 formula chains, 124 progression cases in each
of two worker configurations, 180 ternary formulas, 100 threshold
networks, 120 weighted demand systems, 100 interval packings and
120 layered plans. Every returned SAT model was checked. In 18
one-conflict trials on nine inputs, both fast and DRAT modes returned
`UNKNOWN` with the extended search variables set. The independent
progression checker also passed eight controls, including colorable
instances, missing clauses and a malformed literal. The bitset tests
cover 63, 64 and 127 targets, with a disjoint target at the end.

The five scheduling specs passed in compiled and interpreted runs.
The parallel search matched exhaustive enumeration on 150 generated
projects (66 feasible and 84 infeasible). Both original scheduling
inputs returned UNKNOWN with a one-conflict cap in fast and DRAT
modes. Swapped hint files and one-millisecond deadlines produced
no scheduling verdict.
