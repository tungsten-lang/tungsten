# SC2025 fifth pass

Wassat decided **68 of the 72 inputs** left after the
[fourth pass](sc2025-fourth.md). Cumulative local coverage is
**396/400**, with 4 still open.
The [ledger](sc2025-fifth.csv) lists each input by its GBD ID.
The [sixth pass](sc2025-sixth.md) follows the four remaining inputs.
The slowest new decision took 4,970.04 seconds on
`2018D_VexRiscv-regch0-20-p1_step`.

Each timed run used one sequential Wassat release process with at most
[5,000 seconds per formula](https://satcompetition.github.io/2025/tracks.html).
Wall time includes parsing, solving and emitting the answer on a shared Mac.
Timing uses the monotonic clock and excludes decompression and independent
validation. The host slept during two pyramid trials. Both were repeated
without interruption in `fifth-repeat`.
The totals combine builds and retries. An official competition score would
require a uniform submission and certificates.

| Evidence | Added | Cumulative |
| --- | ---: | ---: |
| SAT with a checked model | 28 | 182 |
| UNSAT with an independently replayed proof | 3 | 82 |
| UNSAT with checked case coverage and residual proofs | 3 | 3 |
| UNSAT with checked AND projection and DRAT | 1 | 1 |
| UNSAT with checked mixed-gate projection and DRAT | 2 | 2 |
| Other UNSAT matching published verdicts | 31 | 116 |
| Other UNSAT with a mathematical cross-check | 0 | 9 |
| Other UNSAT with a checked circuit contradiction | 0 | 1 |
| UNSAT report only | 0 | 0 |
| Open | | 4 |

The independent checker read each new model against every clause in its
original DIMACS file. The archive had no answer for `case8.normalised`.
Its model satisfies all 18,687 clauses. The model for the unclassified
`st_815_74_9_2860.normalised` satisfies all 62,391 clauses. The archive also had no verdict for
`pj2016_k100`, whose model passed all 23,073,523 clauses.

For 3 inputs with no published verdict, an
independent checker proved that the cases cover the original clauses,
propagated equalities by truth tables and exported the surviving formulas.
Wassat generated DRAT for each of those formulas and drat-trim verified
each proof. For `pj2002_k500`, a separate verifier checked the direction of
each required implication in the original 116,969,319 clauses and emitted
a complete circuit. Wassat produced a DRAT proof for this circuit and
drat-trim verified it. For `Nb54T6`, the `ranking` build produced a fresh
DRAT proof in 4.13 seconds with `certify input.cnf --rank-drat output.drat`.
The [forward checker](../competition/check_extensions.cpp) verified 90,674
additions against the original input, including 32,680 RAT steps.
drat-trim also verified the same proof in 3,108 seconds.

Both archives lacked a verdict for `div_miter_lec__2`. Wassat generated
DRAT directly on this input in 34.49 seconds. drat-trim verified the
proof against a fresh extraction of the original 219,272 clauses in
11.90 seconds. The other large circuit with no archived answer,
`hhyp_cec_multi_2`, took 354.84 seconds including direct DRAT output.
drat-trim verified this proof against all 885,166 original clauses in
14.32 seconds. Both proof hashes are in the ledger.

For `x-epic_a19-p16_step`, the [independent checker](../benchmarks/gate_projection.cpp)
with `--fold` enumerated local truth tables and merged identical functions.
The resulting projection has 733,603 variables and 3,934,819 clauses.
The `mixed` build produced its proof with `--drat output.drat --sequential`.
For `nla-digbench-scaling_dijkstra-u_valuebound1_step`, the same
checker produced 2,937,121 variables and 19,259,573 clauses. The `ranking`
build generated DRAT in 158.07 seconds with the same flags and
`--conflicts 200000`. drat-trim verified both proofs. For each input,
a second extraction from the original reproduced the same bytes.
The ledger records the hashes of the check records.
The other 31 new UNSAT results match published verdicts.

## Remaining inputs

Full timeouts count completed 5,000-second runs in this pass. Each
run starts fresh on the original formula. Shorter trials and stopped
attempts are listed separately in the ledger.

| Input | Archive | Variables | Clauses | Full timeouts |
| --- | --- | ---: | ---: | ---: |
| `16_2` | UNKNOWN | 2,688 | 8,896 | 11 |
| `SAT_dat.k100-24_1_rule_2` | UNSAT | 1,621,756 | 6,356,692 | 16 |
| `dislog_a14_x14_n24` | SAT | 22,151 | 120,226 | 11 |
| `test_v7_r12_vr10_c1_s18160.smt2-stp212` | UNSAT | 314,295 | 1,258,524 | 16 |

## New decisions

| Input | Result | Search | Wall time (s) |
| --- | --- | --- | ---: |
| `Break_triple_14_48.xml` | SAT | round_robin | 0.015 |
| `Break_triple_16_70.xml` | SAT | round_robin | 0.017 |
| `mod4block_3vars_7gates` | UNSAT | synthesis_bound | 0.087 |
| `spg_300_300` | UNSAT | sum_trace | 0.252 |
| `goldcrest-and-11` | UNSAT | ordered_bdd | 0.254 |
| `goldcrest-and-14` | UNSAT | ordered_bdd | 0.442 |
| `circuit_32in32out_with_64gates_7in7out_dist128_seed2` | SAT | table_circuit | 0.508 |
| `baseballcover12with25_and5positions` | UNSAT | quota_bound | 0.515 |
| `crafted_n10_d6_c4_num9` | UNSAT | block_parity | 0.537 |
| `crafted_n10_d6_c4_num8` | UNSAT | block_parity | 0.544 |
| `HCP-446-105` | SAT | cycle_frontier | 0.681 |
| `cfi-rigid-s2-0064-04-or_2_shuffle_all` | UNSAT | domain_twins | 1.067 |
| `case8.normalised` | SAT | triple_walk | 1.140 |
| `circuit_48in64out_with_800gates_4in4out_dist128_seed3` | SAT | table_circuit | 1.154 |
| `bp4_LPI_FPBEQ_ZR.normalised` | SAT | split_ring | 1.949 |
| `Nb54T6` | UNSAT | tensor_bound | 3.879 |
| `6g_6color_366_050_04` | SAT | strip_coloring | 5.451 |
| `TT7F-33-24B` | SAT | tournament | 6.944 |
| `grs-32-128` | UNSAT | guarded_gates | 8.690 |
| `ITC2021_Late_10.xml` | SAT | round_robin | 9.019 |
| `bp4_TCO_CSO_IXA_LP_ZR.normalised` | SAT | split_ring | 10.377 |
| `pj2009_k80` | SAT | trace_cone | 14.294 |
| `ER_500_20_4.apx_1_DC-AD` | UNSAT | obligation_cover | 14.964 |
| `x-epic_a19-p16_step` | UNSAT | mixed_trace | 17.161 |
| `oisc-subrv-sll-nested-8` | UNSAT | gate_cases | 17.864 |
| `grs-256-64` | UNSAT | guarded_gates | 18.112 |
| `ncc_none_21015_5_3_3_0_0_11` | UNSAT | chain_tables | 20.858 |
| `b18` | UNSAT | window_miter | 21.841 |
| `pj2016_k100` | SAT | trace_cone | 22.609 |
| `bp4_BC012_AM_FPBEQ_ZR.normalised` | SAT | split_ring | 28.631 |
| `bp4_BC012_CSO_AM_FPBEQ_FPBLE_ZR.normalised` | SAT | split_ring | 29.817 |
| `bp4_BC012_CSO_FPBEQ_FPBLE_ZR.normalised` | SAT | split_ring | 30.166 |
| `st_659_37_25_686.normalised` | SAT | defense_walk | 32.426 |
| `pj2008_k200` | SAT | trace_cone | 33.163 |
| `div_miter_lec__2` | UNSAT | gate_miter + DRAT | 34.488 |
| `pj2002_k500` | UNSAT | trace_cone | 35.903 |
| `anbul-dated-5-15-u` | UNSAT | CDCL with preprocessing | 49.605 |
| `shuffling-1-s1769330284-of-bench-sat04-422.used-as.sat04-561` | UNSAT | CDCL with preprocessing | 70.433 |
| `16_16_booth_dadda_mapped_and_booth_wallace_mapped` | UNSAT | table_bound | 100.410 |
| `blocks-blocks-36-0.150-NOTKNOWN` | SAT | CDCL | 151.722 |
| `aaai10-planning-ipc5-pathways-17-step20` | UNSAT | CDCL with preprocessing | 153.379 |
| `UR-15-10p0` | UNSAT | CDCL with preprocessing | 193.359 |
| `oisc-subrv-and-nested-11` | UNSAT | gate_cases | 200.886 |
| `bp4_CSO_LP_FPBLE_ZR_YS.normalised` | UNSAT | CDCL with preprocessing | 213.729 |
| `nla-digbench-scaling_dijkstra-u_valuebound1_step` | UNSAT | mixed_trace | 243.494 |
| `st_815_74_9_2860.normalised` | SAT | defense_walk | 285.616 |
| `ncc_none_2_18_8_3_1_0_435991723` | SAT | CDCL | 320.630 |
| `at-least-two-traffic_kkb_unknown` | UNSAT | CDCL with preprocessing | 323.396 |
| `hhyp_cec_multi_2` | UNSAT | gate_miter + DRAT | 354.836 |
| `oisc-subrv-and-nested-12` | UNSAT | gate_cases | 356.373 |
| `b19_1` | UNSAT | window_miter | 370.462 |
| `brocard_problem_large` | UNSAT | CDCL | 411.577 |
| `g2-T49.2.0` | UNSAT | staged_elimination | 586.224 |
| `ITC2021_Early_12.xml` | SAT | CDCL with preprocessing | 711.006 |
| `contest04-lksat-n1100-m7545-k4-l4-s310659001.sat05-524.reshuffled-07` | UNSAT | CDCL with preprocessing | 820.795 |
| `g2-hwmcc15deep-oski15a10b10s-k20` | UNSAT | trace_prefix | 936.214 |
| `st_890_86_9_572.normalised` | SAT | defense_walk | 1,013.386 |
| `at-least-two-vmpc_28` | SAT | CDCL | 1,045.906 |
| `valves-gates-1-k617-unsat.shuffled-as.sat03-412` | UNSAT | CDCL | 1,448.754 |
| `stb_664_50.apx_2_DC-ST` | UNSAT | obligation_cover | 1,829.409 |
| `sted2_0x0_n219-342` | SAT | CDCL with preprocessing | 2,115.260 |
| `Circuit_multiplier24` | SAT | CDCL | 2,547.703 |
| `pj2008_k80` | SAT | CDCL | 2,746.456 |
| `oisc-subrv-and-nested-15` | UNSAT | gate_cases | 3,064.289 |
| `BubbleVsPancakeSort_9_4` | UNSAT | table_bound | 3,085.923 |
| `Circuit_multiplier29` | SAT | CDCL | 4,009.571 |
| `bivium-39-200-0s0-0xdcfb6ab71951500b8e460045bd45afee15c87e08b0072eb174-43` | UNSAT | CDCL with preprocessing | 4,146.086 |
| `2018D_VexRiscv-regch0-20-p1_step` | UNSAT | CDCL with preprocessing | 4,970.036 |

## Four earlier UNSAT results checked

The [initial pass](sc2025-coverage.md) had four UNSAT results supported
only by a solver report. These checks use new extractions of the original
files. They improve the evidence in the cumulative column without adding
decisions to the 72-input ledger.

* For `1-ET-512-K-120` and `1-ET-512-K-102`, the [independent counter
  checker](../benchmarks/check_independent_set.py) follows the implications
  of each choice through the counter. Even the cheapest surviving path
  requires 120 and 102 true choices respectively. The binary exclusions
  partition into ten connected components. Exact independent set sizes
  of 1, 3, 7, 18, 21, 21, 18, 7, 3 and 1 sum to 100. Run
  `python3 benchmarks/check_independent_set.py input.cnf 512` on each file.
* For `nla-digbench-scaling_dijkstra-u_valuebound1_transition`, running
  [gate_projection](../benchmarks/gate_projection.cpp) as
  `gate_projection input.cnf new-directory --fold` proved a contradiction
  without assumptions in 0.36 seconds. No residual proof is needed.
* For `REGRandom-K4-L1-Seed40`, Wassat produced a 14,903,309-byte DRAT
  proof in 0.38 seconds. Every clause introduced by bounded variable
  addition starts with its fresh pivot. The proof includes intermediate
  definitions used by later factorizations. The
  [forward checker](../competition/check_extensions.cpp) verified all
  130,669 additions, including 124,339 RAT steps, against the original
  825,728 clauses in 0.79 seconds. Its maximum opposite occurrences per
  pivot increased from 128 to 4,096 to check products with 2,048 rows.
  It checks every resolvent and rejected a proof with a single sign changed.
  drat-trim also verified the full DRAT proof, including the deletion
  records, in 982.34 seconds.

Replay the last result from the bit directory. The forward checker accepts
addition-only proofs, so retain all clauses throughout the check.

```sh
wassat certify input.cnf --bva-drat product.drat
c++ -std=c++17 -O3 competition/check_extensions.cpp -o check_extensions
grep -v '^d ' product.drat > additions.drat
./check_extensions input.cnf additions.drat
drat-trim input.cnf product.drat
```

The release executable had SHA-256
`ec0fe8e7a4d93c2ac36731c80f3a488544bec23d94ebf16cd9b3ff8ed17f5889`.
The original DRAT had SHA-256
`ab5df792da02a254a86810c7185b44c204c3a0c50724a3337a0846b5dda0cab7`
and the addition-only proof had SHA-256
`3ef734a2dac7e63619408e9de5bc4762e997232fc7fe5961552186342dacfde2`.

## What worked

* [Block parity](../lib/block_parity.w) uses explicit exclusions to
  show that disjoint rows must exhaust the columns enabled by a selector.
  It combines the implied parities with those of row pairs. Both crafted
  inputs have inconsistent parity constraints.
* [Domain compression](../lib/domain_twins.w) identifies values with
  identical exclusions outside their own row. Wassat compares full
  neighborhoods before merging and exhausts the reduced problem.
* [Obligation covering](../lib/obligation_cover.w) tracks both the rows
  a witness covers and the new rows it requires. Disjoint branches
  enumerate which witness first covers a pending row. When every row is
  required, a tie favors a witness covering many rows with few options
  for its own row. This cut the stable extension timeout to 1,829 seconds.
* [Quota bounds](../lib/quota_cover.w) weight the demands, then sum
  the largest contributions under the decoded size cap. On the baseball
  input the demands require 7,709 points. The best 25 can supply 7,708.
* [Copy ordering](../lib/copy_order.w) verifies each proposed swap against
  the clauses before ordering interchangeable copies by their first
  selected event. CDCL handles the remaining clauses.
* [Strip coloring](../lib/strip_coloring.w) reconstructs a triangular grid
  from the conflict graph, tests periodic colorings on smaller graphs and
  expands a solution back to the full strip. A period of 15 worked.
  The geometry is described in the [benchmark description](https://helda.helsinki.fi/server/api/core/bitstreams/9e85290f-9d06-4657-a238-9ac58f319e1c/content#page=69)
  and the [strip coloring paper](https://www.cs.cmu.edu/~mheule/publications/LPAR23-CNP.pdf#page=11).
* [Cycle search](../lib/cycle_frontier.w) solves a region with two exits
  by joining them through a temporary vertex. It fixes the resulting
  path, then adds cuts until the degree-two solution is one cycle.
* [Round robin scheduling](../lib/round_robin.w) rotates teams and
  alternates venues. Reversing dates and venues in the return leg
  avoids consecutive home or away games at the boundary. When this
  fails, [calendar repair](../lib/robin_calendar.w) estimates fixture
  limits from connected counter clauses, swaps venue patterns between
  teams and moves games among compatible dates. On `ITC2021_Late_10`
  the ninth pattern gave a schedule. Wassat solved 65,514 remaining
  clauses and checked all 770,862 original clauses.
* [Tensor bounds](../lib/tensor_bound.w) now read the compact parser's
  sentinel offsets and allow a wider axis in a matrix row index.
  Wassat checked all 312,012 cells in the 54 × 54 × 107 tensor.
  Each of six product terms contributes at most one to its matrix
  rank. The required rank is 54.
* [Truth tables](../lib/table_circuit.w) recover multiple output bits
  from excluded rows. A separate refutation path for ordered gates checks
  every valuation of the primary inputs in packed batches. A free gate
  output can be fixed only when all its downstream uses agree in sign.
* [Circuit windows](../lib/circuit_windows.w) propose matching signals
  by simulation and prove both implications on bounded cones. Any
  unexpanded input remains free. Wassat checked all 3,338 comparisons
  for `b18` and all 6,657 for `b19_1`.
* [Ordered decision diagrams](../lib/ordered_bdd.w) check each gate
  definition before composing its function. Interleaving the first
  two input words bit by bit keeps the Goldcrest diagrams small.
* [Clause chains](../lib/chain_tables.w) resolve linked triples and
  record which rows each resolvent excludes. When a single row remains,
  every bit in it is forced. This pinned 315,225 variables in the
  core-based generator instance. Wassat refuted the remaining 95,937
  clauses with CDCL.
* [Circuit cases](../lib/gate_cases.w) use the final assertion to
  split a disjunction. A conjunction with a negative input requires
  at least one false factor in that input. For each possibility Wassat
  propagates constants and signed equalities through the circuit and
  runs CDCL on the remaining clauses. Every branch must close.
* [Synthesis bounds](../lib/synthesis_bound.w) verify the selector,
  truth table and output constraints. The two target functions distinguish
  at least three cofactors of each input pair. At least one input must
  therefore feed two gates. Fixing that input drops the gate budget by
  two. Wassat exhausts the reduced search for every possible such input.
* [Defense walk](../lib/defense_walk.w) estimates how often each
  argument can survive its attackers. A local search uses these estimates
  to break ties when repairing a conflicting or undefended selection.
  Bit sets count affected neighbors when testing an insertion. On
  `st_659` this reduced the time for the same 25,802,198 moves from
  85 seconds to 32.43. On `st_815` it cut the time for 151,283,313 moves
  from 940.77 seconds to 285.62. On dense graphs the insertion score
  now responds to the current size of the selected set. It also penalizes
  reversing a recent move. This solved `st_890_86_9_572` in 1,013.39
  seconds after 338,928,206 moves. Both archives listed this instance as
  unknown. The independent check accepted all 79,728 original clauses.
* [Staged elimination](../lib/cnf.w) can now precede compact CDCL on
  large sparse hardware formulas with between 2.5 and 4 clauses per
  variable. The parser and physical memory limits still apply. This
  reduced `pj2009_k80` from a timeout to under 34 seconds.
  On the shuffled `valves-gates` instance the Staged configuration
  eliminated 564,978 variables. Wassat finished after 1,361,068
  conflicts in 1,448.75 seconds.
* [Preprocessing](../lib/preprocess.w) can number surviving variables
  in order of first use and restore their names before reconstructing
  the model. This shrank the search tables for `SAT_dat` from 1,621,756
  to 629,830 entries per variable array. In a 45,000-conflict diagnostic,
  the final search took 21.33 seconds instead of 38.28 and propagated
  128 million literals instead of 221 million. The changed variable order
  also changes the search path. On the STP bit-vector formula, both
  searches took about 6.1 seconds. A separate option resolves short
  clauses sharing a head. For example, agreeing mux arms can then imply
  the output independently of the selector value. It added 145,478
  ternary clauses to the STP formula before elimination.
* [Local SAT sweeping](../lib/gate_sweep.w) identified 122,272 merges
  on `SAT_dat`. Each accepted match requires both possible disagreements
  to lead to contradictions on a subset of the gate equations. The
  projection option then leaves 113,959 variables in the packed search,
  down from 607,852 with those same merges and reconstruction clauses.
  The difference is exactly the 493,893 fixed variables. Doubling the
  initial watch space with projection reduced watch list rebuilds from
  20 to 2. These counts come from separate 100,000-conflict diagnostics.
  None of these changes decided this input under the limit.
* [Gate miter](../lib/gate_miter.w) compares two circuits by checking
  internal signals first. For wide circuits, Wassat toggles each input
  separately to find the pins that change the output. It randomizes those
  pins in groups, starting with the ones used by the most gates. It checks
  proposed matches in order of the number of inputs they depend on.
  On `div_miter_lec__2` it proved 8,636 directional implications from
  4,333 candidate pairs before restoring the original output assertion.
  Sparse and dense input patterns filter false matches. When a comparison
  is expensive, Wassat copies a neighborhood of the two signals. It
  includes both definitions of previously matched gates and their proved
  implications. Inputs at the boundary remain free. This let Wassat prove
  the carry signals in `hhyp_cec_multi_2` and finish after 73,255 directions.
* [Ordered trace checks](../lib/trace_prefix.w) split a negative assertion
  into a disjunction. A pin can be replaced only under assumptions shared
  by every disjunct using it. Wassat moves word comparisons through banks
  of multiplexers and checks each disjunct incrementally. A refutation
  requires all of them. With trace units enabled, Wassat commits a
  literal once every remaining output requires it as a conjunct.
  This discharged all 18 checks of `g2-hwmcc15deep-oski15a10b10s-k20`
  in 936.21 seconds and 1,283,409 conflicts. The result agrees with the
  published UNSAT verdict.
  [Differential tests](../benchmarks/trace_prefix_test.py)
  check 120 circuits against all 4,096 valuations of their input pins,
  including encodings that give only one direction of a gate definition.
* [Gate closure](../lib/gate_closure.w) checks for complementary neighbors
  while sorting binary clauses, both before and after rewriting. For
  example, `(y OR x)` and `(y OR !x)` force `y`. On `SAT_dat` this
  reduced the clause count after rewriting from 4,974,866 to 4,725,004.
  Optional probing takes the rewritten clauses and tries both values
  of a variable. If both imply the same literal, it holds unconditionally.
  Opposite implications give a signed equivalence. Feeding those facts
  back through the gates left 4,072,726 clauses on the same instance.
  The second level of probing branches on clauses reduced to two open
  literals. A consequence shared by the children holds under their parent
  assumption. Wassat compares the parent trails before committing a unit
  or signed equivalence to the gate pass.
* [Shifted clauses](../lib/shifted_clauses.w) nominate a stride from
  the spacing of short clauses with matching relative literal numbers.
  At a restart, Wassat translates learned clauses of up to six literals
  into neighboring copies. It skips missing variables and checks every
  candidate by reverse unit propagation before admitting it.
  On `SAT_dat`, the detected stride was 15,562 variables.
* [Mixed traces](../lib/mixed_trace.w) validate ordered AND, XOR and
  multiplexer clauses. A one-sided gate must support every downstream
  use. Signed congruences on `x-epic` reduced 1,636,233 variables to
  541,836 before CDCL. The same checks on the Dijkstra benchmark
  reduced 5,816,912 variables to 2,936,863 for a 15,517-conflict search.
* [Binary counts](../lib/sum_trace.w) extract lower bounds on binary
  words and check each local weighted identity by enumerating the
  allowed assignments. On `spg_300_300`, two counts of 300 bits
  each must reach 210. Taking the second twice gives a minimum of 630.
  Resolving 299 triples and consuming each occurrence at most once
  gives an upper bound of 601. The `counts` build restricts extra
  range clauses to negative pairs and rechecks the same contradiction.
  [Differential tests](../benchmarks/sum_trace_test.py) mutate the
  adders, ranges and implications and compare with exhaustive search.
* [Guarded equations](../lib/guarded_gates.w) detect word equalities
  controlled by opposite selectors. On both GRS formulas, Wassat splits
  four controls, merges signed wires and cancels shared XOR terms in
  each of 16 cases. Four cases conflict during propagation. The remaining
  12 require CDCL on the original clauses with equivalent wires replaced.
  Any inconclusive case sends the input back to ordinary search.
  [Random circuit tests](../benchmarks/guarded_gates_test.py) compare
  both outcomes to exhaustive search.
* [Circuit traces](../lib/trace_cone.w) check signed uses of ordered
  AND gates. They fold constants, merge identical gates and keep all
  primary inputs free. Wassat checks every lifted model against the
  original clauses. A separate [verifier](../benchmarks/trace_projection.cpp)
  checks implications backwards from the assertion and regenerates
  the projected formula for DRAT replay. The three SAT traces were
  repeated after removing the earlier all-enabled assumption.
* [Pyramid rings](../lib/layered_ring.w) distribute the two end
  labels across the two axes. After exact cover, reflections of the
  label pairs and transposition of the interior can satisfy label
  ordering while preserving the prescribed boundary. When the vertical
  center is fixed to zero, the search repeats a label on one base axis
  and moves its mate to the end of the other. It checks that the center
  labels appear in order before enumerating the off-center positions.
  With the vertical label third, a perimeter pair can forbid two
  labels from sharing a cell. Separating them by layer allows repeated
  labels on the shorter axes. Wassat solved all four remaining pyramids
  this way, with the fixed center handled by the first variant.
* [Tournament completion](../lib/tournament.w) recovers fixed arcs from
  triangle implications. It counts the transitive sets gained and lost
  when an arc is reversed and avoids immediately reversing the same arc.
* [Sparse triple coloring](../lib/triple_walk.w) tracks which flips
  would turn mixed triples monochromatic. When a wider negative clause
  replaces individual bans, it tries both color orientations as needed
  and checks the original constraints.

### Replaying circuit cases

The [independent checker](../benchmarks/gate_projection.cpp) intersects
the truth tables of groups of original clauses on at most four variables.
First it refutes the conjunction of the negated case literals. Then for
each case it propagates only facts common to all surviving valuations
of a group. A contradiction closes the case. Otherwise it substitutes
those facts into the clauses and numbers the remaining variables anew.
The first branch may omit clauses outside the output cone. A refutation
of this weaker formula still excludes every model of the branch.

To regenerate and verify the residual proofs from a decompressed input,
run from the bit directory with Wassat and drat-trim on PATH.

```sh
c++ -std=c++17 -O3 benchmarks/gate_projection.cpp -o gate_projection
python3 benchmarks/guard_proof.py write input.cnf evidence --project ./gate_projection
python3 benchmarks/guard_proof.py replay input.cnf evidence --project ./gate_projection
```

These are proofs of the individual residual formulas. The ledger records
a SHA-256 digest for the bundle. Its input is the GBD ID on the first
line, the ordered space-separated cover literals on the second and then
one line per live case in numerical order. Each line has the zero-based
case index, residual DIMACS digest and DRAT digest separated by spaces.
All lines end with LF. Regenerating proofs can change their bytes.

## Reproduction and accounting

The Long batches used `--fast --sequential` with the
[long environment](../benchmarks/sc2026-long.env) and `WASSAT_PROFILE=1`.
The DRAT batches used `--sequential --drat proof.drat` with profiling only.
Long DRAT used the same flags and added `WASSAT_LONG_SEARCH=1`.
SLS 11 used `sls --flips 2000000000 --seed 11` without environment overrides.
The Raw batch also set `WASSAT_ARMS=1`, `WASSAT_PRE_ARMS=0` and
`WASSAT_REPHASE_FREE=1`. The Compact batch added `WASSAT_KSEARCH=1`,
`WASSAT_KCHRONO=1`, `WASSAT_LEARNED_WINDOW=8192` and
`WASSAT_INPROCESS=0` to the Long environment. The Staged batch
added `WASSAT_STAGE_PRE=1`, `WASSAT_KSEARCH=1` and
`WASSAT_KCHRONO=1` to the Long environment. Stable added
`WASSAT_STABLE_ONLY=1`, `WASSAT_REPHASE_FREE=1` and `WASSAT_INPROCESS=0`
to Staged. Shrink added `WASSAT_SHRINK=1`, `WASSAT_KVIVIFY=0`,
`WASSAT_INPROCESS=0` and `WASSAT_LEARNED_WINDOW=4096` to Staged.
Focused added `WASSAT_FOCUSED_ONLY=1`, `WASSAT_KVIVIFY=0`,
`WASSAT_INPROCESS=0` and `WASSAT_TARGET=1` to Staged.
Packed and Packed stable added `WASSAT_PACK_SEARCH=1` to Staged and
Stable respectively. Resolved added `WASSAT_GATE_RESOLVE=1` to Packed.
Trace units added `WASSAT_TRACE_UNITS=1` and `WASSAT_KVIVIFY=0` to Staged.
Pair probes added `WASSAT_GATE_PROBE=1` to Packed stable.
Classic set `WASSAT_KSEARCH=0` and `WASSAT_INPROCESS=0` on Packed.
Shifted added `WASSAT_SHIFT_CLAUSES=1` to Pair probes.
Expanded set `WASSAT_BVE_MARGIN=16` on Pair probes.
Wide set `WASSAT_BVE_MARGIN=24` on Pair probes.
Nested 16 and Nested 24 set `WASSAT_GATE_PROBE=2` on Expanded and Wide respectively.
Shared set `WASSAT_KCHRONO=0`, `WASSAT_KREDUCE=0`, `WASSAT_HBR=8`,
`WASSAT_GATE_PROBE=1`, `WASSAT_BVE_MARGIN=8` and `WASSAT_REPHASE_FREE=1`
on Packed.
Ramped and Ramped wide set `WASSAT_BVE_RAMP=1` on Expanded and Wide
respectively. This orders pivots by estimated net clause growth and
raises the per-pivot allowance in three steps from zero to the selected limit.
Swept and Swept wide set `WASSAT_GATE_SWEEP=1` on Ramped and Ramped
wide respectively. A simulation suggests candidate equalities. Wassat
checks both directions by bounded search on at most 96 gate equations
before merging outputs. Unproved matches leave the variables separate.
Core and Core wide set `WASSAT_GATE_CORE=1` and `WASSAT_WATCH_EXTRA=100`
on Ramped and Swept wide respectively. The first setting defers fixed
and equivalent variables until model reconstruction when every remaining
clause references only representatives. The second doubles the initial
space for watched literals.
The ledger includes 208 completed trials on 72 distinct inputs.
The remaining 4 include 1 SAT, 2 UNSAT and
1 unknown in the archive. All four reached the full limit on multiple builds.
The last ten trials used gradual elimination, local SAT sweeping or
projection. All ten timed out. The two separate local searches exhausted
their flip budgets without a model.

Each numeric batch cell records the wall time of a decision. Blank cells
have no completed trial in that batch. The maximum budget is for this pass
only. An early cycle-search build failed on a model conversion. The first
ordered diagram build parsed a division as a map operation. The ledger
also records an unsupported loop keyword in the first gate resolution
build. Each of these errors has a subsequent retry. Some older runs were
stopped to free resources for a revised search or after a decision.
Duplicate decisions count once, preferring the retained implementation
and then the shorter run.

| Batch | Build | Mode | Limit (s) | Runs | SAT | UNSAT | Timeout | Unknown | Error | Stopped |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `fifth-seq` | lines | Long | 5,000 | 11 | 0 | 4 | 7 | 0 | 0 | 0 |
| `fifth-large` | lines | Long | 5,000 | 5 | 3 | 1 | 1 | 0 | 0 | 0 |
| `fifth-blocks` | blocks | Long | 45 | 2 | 0 | 2 | 0 | 0 | 0 | 0 |
| `fifth-twins` | twins | Long | 60 | 3 | 0 | 3 | 0 | 0 | 0 | 0 |
| `fifth-hits` | hits | Long | 2,300 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-graph` | graph | Long | 5,000 | 8 | 2 | 4 | 1 | 0 | 0 | 1 |
| `fifth-strip` | strip | Long | 100 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| `fifth-oblig` | oblig | Long | 5,000 | 2 | 0 | 1 | 1 | 0 | 0 | 0 |
| `fifth-robin` | robin | Long | 60 | 2 | 2 | 0 | 0 | 0 | 0 | 0 |
| `fifth-cuts` | cuts | Long | 50 | 1 | 0 | 0 | 0 | 0 | 1 | 0 |
| `fifth-cutset` | cutset | Long | 50 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-loops` | loops | Long | 50 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-tables` | tables | Long | 450 | 2 | 2 | 0 | 0 | 0 | 0 | 0 |
| `fifth-narrow` | narrow | Long | 50 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| `fifth-bounds` | bounds | Long | 5,000 | 2 | 0 | 2 | 0 | 0 | 0 | 0 |
| `fifth-pj` | lines | Long | 5,000 | 2 | 0 | 0 | 1 | 0 | 0 | 1 |
| `fifth-copies` | copies | Long | 600 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-quota` | quota | Long | 30 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-other` | quota | Long | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-tourney` | tourney | Long | 200 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-arcs` | arcs | Long | 200 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| `fifth-triples` | triples | Long | 60 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-sparse` | sparse | Long | 60 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-odd` | odd | Long | 60 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| `fifth-hardware` | odd | Long | 5,000 | 2 | 0 | 1 | 0 | 0 | 0 | 1 |
| `fifth-window` | window | Long | 720 | 2 | 0 | 2 | 0 | 0 | 0 | 0 |
| `fifth-puzzles` | window | Long | 5,000 | 3 | 0 | 0 | 2 | 0 | 0 | 1 |
| `fifth-diagram` | diagram | Long | 5,000 | 2 | 0 | 0 | 0 | 0 | 2 | 0 |
| `fifth-pins` | pins | Long | 5,000 | 2 | 0 | 2 | 0 | 0 | 0 | 0 |
| `fifth-synth` | synth | Long | 60 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-spread` | spread | Long | 650 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| `fifth-track` | spread | Long | 5,000 | 7 | 2 | 1 | 4 | 0 | 0 | 0 |
| `fifth-network` | spread | Long | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-cases` | cases | Long | 5,000 | 6 | 0 | 6 | 0 | 0 | 0 | 0 |
| `fifth-machines` | cases | Long | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-chains` | chains | Long | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-ranked` | ranked | Long | 5,000 | 2 | 0 | 2 | 0 | 0 | 0 | 0 |
| `fifth-defend` | defend | Long | 5,000 | 3 | 2 | 0 | 1 | 0 | 0 | 0 |
| `fifth-sparsepre` | sparsepre | Long | 5,000 | 3 | 1 | 0 | 1 | 0 | 0 | 1 |
| `fifth-sparsebig` | sparsepre | Long | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-raw` | sparsepre | Raw | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-center` | center | Long | 5,000 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| `fifth-rings` | rings | Long | 5,000 | 5 | 5 | 0 | 0 | 0 | 0 | 0 |
| `fifth-repeat` | rings | Long | 5,000 | 2 | 2 | 0 | 0 | 0 | 0 | 0 |
| `fifth-trace` | trace | Long | 5,000 | 3 | 3 | 0 | 0 | 0 | 0 | 0 |
| `fifth-extended` | trace | Long | 5,000 | 2 | 0 | 0 | 0 | 0 | 0 | 2 |
| `fifth-general` | trace | Long | 5,000 | 3 | 0 | 1 | 2 | 0 | 0 | 0 |
| `fifth-fold` | fold | Long | 5,000 | 3 | 3 | 0 | 0 | 0 | 0 | 0 |
| `fifth-foldbig` | fold | Long | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-walkbits` | walkbits | Long | 5,000 | 3 | 2 | 0 | 1 | 0 | 0 | 0 |
| `fifth-full` | walkbits | Long | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-congruent` | congruent | Long | 5,000 | 2 | 0 | 0 | 0 | 0 | 0 | 2 |
| `fifth-guardflat` | guardflat | Long | 5,000 | 2 | 0 | 0 | 0 | 0 | 0 | 2 |
| `fifth-guardprop` | guardprop | Long | 5,000 | 2 | 0 | 2 | 0 | 0 | 0 | 0 |
| `fifth-calendar` | calendar | Long | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-fixture` | fixture | Long | 5,000 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| `fifth-tensor` | tensor | Long | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-direct62` | ranking | DRAT | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-direct82` | ranking | DRAT | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-mixed` | mixed | Long | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-widegate` | widegate | Long | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-repeatgate` | repeatgate | Long | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-sums` | sums | Long | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-counts` | counts | Long | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-compact` | counts | Compact | 5,000 | 8 | 1 | 1 | 4 | 0 | 0 | 2 |
| `fifth-adaptive` | adaptive | Long | 5,000 | 1 | 1 | 0 | 0 | 0 | 0 | 0 |
| `fifth-staged` | adaptive | Staged | 5,000 | 2 | 0 | 1 | 1 | 0 | 0 | 0 |
| `fifth-staged2` | adaptive | Staged | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-staged3` | adaptive | Staged | 5,000 | 6 | 0 | 0 | 2 | 0 | 0 | 4 |
| `fifth-consensus` | consensus | Staged | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-lut33` | rankedlut | Long DRAT | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-lut34` | rankedlut | Long DRAT | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-full34` | ranktime | Long DRAT | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-focus33` | rankfocus | Long DRAT | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-focus34` | rankfocus | Long DRAT | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-stable` | rankfocus | Stable | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-local34` | ranklocal | Long DRAT | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-bias34` | rankbias | Long DRAT | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-bias33` | rankbias | Long DRAT | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-front34` | rankfront | Long DRAT | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-prefix` | prefix | Staged | 5,000 | 1 | 0 | 0 | 0 | 0 | 0 | 1 |
| `fifth-shrink` | prefix | Shrink | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-direct44` | prefix | Long DRAT | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-focused` | prefix | Focused | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-packed` | packing | Packed | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-packedstable` | packing | Packed stable | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-resolved` | resolve | Resolved | 5,000 | 1 | 0 | 0 | 0 | 0 | 1 | 0 |
| `fifth-resolve2` | resolve2 | Resolved | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-units` | units | Trace units | 5,000 | 1 | 0 | 1 | 0 | 0 | 0 | 0 |
| `fifth-packed2` | packing | Packed | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-pairprobe` | pairprobe | Pair probes | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-classic` | pairprobe | Classic | 5,000 | 3 | 0 | 0 | 3 | 0 | 0 | 0 |
| `fifth-shifts` | shifts | Shifted | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-focused2` | shifts | Focused | 5,000 | 2 | 0 | 0 | 2 | 0 | 0 | 0 |
| `fifth-expanded` | shifts | Expanded | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-wide` | shifts | Wide | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-nested16` | nested2 | Nested 16 | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-nested24` | nested2 | Nested 24 | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-shared` | nested2 | Shared | 5,000 | 4 | 0 | 0 | 4 | 0 | 0 | 0 |
| `fifth-generalwalk` | nested2 | SLS 11 | 5,000 | 2 | 0 | 0 | 0 | 2 | 0 | 0 |
| `fifth-ramped` | ramped | Ramped | 5,000 | 3 | 0 | 0 | 3 | 0 | 0 | 0 |
| `fifth-rampwide` | ramped | Ramped wide | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-sweptwide` | sweep | Swept wide | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-swept` | sweep | Swept | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |
| `fifth-coreplus` | coreplus | Core | 5,000 | 3 | 0 | 0 | 3 | 0 | 0 | 0 |
| `fifth-corewide` | coreplus | Core wide | 5,000 | 1 | 0 | 0 | 1 | 0 | 0 | 0 |

| Release build | SHA-256 |
| --- | --- |
| `lines` | `b5241c2a009c4e567513cb70c77a45900aa43d913283ecb81295a126d4bf1c7f` |
| `blocks` | `b556ec06ec52eb5f8bc36220ca6634d23c4b117d8184ba34de389e5152aad72e` |
| `twins` | `9506857b12d4546b49460696d84b10ece59a9ef5b124e2482065e8ccd5ba5e60` |
| `hits` | `cfe63ab45e791664d6563de7d290aee088af846c40ae72240a4202340f50e261` |
| `graph` | `72ceeb07dc9fe7f2a002a9ef3ad90495d849e7d216e9204600a0268234d2e0fa` |
| `strip` | `2d879d9bd66f84349157b04f1f9c5a05157bf79657d7e4c0ffd62989a14d6e7d` |
| `oblig` | `3d50ac82999495a45191413eda7ea909552fa1c1ab01b56b036e466abe9de339` |
| `robin` | `48ff930f3f4d44e34f8fce00d35f58be2993a829e072bc7b633e5bb6e69767a7` |
| `cuts` | `c0705a117025d3349744a5d701f148185ceeaa2673cf8d975790ab76297792e3` |
| `cutset` | `a9ee88156369d201864f22309e2f3180e496f402566d36cca5cf3355af264d23` |
| `loops` | `8ea2eec3bdea261676d50e20fa5295f34aef8d0eb4501baa9b99ff782a93e5aa` |
| `tables` | `f9269bba9f0eb02ac62e36d480c364399250d84a25fd3a2d445fb990f18b3f17` |
| `narrow` | `915e1fd145cb55cebc640f3b7ecfcc741276196b4377f043e5e5659b8210dee4` |
| `bounds` | `12d2d76be5dc9b7006eaea89cbf1359e37e94b3f6e49ee0afba89a84bc3461b3` |
| `copies` | `95bfdfcfb7ab6ec1115b310d04bbca301834945a6b958068fcaa63eb46a9e655` |
| `quota` | `8f7cc2d54a9d693a641fe1f7f6bee855c8cb335f9d478dec6f396954b9449485` |
| `tourney` | `1b08ad87cd6263deb779b3c7dd5f742ff3aee9d6d40590bd0ca008872e2a1a38` |
| `arcs` | `253a6a2af7cc824e1322f9b2918f4abe515f37ec3b419154f228fe426d8c3e63` |
| `triples` | `4fed2cd3581d72d562978d32a6a89722b73910d991546c2e7705c2a4da59367f` |
| `sparse` | `e69b342ec1da7fac70a7ad917c5d79e04c387148c68bdef388516436e07d47d3` |
| `odd` | `d085a6513012871197133549eedb949e2e459cc8a4ed9d51d2d37e6c16ae7dc8` |
| `window` | `6428f7024ad2ee95c0f21ce31775019509918d1bd0274958407ad562fdffe78f` |
| `diagram` | `064799d720e876720b176deaca6faa2c3ae7b76a0e8b62390459ce4e9199bc4d` |
| `pins` | `78a2f292947d47498ed85b10a6e95de04cd69662af0e4f312ffe5b4297827441` |
| `synth` | `b06208f01fc7a3b3ab5b59a3e4f2c5dc3ddfd0bcb4f6a3c80fbe974ea44fa8c2` |
| `spread` | `1d11250507bd03f08ad15f664fa7f6da18a37974fbc875ad4768f793a5f3140e` |
| `cases` | `fee34575a7e3a0606436cc78ace40425eeabe3e762424dd730d21c6a8c1b813d` |
| `chains` | `d571575f7234d7d7db4f71795bc244d78f1983bf1b98c0dbd074ce274fd95deb` |
| `ranked` | `c07efeaf6fff9666695356757bd43404859017bf4bd2e47589a1b0e56f32678b` |
| `defend` | `761f97e1ec1b16a49595f540b65471b6626309d86a62fa34ce100fb49cc1b3d9` |
| `sparsepre` | `58d997e015999a3949c4eed4ed9dc218aa4ebb052d149bee131357920142ed5e` |
| `center` | `5a06974a7ee2b389d934a0c90534fc42138294743b9e6b328b6dbe2ad4869525` |
| `rings` | `12291c7cfdf4217ba458987cae81e8e8ce467d191e70f35999872925535b953a` |
| `trace` | `ea881758585a4b2d8520555c1a63ddac42b8daebd03dfcdbb6777a029b375302` |
| `fold` | `191e834ec562e4564efd42880351b96b6a2943ae3d139c51e8524906a277c84b` |
| `walkbits` | `63f3be1f9bcc21cd677f660b61b8540190cfa6c3db2175f20ed884ed9d993b83` |
| `congruent` | `8fdedcfce83741b6ff00eea094f80d9d2b0369431a9620907cfbaad0075bd1ec` |
| `guarded` | `67a88cab5f07bbd5dc6204733b05aa6feb470f727fd0301c95f795487eefa32f` |
| `guardflat` | `8c64fcb814f2eaed2798506b19960450cb1a0068663c7911a539f1f6df9bf3bb` |
| `guardprop` | `d3122e81a9eb7efda69d24b9c519d8c07dd4920770668ad61f94e987a149032d` |
| `calendar` | `fc5fcf9acee5c26a1ea1a9d3414b7e00c105e8f99911c84d5383a4649fc27935` |
| `fixture` | `c3dfa794f954da7744bd8f01a673072c433bdebd7bbf5d364563595498bd1e46` |
| `tensor` | `f2d66b23c9f109369fddf36043cfa821c3ef7eaa7ec634abc0ba54b1e8bc2b04` |
| `ranking` | `bac96f021e39b857fb0f4e4c9c0a72e981f3392cdaf5571d43e018fb40283b11` |
| `mixed` | `a5cb034809c95fe9d2bb61edeac85152c0a08e0baa24198e829ffbf64c822226` |
| `widegate` | `dd570b481be1bdb8f5c9ecd9a488ba8161b66bfdb243d279974fa5a2bbb0015c` |
| `repeatgate` | `617f4ce08ef768377d9cbeb33197ebebcdcac60b6495fca574310b9151e763e8` |
| `sums` | `e40a09c54a687567734394cc16ae0dc6b83538e2a8e57d0c91b225bebc8214f9` |
| `counts` | `93d3c00888f28a41104a5613090c02931af092bfaac7de2a01eee2020b53b93d` |
| `adaptive` | `aee46e6dc817754887bf338edfa514a30d4f7127171c8913561f563a5bdd5498` |
| `consensus` | `4b38b3f2f7b3ebb282e0ab857b651a273aa40c4d276d90cdf99b55b609a392fb` |
| `rankedlut` | `dae1385bab04efd0b884d86dd72a41c4a5ba61c04f57b47bff26c7a057d5be20` |
| `ranktime` | `5a28162f313a9cfc8daad0305301b80f80c939e4314a720bcfaff4e5f21aa63f` |
| `rankfocus` | `c9a1537d87d31c47416f4e027bfdd6023b9d1b9bba46672d867689d02ebbc8cb` |
| `ranklocal` | `69bd2a9fcd791a87b984a5232a91cf82bb497328787e674abfc7d81bf67ff69c` |
| `rankbias` | `7caca56796011e04dbb23395dc7cb30690a36ff7414859b5c04fa03ac76618c1` |
| `rankfront` | `0a558fa66f7eedf6fc2b3671f2da5d2e8a0bf309c88f0f378feb4d054953c6cb` |
| `prefix` | `143e519c52d3c01e645ffd90fa287279994c314f237b4d6c4f720d0aefdbf36a` |
| `packing` | `7488d11f43a1f4d8bd4ee94d88078c8a93bf2d25fa2544e1c9d7754000309f4b` |
| `resolve` | `2b2484290439624aca6680707149595fe2231aa2d81a6ae369050dc6b4947668` |
| `resolve2` | `e956fc6c4c532d10a4ab15b68325ba2060c7631ac31a727935a2e19406cdc315` |
| `units` | `ca3e8124d01f4951356841c1cb828dcae5a3da4b23e5f3a8ee8f3bad20df670b` |
| `pairprobe` | `3b539a604e152ca5d57af0b4a9792fd630644ff236107407ca065499cac1ce73` |
| `shifts` | `18abc42ef98bcffc92e32c06ce0084ab49a1559151dd7564e4efeec195e15135` |
| `nested2` | `de2d736888fe34ce46e704cc3275d93138aaba107ddbad35b38571fa79e63f16` |
| `ramped` | `eec59270d24c2353e6e5b2107eceafb98fd7bb1a263668df33996b402abc55db` |
| `sweep` | `fe9ffc451a599fe8cb38d8c25a6bcea11c86c19559688bf2e2939e90dd6095eb` |
| `coreplus` | `75f0e179a370cc38304d7bd01070ea65da0efd7054bd199b80de402c99982c86` |
| `long5` | `311fea6a4c67ef56166270b711655e16b930c0904403a5661fd5e2b7d254e57d` |
