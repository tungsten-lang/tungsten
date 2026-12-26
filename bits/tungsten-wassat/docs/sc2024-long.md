# SC2024 trials on the last 21 open inputs

These trials started with exactly the 21 inputs unresolved in the
[follow-up](sc2024-followup.md). The same 45 exclusions from the
[first sweep](sc2024-coverage.md) remain outside this set.

Wassat decided **16 of 21** within the [5,000-second limit](https://satcompetition.github.io/2024/tracks.html).
The longest decision took 1,999.287 seconds. The 33 completed trials
used 13 release builds. Across all three passes, Wassat has decided
350 of the 355 inputs in scope.

| Coverage | SAT | UNSAT | Decided | Open |
| --- | ---: | ---: | ---: | ---: |
| First two passes | 147 | 187 | 334 | 21 |
| Additional decisions | 3 | 13 | 16 | |
| Combined | 150 | 200 | 350 | 5 |

## Evidence

Independent checks against the original formulas confirmed **all 16**
new decisions, including eight whose published status was unknown.
The model checker tested every original clause for the three SAT answers.
For UNSAT, seven DRAT proofs and one project certificate passed replay.
Independent checkers recomputed the other five results directly from the
CNF. Times are wall seconds. Proof generation and replay are separate
runs. The ledger preserves the full filenames and checker identities.

| Input | Result | Decision | Evidence | Generation | Replay |
| --- | --- | ---: | --- | ---: | ---: |
| `sokoban-p20.sas.cr.25` | UNSAT | 0.277 | Board search | – | 4.341 |
| `REGRandom-K4-L2-Seed35` | UNSAT | 0.428 | DRAT | 0.079 | 0.599 |
| `REGRandom-K4-L3-Seed40` | UNSAT | 1.452 | DRAT | 0.280 | 2.327 |
| `hwmcc17miters-xits-iso-6s281b35` | UNSAT | 1.588 | Decision diagrams | – | 4.212 |
| `Kakuro-easy-097-ext.xml.hg_4` | UNSAT | 1.614 | Width bound | – | 9.518 |
| `6s130-opt` | UNSAT | 12.479 | DRAT | 12.618 | 0.620 |
| `sokoban-p20.sas.cr.33` | UNSAT | 12.685 | Board search | – | 23.706 |
| `ITC2021_Early_10.xml` | SAT | 18.774 | Model | – | – |
| `ITC2021_Middle_1.xml` | SAT | 22.493 | Model | – | – |
| `mulhs016-sc2009` | UNSAT | 183.099 | All assignments | – | 223.064 |
| `j3037_9_mdd_bm1` | UNSAT | 319.370 | Project | 385.290 | 609.915 |
| `circuit_64in64out_with_64gates_8in5out_dist256_seed1` | SAT | 670.113 | Model | – | – |
| `g2-hwmcc15deep-bob12s02-k16` | UNSAT | 1,333.784 | DRAT | 1,433.805 | 865.675 |
| `bvsub_19952.smt2` | UNSAT | 1,523.508 | DRAT | 711.411 | 4,669.146 |
| `IBM_FV_2004_rule_batch_1_31_1_SAT_dat.k40.debugged` | UNSAT | 1,766.081 | DRAT | 1,939.289 | 1,377.147 |
| `string_compare_safety_cbmc_unwinding_900` | UNSAT | 1,999.287 | DRAT | 907.012 | 1,039.873 |

## Still open

Each of these received at least one complete 5,000-second run.

* `2dlx_ca_bp_f_liveness.cnf.xz`
* `Schur_161_5_d38.cnf.xz`
* `g2-hwmcc15deep-6s161-k17.cnf.xz`
* `sokoban-p16.sas.ex.15-sc2016.cnf.xz`
* `test_v7_r17_vr5_c1_s25451.smt2-cvc4.cnf.xz`

## What changed in Wassat

* The [calendar solver](../lib/robin_calendar.w) recognizes direct
  restrictions on home dates and discards pairwise conflicts that the
  fixture representation already prevents. It increases the cost of
  persistent conflicts and periodically reduces those weights. A second
  [search](../lib/robin_flex.w) chooses dates and venues for both halves
  independently. An adjacent pair of home games or away games counts
  toward both a global limit and local limits. Both searches require a
  complete model of the original CNF before returning SAT.
* [Guarded choice trees](../lib/split_tree.w) recover a binary tree from
  the positive choice rows and check the exclusions across each pair of
  sibling subtrees. A guard may depend on a choice higher in the tree.
  The solver can emit the argument as ordinary DRAT.
* [Box planning](../lib/box_plan.w) checks a projection from layered
  transitions into player moves and box pushes. Each asserted fact must
  hold in the simulated state. The solver can allow extra moves in the
  projection because it only claims UNSAT if even the relaxation fails.
  The [independent checker](../competition/check_box_plan.cpp) searches
  breadth first.
* The [width bound](../lib/edge_cover_tree.w) recovers an incidence
  graph from the elimination CNF. A width-four solution requires a tree
  where every fork admits a cover of at most four vertices for its
  crossing edges. The [checker](../competition/check_edge_cover.py)
  verifies the clauses, suppresses vertices of degree at most two and
  recomputes the possible splits using sets.
* The [project decoder](../lib/project_recover.w) handles signed decision
  diagrams and restores original signs when lifting models. For searches
  that exceed the trace buffer, version 2 of the project certificate
  retains the inferred jobs, prices and simultaneous patterns. The
  [checker](../competition/check_project.cpp) validates the projection
  against the CNF and recomputes the event search. On
  `j3037_9_mdd_bm1` it checked 12,468 patterns and 905,908,545 events.
* The [AND network evaluator](../lib/and_network.w) checks shuffled
  signed gates with up to 32 free inputs in tiles of 4,096 valuations.
  The [checker](../competition/check_and_network.cpp) exhausted all
  4,294,967,296 inputs of the signed multiplication comparison.
* The [gate sweep](../lib/gate_miter.w) simulates gates with missing
  implications to propose constant and equivalence queries. Only
  refuted assumptions can add clauses. For very large ordered
  circuits, [truth-table normalization](../lib/lut_congruence.w)
  now runs in dependency order without allocating a reverse graph.
  It merged 768,365 gates in the hardware comparison. A
  [separate checker](../competition/check_lut_ordered.cpp) constructed
  signed decision diagrams from the original clause groups.
* For an assertion that is a disjunction of possible hardware failures,
  the gate solver tests each alternative under an assumption. When a
  refutation rules one out, later checks can reuse the new unit and the
  learned clauses. After the last case, Wassat solves without assumptions
  to confirm the conclusion. The bob12s02 input had 526 alternatives.

## Timing and checks

The [trial ledger](sc2024-long.csv) records individual release builds,
settings and cutoffs. All trials used `--fast --sequential` and the
[standalone environment](sc2025-standalone.json) with the overrides
listed in [the audit](../benchmarks/sc2024_long.py). The experimental
`WASSAT_PARTIAL` switch enabled the new gate sweep before automatic
selection was added. The experimental `WASSAT_BRANCHES` switch enabled
the disjunction search before it was selected automatically. The solver
uses no input names, stored assignments or scheduling hints.

Decision time includes parsing and emitting the answer. Decompression,
independent model checks and separate proof generation and replay are
outside that time. A timeout includes process termination overhead.
The measurements combine release builds on a shared machine. Short
development probes, stopped redundant trials and subsequent regression
runs are excluded. The counts do not establish the score of one build
on the full competition corpus.

To audit the metadata from the bit directory, run

```sh
python3 benchmarks/sc2024_long.py --open
python3 benchmarks/sc2024_long_test.py
python3 benchmarks/sc2024_long.py --archives DIR
```

The archive option also compares saved settings and computes SHA-256
digests of decompressed SAT outputs, proofs and checker reports. For
DRAT proofs it reads `.drat` first and uses `.drat.gz` only when the
plain file is absent. Both use the digest of the original proof bytes.
A report digest identifies a previous run. To repeat a mathematical check,
run the named checker on the original uncompressed CNF. Build C++
checkers with `c++ -std=c++17 -O3`. Run the Python width checker
with `python3 competition/check_edge_cover.py INPUT`. For the project
certificate use `wassat certify INPUT --project FILE` followed by
`check_project INPUT FILE`.

Generate a tree proof with `wassat certify INPUT --split-drat FILE`.
The recorded `finalchecker22` is the local build of
[check_extensions](../competition/check_extensions.cpp).
For the gate sweep and branch checks, set `WASSAT_LONG_SEARCH=1` and run
`wassat INPUT --sequential --drat FILE`. For the heavy CDCL arm
use `WASSAT_DRAT_ARM=heavy` with that command and omit long search.
On the large string comparison, `WASSAT_DRAT_ARM=staged` uses
the formula-sized preprocessing budget and default final search. The
initial heavy proof attempt hit a 12 GiB output cap. The staged arm
produced a 6.46 GiB proof in 907.012 seconds.
Check these proofs with `drat-trim INPUT FILE`. Inputs, binaries,
models and proofs remain in local archives outside Git.

## Focused verification

A later development build reproduced ten structural decisions together,
covering both calendars, both choice trees, both board searches, the
width bound, the AND network, the gate sweep and the project search.
The ordered circuit and disjunction changes came later. The ledger
retains the first successful trial on each input.

The project, calendar and truth-table specs passed in compiled and
interpreted mode. The native gate tests passed. The structural tests
check positive cases, satisfiable variants and corrupted certificates.
The direct proof tests verified 55 proofs and checked 55 open controls.

```sh
python3 spec/direct_drat_test.py /path/to/wassat /path/to/drat-trim
python3 spec/structural_bound_test.py /path/to/wassat \
  /path/to/check_box_plan /path/to/check_and_network \
  /path/to/check_project /path/to/check_lut_ordered
```
