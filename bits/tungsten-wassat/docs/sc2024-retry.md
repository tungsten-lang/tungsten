# SC2024 retries after the first 350 decisions

The [third pass](sc2024-long.md) left five inputs open. Each had already
received a full 5,000-second attempt. The same 45 exclusions from the
[first sweep](sc2024-coverage.md) remain outside this set.

Wassat decided all five inputs within 5,000 seconds each. Timed coverage
now reaches **355 of 355** in scope, with 150 SAT and 205 UNSAT.
Independent local checks cover 262 decisions, including all of the last
21. The other 93 agree with published UNSAT results. These measurements
combine multiple release builds and configurations.

| Input | Result | Solver seconds | Independent check | Check seconds |
| --- | --- | ---: | --- | ---: |
| `test_v7_r17_vr5_c1_s25451.smt2-cvc4` | UNSAT | 68.009 | Binary32 replay | 1,240.690 |
| `Schur_161_5_d38` | UNSAT | 911.731 | Exhaustive coloring search | 303.287 |
| `sokoban-p16.sas.ex.15-sc2016` | UNSAT | 1,511.967 | DRAT replay | 927.945 |
| `2dlx_ca_bp_f_liveness` | UNSAT | 4,303.863 | 14 separate case replays | 9,095.782 |
| `g2-hwmcc15deep-6s161-k17` | UNSAT | 4,734.865 | DRAT replay | 757.490 |

The last decision came from a [grouped search](#timed-decision-on-the-original-input)
on `2dlx_ca_bp_f_liveness.cnf.xz` (#20). The numbers are local indices.
Use filenames or instance IDs to match the competition set.
The [original author's benchmark list](https://miroslav-velev.com/README_LIVENESS_UNSAT_1_0.htm)
classifies that filename as UNSAT, with the same 202,253 variables,
4,313,014 clauses and 12,562,188 literals. Wassat's
[conditional proofs](#splitting-the-liveness-circuit-by-instruction-count)
establish UNSAT independently of that classification.

## Guarded floating-point comparisons

On `test_v7_r17_vr5_c1_s25451.smt2-cvc4.cnf.xz` (#11), Wassat recovered
seven binary32 inputs and 15 complete comparisons out of 17. It verified
the input bounds, checked 105 significand products on all 2²⁴ possible
operands, and proved the eight comparisons needed for a contradiction.
Each bit of each intermediate word has to pass a SAT implication check.
The final integer margin includes the cost of floating-point rounding.

The [guarded decoder](../lib/float_guards.w) runs inside Wassat. The
68.009 seconds include writing a structural certificate. A second release
built using the current checkout's compiler took 72.476 seconds and
produced the same certificate byte for byte. Both used the original
56,097,693-byte DIMACS file.

The [independent checker](../competition/check_guarded_float.cpp)
reconstructed the selected product wires and used Z3 to check the word
operations on subsets of the original clauses. It verified all eight
comparisons and a positive margin with a larger rounding allowance.
It rejected a changed coefficient and a missing input-bound projection.
See [the arithmetic and replay procedure](float-bound.md) for details.

## Reconstructing the Schur coloring

On `Schur_161_5_d38.cnf.xz`, Wassat returned UNSAT in **911.731 seconds**
on one core. The published status in the ledger was unknown. An independent
[checker](../competition/check_schur.cpp) took 303.287 seconds with two
workers. Both searches visited **483,612 prefixes** and **43,693,521,578**
nodes in the remaining search. This is an exhaustive check of a relaxation
derived from the original input. It does not produce a DRAT proof.

The [solver](../lib/schur_bound.w) recovers an ordered list of color
choices. For each sum `x + y = z` and color available at all three
positions it requires a negative input clause that forbids selecting all
three choices. A binary clause can be stronger than the required ternary.
This also handles doubling. If a model selected several colors for one
position, choosing any one would still satisfy these exclusions.

The first two positions have implicit colors. The first four colors are
interchangeable once the solver drops extra restrictions, and the fifth
is unavailable on the prefix. A model would therefore give a sum-free
coloring in the larger search. The solver introduces prefix colors in
first-use order. After the prefix, choosing a number in a color rules out
sums and absolute differences with the members already in that color.
Two 63-bit words and their reflections let the solver update all of those
exclusions at once. It branches on a smallest remaining domain, preferring
ties where the delayed color is already excluded. A coloring or an expired
deadline leaves the input undecided by this method.

The checker re-reads the original clauses, tests sums using sets, and
tracks available colors with 128-bit words. It explores colors in reverse
order. Both programs declined the projection after removal of one required
negative clause. A five-position colorable control returned SAT in Wassat,
and the checker found a coloring.

## Streaming the preprocessing proof

On `sokoban-p16.sas.ex.15-sc2016.cnf.xz`, the first direct proof attempt
exceeded the capacity of the typed byte array before search began. The
[preprocessor](../lib/preprocess.w) now appends complete DRAT lines in
chunks of about 1 MiB to the reserved temporary file. The solver appends
the last chunk and its search proof before publishing a successful result.
Standard output still uses the in-memory path.

With the same preprocessing settings Wassat eliminated 2,239,485 of
2,343,808 variables and generated a 13,168,001,525-byte DRAT proof in
**1,511.967 seconds**, including parsing and writing the proof.
The independent `drat-trim` replay took **927.945 seconds** on the original
formula. The archive stores the proof compressed and records the SHA-256
digest of the original proof bytes. The separate decision run on the same
input was stopped after the proof-producing run succeeded.

## Hardware verification

On `g2-hwmcc15deep-6s161-k17.cnf.xz`, Wassat finished in
**4,734.865 seconds** with a 9,323,048,666-byte DRAT proof. The heavy
preprocessing arm eliminated 27,841 of 44,195 variables. The remaining
search took 19,072,069 conflicts. The run finished about 265 seconds
inside the competition limit. The separate `drat-trim` replay on the
original CNF took 757.490 seconds.

The repeated circuit has 13 potential failure stages. A short attempt
to split the individual outputs closed only six of them. The successful
run used the ordinary heavy search on the whole formula. It needed no
assumptions about which stage could fail.

## Other trials

On `2dlx_ca_bp_f_liveness`, the output is a disjunction of 14 groups.
Each group is a conjunction of three tests. An asserted false output
requires at least one false test in every group. Short assumption probes
closed none of 42 individual alternatives or 139 sampled combinations.
The proof-producing run reached a 6 GiB output cap after 1,570.643 seconds.
The separate decision run timed out at its 4,120-second cutoff.
Short diagnostic probes are outside the ledger.

A later run on the original input combined gate sweeping, probing and
focused search. Gate closure fixed 20,480 variables and reduced the
formula from 4,313,014 to 3,743,270 clauses. The Mac slept during search.
The 5,000-second watchdog recorded a timeout after 5,200.968 wall seconds
when the machine woke. The run produced no decision and cannot establish
how long uninterrupted search takes.

Separately, an experimental Tungsten driver factored repeated gate
inputs and deferred the trailing equality constraints. It rejected 272
candidate models after adding 18,543 violated clauses. Sleep interrupted
this diagnostic run as well. The 4,020-second watchdog stopped it after
4,394.129 wall seconds. The driver is outside the measured release.

A disk guard stopped three concurrent runs when free space fell below
19 GiB. Those were a second hardware search after the #16 proof had
finished, a direct proof attempt on #11 at 3,421.677 seconds and a
decision run on #11 at 4,918.336 seconds. Two subsequent decision runs avoided proof
output. Free space dropped below their 14 GiB threshold, stopping focused
search on #11 after 1,690.754 seconds and stable search on #20 after
1,687.760 seconds. The ledger counts all five as resource stops.

Of the 15 recorded trials, five returned verified decisions, two timed
out, five stopped on disk space, two failed during proof generation, and
one was stopped after a successful parallel trial on the same input.

### Projecting the equality rules on #20

The 148,311 clauses following the unit are 49,437 triples. Each triple
encodes the three implications among the edges of an equality triangle.
An exploratory reconstruction found two components with 96 and 43
terms. Of the 3,423 equality variables, the preceding circuit uses
2,809. The other 614 occur only in the rules.

The [experimental Wassat driver](../benchmarks/horn_search.w) works
directly on the original clauses. It does not require term identities
or a particular graph. It shares repeated pairs of inputs to complete
AND gates and searches the circuit incrementally. For a candidate
assignment, the [projection](../benchmarks/horn_projection.w) starts
with true shared inputs and applies rules of the form `a & b -> c`.
If a false shared input becomes true, the recorded reasons yield a
clause on the original shared inputs. Otherwise the least closure
supplies values for the private variables. A SAT result requires a
successful replay of every original clause.

The `cone` mode first follows one forcing clause for each output it
visits, starting at the unit. It tries to reject the candidate using
only the shared inputs on those paths. If this fails, it performs the
full check. The `full` mode always starts with all shared inputs.

| Mode | Conflicts allowed | Rejected candidates | Projected clauses | Max width | Wall seconds | CPU seconds |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| full | 100,000 | 124 | 24,682 | 26 | 33.087 | 33.088 |
| cone | 100,000 | 103 | 1,293 | 11 | 35.538 | 35.500 |

Both runs returned UNKNOWN. The narrower search cut the number of
projected clauses by 94.8% but took longer in this comparison.
The [independent trace checker](../competition/check_horn_trace.cpp)
verified all 25,975 clauses by reverse unit propagation using only the
original suffix. Each check starts from the same input rules. A changed
clause and an incomplete trace were rejected. This verifies the individual
inferences and leaves the instance open. The two diagnostics are outside
the decision ledger and the benchmark is separate from the default solver.

The five [projection specs](../spec/horn_projection_spec.w) passed on both
engines. In a separate local check of 96 generated signed gate networks,
both modes agreed with exhaustive search on 87 SAT and 9 UNSAT cases.

To repeat the comparison, build from the checkout root and run with
`INPUT` set to the uncompressed DIMACS file. The conflict budget is
independent of the external wall limit.

```sh
bit=bits/tungsten-wassat
bin/tungsten -o /tmp/horn-search --release "$bit/benchmarks/horn_search.w"
c++ -std=c++17 -O3 "$bit/competition/check_horn_trace.cpp" -o /tmp/check-horn
for mode in full cone
do
  WASSAT_PROFILE=1 WASSAT_HORN_TRACE=1 /tmp/horn-search "$mode" 100000 "$INPUT" > "$mode.trace"
  /tmp/check-horn "$INPUT" "$mode.trace"
done
```

### Earlier propagation and gate probes on #20

The new `direct` mode starts CDCL with all 27,027 Horn clauses whose
three atoms occur in the circuit. The rule index still includes all
148,311 implications for completing or rejecting a model. A release
run at 100,000 conflicts took 23.233 seconds and reached no candidate.
The shorter elapsed time for this budget does not establish a faster
decision.

The `sweep` mode first [simulates the circuit](../benchmarks/horn_probe.w)
in batches of 64 lanes. Random sparse input equalities are closed under
the Horn rules. A gate that never fires in simulation becomes a proposed
assumption. The original formula goes into a separate incremental
Wassat solver. Only a failed assumption or a fact fixed at the root
after all assumptions were removed can exclude a gate. Both the probes
and the subsequent search consume the same conflict budget.

| Diagnostic | Candidates | Gates proved false | Independent check |
| --- | ---: | ---: | ---: |
| Five conflicts per probe, exploratory simulator | 65,819 | 28,598 | 167.182 s |
| Two conflicts per probe, native simulator | 70,162 | 25,852 | 65.344 s |

The two sets share 25,708 gates. Their union rules out 28,742 distinct
activations. Propagating those units fixes 28,759 variables including
the original unit and leaves 3,556,250 clauses. The union is a measurement
across experiments. Neither run supplied any learned units to the other.

The first check used `drat-trim` in forward mode. The second used the
[independent activation checker](../competition/check_horn_sweep.py)
and [check_extensions](../competition/check_extensions.cpp). Both
append one disjunction of the claimed gates to the original formula
and check a refutation of that stronger formula. This establishes that
every original model must set those gates false. It leaves the status
of the original formula undecided.

The native prototype used 106,427 probe conflicts and 443,573 search
conflicts in 342.021 wall seconds. A subsequent uninterrupted run
of `sweep 1000000000` on the original input reached the **5,000-second
timeout**. The watchdog recorded 5,000.043 seconds including shutdown.
After the same 106,427 probe conflicts, the last progress report showed
5,050,000 search conflicts, 33,687,792 decisions and 13,119,002,953
propagations. Neither run produced a verdict. These measurements are
separate from the decision ledger.

The timeout left the last 126 bytes of the gate list buffered. The
saved proof prefix matched the independently checked 25,852-gate
prefix byte for byte, and the partial list matched the start of that
run's list. The driver now publishes the prefix and flushes the list
before starting the main search. A forced interruption on a small
test preserved both files and passed replay. A 4,000-conflict run
of the updated driver on #20 independently confirmed 7,183 exclusions.
All nine focused specs passed on both engines. All four modes agreed
with exhaustive search on the same 96 generated networks.

The optional final argument to `sweep` requests a DRAT prefix for the
probes. To check the exclusions from a small bounded run, use a fresh
directory and the same `INPUT` as above. This checks the `c blocked`
line separately from the projected `c horn` clauses. A trace requires
at least one exclusion to check.

```sh
work=$(mktemp -d)
c++ -std=c++17 -O3 "$bit/competition/check_extensions.cpp" -o "$work/check"
WASSAT_PROFILE=1 /tmp/horn-search sweep 4000 "$INPUT" "$work/probes.drat" > "$work/run.log"
python3 "$bit/competition/check_horn_sweep.py" "$work/check" "$INPUT" "$work/run.log" "$work/probes.drat"
```

### Sharing gate inputs and retaining all the rules on #20

An exploratory pass grouped signals that agreed up to sign in 65,536
simulations. Wassat tested each direction of 14,951 proposed pairs under
assumptions, allowing four conflicts per query. It established 4,664
implications in 115.439 seconds. Of these, 1,621 pairs held in both
directions. To check them together, a fresh selector for each implication
forces its premise true and conclusion false. One clause requires at least
one selector. The independent checker verified the resulting refutation
in 40.505 seconds with 113,109 additions and zero RAT steps. Keeping
the equivalences as explicit definitions after substitution increased
the size of an already factored test formula by 2,785 clauses. The driver
does not use these claims.

The [gate rewrite](../benchmarks/horn_projection.w) now considers
adjacent input pairs in decreasing frequency. For each conjunction,
selecting a pair reserves its two positions. A new variable requires
six surviving uses. For example, if the pairs in `a b c d` occur six,
seven and eight times respectively, selecting `c d` first rules out
`b c`, leaving `a b` available in the same pass.

| Direct search at 100,000 conflicts | All clauses after sharing | Initial search clauses | Decisions | Wall seconds |
| --- | ---: | ---: | ---: | ---: |
| Earlier left-to-right pass | 1,352,878 | 1,231,594 | 1,083,037 | 35.669 |
| Frequency order | 1,073,113 | 951,829 | 950,107 | 32.134 |

Both runs returned UNKNOWN on a shared machine. The new `cone` run at
the same conflict limit took 22.879 seconds and rejected 75 candidates.
The trace checker verified all 383 projected clauses, with maximum
width seven. The earlier projection and probe measurements above used
the original sharing order.

The `whole` mode retains the entire suffix, enables inprocessing and
uses Wassat's alternating search. An optional output path requests a
complete DRAT proof. The proof introduces each pair in dependency order
with the fresh variable as pivot, then derives the changed gate clauses
by unit propagation. Ordinary search continues from that point.
Only UNSAT publishes a proof. SAT requires a model that satisfies every
original clause after dropping all fresh variables.

A 200,000-conflict proof run on #20 returned UNKNOWN in 75.488 seconds.
The independent checker replayed a snapshot of 656,995 additions against
the original formula, including 101,187 RAT steps. The snapshot ended
without an empty clause. This verifies the rewrite and the search steps
in the snapshot only.

The separate decision run on the original input reached the **5,000-second
timeout**. The watchdog recorded 5,000.015 seconds including shutdown.
The last completed simplification round reported 6,333,574 conflicts.
The first ten rounds reported 11,697 units and the last ten reported
292. These are counts from the search log. They do not represent
independently checked exclusions. The release SHA-256 was
`bfff0c0d8d86fe6db003eb763847e8fbe9ff72b5f7c93fd54e32a8393d0ae181`.
The command below requires an external 5,000-second watchdog.

```sh
WASSAT_PROFILE=1 WASSAT_KCHRONO=1 WASSAT_VIVIFY=0 WASSAT_WATCH_EXTRA=80 \
  WASSAT_LONG_SEARCH=1 /tmp/horn-search whole 1000000000 "$INPUT"
```

All 12 projection specs passed on both engines. All five modes agreed
with exhaustive enumeration on 96 generated networks. Each of the nine
UNSAT cases produced a verified proof in `whole` mode. To check proof
replay, model projection, budget exhaustion and output handling on a
small signed example, run the following after building the driver above.

```sh
python3 "$bit/spec/horn_search_test.py" /tmp/horn-search "$(command -v drat-trim)"
```

### Leaving later inputs unknown

In a diagnostic simulation, only primary inputs introduced by the end of
the first output group received values. A gate could become true or false
only when a defining clause forced it. This forced the final output true
in all 32,768 sampled cases, contradicting the negative output unit.
Keeping only the clauses used in those derivations and the full rule
suffix gave a formula with 681,008 clauses. Wassat found a model in
seven conflicts. It satisfied that subset but violated **89 clauses**
in the original input. The sample therefore missed required constraints.

A broader reduction kept clauses that could still propagate from the
early inputs, including 1,054 equality atoms and 39,129 rules after
closure. Sharing after the reduction gave 2,256,536 clauses and took
56.640 seconds for 100,000 conflicts. In a separate experiment, sharing
first and dropping clauses involving later inputs gave 933,254 clauses
and took 82.034 seconds for the same budget. Neither search reached a
decision. These reductions are separate from the benchmark driver.

### Probing shared prerequisites on #20

Adding missing clauses after each candidate did not close the previous
relaxation. Following the clauses that forced the opposite output took
5,448 iterations and added 41,855 rows before the 100,000-conflict limit.
Adding related binary clauses together took 1,114 iterations and added
1,085,775 rows at the same limit. Both searches returned UNKNOWN.

The [prefix mode](../benchmarks/horn_prefix.w) takes the lower median
variable number among the inputs of the gate driving the unit. It copies
the original clauses through the definition of that variable and shares
repeated input pairs in this smaller circuit. In the complete circuit it
looks for AND gates that require the same set of signed inputs from the
prefix. A simulation filters out sets that were true together. It never
justifies an exclusion.

For example, if two gates require `a & b & c` and `a & b & !d`, and
only `a` and `b` are in the prefix, one query tests both gates. An
inconsistent subset of those assumptions gives a clause on original
variables. Each gate implies every assumption by an original binary
clause. Wassat can therefore exclude both gates. A model of the prefix
leaves both gates open. The final search uses the exclusions and the
clauses learned from failed assumptions. Fresh variable numbers are local
to each solver.

| Last definition in prefix | Queries | Probe conflicts | Verified exclusions | New beyond previous 28,742 |
| --- | ---: | ---: | ---: | ---: |
| First input (36,435) | 12,962 | 26,081 | 27,083 | 2,795 |
| Lower median (75,141) | 29,092 | 95,434 | 33,275 | 7,660 |

The first experiment allowed 2,500 conflicts per repeated set and 100
per singleton. It returned UNKNOWN after 85.248 seconds including the
remaining 233,919 search conflicts. The median experiment allowed 500
and 15 respectively. Its probe phase took 103.714 seconds including
setup. Checking took 8.105 and 41.414 seconds respectively. The union of
the two sets with the two earlier sweeps has 36,641 gates. None of the
runs takes a saved gate list as input. A third experiment using the last
input exhausted its 180-second probe allowance and contributed no claims.

The timed release used the lower median and the search settings below.
It ran 29,092 queries, spent 93,430 conflicts and found 1,816 distinct
clauses from failed assumptions. Independent replay verified **33,329
exclusions** in 37.911 seconds. Of those, 7,714 were absent from the
earlier 28,742. Counting each gate once across the two earlier sweeps,
the two experiments above and the timed release gives 36,725.

Low disk space stopped the first attempt after 1,988.773 seconds. A fresh
run reproduced the list and proof byte for byte. It **timed out** at the
5,000-second limit, with 5,000.184 seconds recorded through shutdown.
The wall time includes two disk pauses totaling 6.054 seconds. The last
report showed 7,950,000 search conflicts, 47,503,642 decisions and
21,786,611,217 propagations after probing. Neither attempt decided #20.
The release SHA-256 was
`d257dac00013b4471724780b11b2d86765043fde2fb1c5439778fcb665e208fc`.

The optional output is a proof of the exclusions. The checker adds a
single clause requiring one of the excluded gates to be true and checks
the resulting refutation against the original input. The `--sharing`
option allows checked RAT steps on fresh variables. An UNSAT verdict for
this additional clause does not decide the original problem.

Run the following from the checkout root after building the driver above.
Use an external 5,000-second watchdog around the driver invocation.

```sh
work=$(mktemp -d)
c++ -std=c++17 -O3 "$bit/competition/check_extensions.cpp" -o "$work/check"
WASSAT_PROFILE=1 WASSAT_KCHRONO=1 WASSAT_VIVIFY=0 WASSAT_WATCH_EXTRA=80 \
  WASSAT_LONG_SEARCH=1 /tmp/horn-search prefix 1000000000 "$INPUT" \
  "$work/probes.drat" > "$work/run.log"
python3 "$bit/competition/check_horn_sweep.py" --sharing \
  "$work/check" "$INPUT" "$work/run.log" "$work/probes.drat"
```

All 14 focused specs passed on both engines. All six modes agreed with
exhaustive enumeration on 96 generated networks. The CLI test also
checks a satisfiable example in which the additional clause permits a
refutation only after two gates are excluded.

### Splitting the liveness circuit by instruction count

The last circuit compares the implementation with 14 reference states.
Each comparison checks the program counter, registers and data memory.
A single agreement on all three rules out a counterexample. The solver
now has a way to predict which comparison to try first.

The [counter](../benchmarks/horn_rank.w) follows a chain of seven buffer
updates through their multiplexers. It identifies stall, single issue,
double issue, prediction and redirect signals by their gate definitions.
There are two possible instruction slots per update. Three clear cycles
are required for the leading instruction. A trailing instruction needs
a fourth and a stall can defer it another cycle. On single issue the
only instruction takes the trailing path. The count is the sum of the
surviving slots. In 1,048,576 additional simulated assignments the count
was positive and selected a matching reference state every time.

Simulation suggests a partition. The proof uses only fresh definitions
and checked SAT inferences. Inserting the slots into a sorting network
produces threshold literals. The first false threshold determines a
case, with a final case for all thresholds true. This covers every
assignment even if the predictor is inaccurate. The `rank` mode of
[horn_search](../benchmarks/horn_search.w) tries these cases on the
entire formula. A 45,000-conflict trial took 53.572 seconds, excluded
zero, and returned UNKNOWN.

The [query generator](../benchmarks/horn_rank_query.w) emits the full
formula plus 708 clauses defining 229 fresh variables and a condition
on the count. For an upper bound it can instead omit the definitions
between the selected comparison and the final gate. An UNSAT proof
for this relaxation can be replayed with all original clauses restored.
For the bound of one, Wassat solved the reduced question in 17.151
seconds. Independent replay on the full question took 83.725 seconds
and checked 273,164 additions including 17,902 RAT steps.

For an exact count the [local solver](../benchmarks/horn_rank_probe.w)
finds chains of selectors with overlapping data inputs. It tries to
establish address and instruction matches before testing the three
state comparisons. Probes about individual slot positions can fail or
time out. The final three queries use only the count and a negated
state check. Every failed assumption yields a clause in the proof.
The negative output unit forbids the three checks from holding together.
The [proof driver](../benchmarks/horn_rank_proof.w) publishes only a
complete conditional proof.

The first count-two run found 28 possible pairs of slots, tried 160
auxiliary queries and proved all three final checks. This took 116.201
seconds and 402,057 conflicts. Independent replay took 373.580 seconds
and accepted 499,171 additions including 19,775 RAT steps. The generated
query and the proof additions were byte-identical to those used for the
independent check. A trial at count three with a smaller allowance of
1,000 conflicts per query proved 237 of 420 queries in 50.645 seconds
and left the case open.

When at most two slots are absent, the original count search assumes
the count units at the root. It describes a path by the missing slots and tries to
prove agreement of earlier address comparisons in instruction order.
It reuses a proved unit immediately. The final checks still have to
succeed without the path assumptions. At count fourteen the solver
generated a proof in 6.707 seconds with 26,227 conflicts. Full replay
took 33.860 seconds and verified 621,597 additions, including 101,187
RAT steps. Direct compact search on the same restricted input took
56.284 seconds and 383,792 conflicts.

At count thirteen all 1,270 queries succeeded. Generating the proof
took 64.537 seconds and 273,862 conflicts. Replay with the original
clauses took 621.477 seconds and verified 790,075 additions, including
89,133 RAT steps.

At count twelve, a 920-second diagnostic run with 90,000 conflicts
per query timed out. The last report showed 1,566 successes in 1,568
queries out of 4,685 scheduled and 1,157,023 conflicts. This run did
not finish a proof. A separate experiment tried to rule out eight
redirect signals first. It used 471,256 conflicts on those probes and
the first 320 path checks, leaving two path checks open. The existing
order proved all 320 in 293,050 conflicts, so the driver keeps that order.

### Proving individual slot patterns

The [path search](../benchmarks/horn_rank_paths.w) starts a private
solver for each pattern of surviving slots. It fixes those slots at the
root so propagation can simplify the circuit before the first query.
When a reference instruction decodes as a conditional branch, the solver
tries matching its operands first. A failed probe supplies a checked
clause. An inconclusive probe supplies no assumption for later checks.

For each pattern, Wassat defines a fresh variable equivalent to the
conjunction of its slot choices. It prefixes each local proof addition
with the negation of that variable. The local empty clause becomes a
unit excluding this pattern. Finally, Wassat proves a contradiction from
the counter, the exact thresholds and the excluded patterns. This last
step checks coverage even if the enumerator omitted a feasible pattern.
The proof is ordinary ASCII DRAT. Two comments let the
[forward checker](../competition/check_extensions.cpp) cache the common
assumption while checking each block by unit propagation. It discards
local clauses and restores the root before checking coverage.

The path solver now tries a leading instruction at the next opportunity
to issue and a trailing instruction at the following one. A stall can
postpone either opportunity. When a single slot survives the solver
tries both the leading and trailing roles, retaining the issue and
stall conditions in each operand query. These are search hints derived
from gates, with no additional premises in the proof.

The optional `terms` mode tries to establish individual register matches
before proving an entire operand or state comparison. It finds two-input
conjunctions in a disjunction and probes the comparison under the first
input of each conjunction. It still checks the comparison without these
extra conditions. With 100,000 conflicts per probe, the most expensive
count-eleven pattern by conflict count fell from 162,355 to 123,509
conflicts (48.701 to 39.816 seconds inside the path). The first
count-three pattern fell from 124,331 to 87,989 conflicts (18.865 to
13.677 seconds). These are diagnostic runs on individual patterns.

The optional `basis` mode runs the same search as `terms`. It repeats
the compact circuit, the forbidden comparison and the threshold units
as proof additions. The checker verifies these against the full query
and preceding additions. At the start of the guarded blocks it can
then propagate using only the verified additions since the basis
marker. Any missing premise can make a RUP check fail. The checker
still requires a fresh pivot for any subsequent RAT extension.

The `selectors` mode adds probes to `basis`. A register value can come
from a chain of multiplexers. Each one selects a new write or falls
through to an older value. After trying the two-input products, Wassat
follows the older-value inputs and tries each distinct write control
once, in descending variable order. Each probe retains the original
timing and opcode assumptions. Wassat still has to prove the comparison
without assuming which write was selected.

The `fanout` mode uses the same queries as `selectors`. It counts how
often each signal occurs as an input in the binary gate clauses. For
signals with at least ten uses it tries both polarities at the root
of each pattern. If propagation finds a contradiction, Wassat records
the opposite unit in the guarded proof before using it.

Wassat then shortens the clauses using the root assignments. Starting
with the negations of the query literals, it walks back through the
gate definitions to find which directions can contribute to a conflict.
It keeps the trailing implications and any unresolved clauses with an
assigned output. Dropping a needed clause can leave a query open. All
required checks still have to pass. The solver probes the same signals
again before the final state comparisons, retaining the learned clauses.

The `writes` mode adds probes for the data being written. It finds a
branch and a memory comparison that share a function and first operand.
The last term of the data selector must also use that function and the
branch's second operand. The solver tries to match the previous memory
state, the second operand and the remaining argument before testing the
write data.

The last term rules out earlier choices on both sides. Each choice can
be an AND of three inputs. When an earlier term contains both triples,
Wassat tries proving that the two choices imply each other. These probes
use the arrival cycle and lane conditions. They can help even when the
instruction is not a branch. A missing match skips the extra probes.
Only a refutation can supply a new fact, and the final state checks
still have to succeed without the extra conditions.

The `components` mode also compares the individual inputs of the paired
ANDs in both directions. It does this when the last three surviving
instructions occupy the leading slots of three consecutive cycles.
Each could have used either lane. In pilot runs, the extra queries
reduced conflicts on nine patterns with this feature and increased
them on two patterns with alternating single and double survivors.
The other patterns use the `writes` probes unchanged.

The table gives the selected, independently replayed run for each exact
count. Generation includes writing the proof. The upper bound of one,
measured above, completes the partition.

| Count | Mode | Patterns | Local conflicts | Generation (s) | Replay (s) | Additions | RAT steps |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | `selectors` | 28 | 356,395 | 42.703 | 42.767 | 705,833 | 20,195 |
| 3 | `components` | 77 | 1,038,136 | 76.416 | 116.013 | 1,435,808 | 23,214 |
| 4 | `components` | 161 | 2,456,114 | 181.497 | 301.055 | 2,925,075 | 27,805 |
| 5 | `components` | 266 | 4,671,648 | 633.453 | 660.078 | 5,252,129 | 32,150 |
| 6 | `components` | 357 | 7,325,891 | 1,092.754 | 1,263.526 | 8,044,528 | 38,649 |
| 7 | `components` | 393 | 9,671,162 | 1,977.411 | 1,897.138 | 10,521,134 | 43,740 |
| 8 | `components` | 357 | 9,885,821 | 1,758.878 | 1,978.594 | 10,811,947 | 49,536 |
| 9 | `components` | 266 | 7,207,406 | 1,923.688 | 1,591.088 | 8,135,418 | 55,317 |
| 10 | `components` | 161 | 3,770,288 | 459.424 | 755.159 | 4,662,019 | 61,473 |
| 11 | `components` | 77 | 1,289,876 | 171.575 | 288.884 | 2,160,363 | 69,426 |
| 12 | `selectors` | 28 | 323,919 | 76.492 | 60.590 | 1,194,984 | 78,540 |
| 13 | `selectors` | 7 | 29,956 | 15.154 | 28.443 | 992,420 | 89,238 |
| 14 | `selectors` | 1 | 3,251 | 3.414 | 28.720 | 1,077,611 | 101,202 |

The forward checker started each replay from all 4,313,014 original
clauses plus the counter and threshold conditions. For streamed runs
the checker read completed blocks during generation and the digest of
its input matched the published proof. A separate audit evaluated the
counter on all 16,384 assignments to the fourteen slots and checked
the exact threshold conditions.

Before the stall probes, count twelve took 206.703 seconds and 982,162
conflicts. Replay took 381.134 seconds for 1,431,693 additions, including
78,540 RAT steps. With the stall probes, `paths` took 128.791 seconds and
617,328 conflicts. Replay took 210.478 seconds for 1,067,621 additions.
Two optional drat-trim runs on the `paths` proof stopped at
memory limits, once with the comments and once with them removed.
Neither produced a verdict. The table uses the completed forward check.

To isolate the effect of the extra probes, the same release ran all 28
count-twelve patterns twice with a budget of 250,000 conflicts per probe.
With `basis`, generation took 84.051 seconds and 353,365 conflicts.
With `selectors`, it took 76.492 seconds and 323,919 conflicts. The
extra probes reduced the conflict count on 23 of the 28 patterns.
The checker accepted both proofs, taking 67.478 and 60.590 seconds
respectively. The two runs used the same input and count condition.

A separate trial removed the branch opcode conditions from the second
operand probe. For a trailing instruction it instead ruled out double
issue at the next opportunity during that probe. Both resulting proofs
verified. Generation fell from 76.492 to 74.105 seconds at count twelve
and rose from 42.703 to 43.636 at count two. The driver retains the
opcode conditions for both operands.

For count three, `fanout` reduced generation from 210.696 to 163.401
seconds. The solver used 1,476,761 conflicts compared with 1,468,933
for `selectors`. Independent replay took 199.825 seconds compared
with 233.270. The final release reproduced the proof byte for byte
in 171.739 seconds.

At count four, generation took 708.637 seconds with `terms`, 672.284
with `selectors` and 568.359 with `fanout`. All three proofs passed
replay. Compared with `selectors`, `fanout` used fewer conflicts on
114 of 161 patterns, with only a small change in total conflicts
from 3,963,274 to 3,948,107.

At count ten, `fanout` reduced generation from 1,486.420 seconds with
`terms` to 1,179.875. It used fewer conflicts on 119 of 161 patterns.
These timings span different builds. Low disk space interrupted the
first replays of the count-four and count-ten `fanout` proofs. Both
replays succeeded on a fresh start from the same proof bytes.

At counts five and six, `writes` reduced conflicts on 263 of 266 and
349 of 357 patterns respectively. The previous checked times were
1,585.715 seconds with `terms` for five and 2,963.073 seconds with
`basis` for six. A separate `fanout` trial for count five took 1,903.336
seconds. Its replay was stopped because the previous proof was faster.
High system load affected that trial and the `writes` run for count six.
The latter used 1,347.639 CPU seconds. The table uses elapsed time
throughout. Low disk space stopped the first two `writes` replays.
The checker restarted from the beginning on each compressed proof.
The digest of each decompressed stream matched the original proof.

Count seven took 4,524.364 seconds with `basis`. Low disk space
interrupted the `components` run after 284 complete patterns. Each
pattern has a separate solver and guard, so the recovery run skipped
the completed patterns and restarted at pattern 285. The two proof
headers matched byte for byte. The combined proof contains one header,
all 393 guarded blocks in order and a single coverage proof. Its
generation time includes the interruption, restart and compression.
The independent checker restarted from the original count query and
verified the combined stream. Its digest matched the saved proof.
Compared with `basis`, the solver reduced conflicts on 380 of 393
patterns. In the 26 patterns that triggered component probes, conflicts
fell from 6,099,814 to 1,835,249. This comparison includes all the
changes since `basis`.

On the most expensive count-seven pattern in the original run,
`basis` used 769,955 conflicts, `fanout` used 740,838, `writes` used
235,967 and the `components` pilot used 167,213. The most expensive
count-eight pattern in the original run went from 825,084 conflicts
to 171,342.

For count eight, `components` reduced conflicts on 340 of 357 patterns.
The previous `basis` run took 4,684.905 seconds. To limit disk usage,
a release driver called the same `horn_rank_paths` function and sent
its proof through a private pipe. The 1,758.878 seconds include gzip
compression. The independent checker read the proof during generation.
Its input digest matched both the generator's stream and a fresh
decompression of the archived file.

At count nine, the first `components` attempt stopped at the disk
limit with 190 complete blocks. A fresh run reproduced the conflict
counts for those patterns. The disk guard interrupted that run after
154 complete blocks and again after another 23. The solver restarted
at patterns 155 and 178. The proof headers matched byte for byte. The
recorded time includes both stops, the restarts and compression. The
checker verified all 266 blocks and coverage from the original count
query. The stream digest matched a fresh decompression of the archive.
Compared with `basis`, conflicts fell on 244 of 266 patterns.

The same release driver started `components` on counts three through
six, ten and eleven. For each completed replay, the last three columns
show how many patterns took fewer, the same or more conflicts than
the previous run. Machine load and interruptions also affect elapsed time.

| Count | Previous mode | Previous seconds | Fewer conflicts | Same | More |
| ---: | --- | ---: | ---: | ---: | ---: |
| 3 | `fanout` | 163.401 | 42 | 32 | 3 |
| 4 | `fanout` | 568.359 | 83 | 73 | 5 |
| 5 | `writes` | 684.071 | 13 | 252 | 1 |
| 6 | `writes` | 1,848.309 | 21 | 336 | 0 |
| 10 | `fanout` | 1,179.875 | 143 | 4 | 14 |
| 11 | `selectors` | 423.097 | 58 | 0 | 19 |

At count five, a disk interruption left 254 complete blocks. Wassat
regenerated the last twelve. The recovery script checked the headers
byte for byte before joining the blocks. Generation took 633.453 seconds
including the interruption, restart and compression. A fresh replay
from the original count query verified all 5,252,129 additions. The
SHA-256 digest of the replay stream matched the decompressed archive.

At count six, elapsed time fell by 755.556 seconds. CPU time
fell by 254.811 seconds, from 1,347.639 to 1,092.828. The difference
in system load accounts for much of the elapsed time improvement.
The solver used 449,591 fewer conflicts.

For the counts below, a driver built with
`--release --fast --clang --lto` ran `horn_rank_paths` in `components`
mode from the original DIMACS. The measured time includes parsing,
search, coverage and writing the complete proof to a pipe. The reader
computed SHA-256 as it drained the pipe. Each digest matched the
previously verified proof, and the conflict counts matched on every
pattern. The case ledger retains the original independent replay times.
Machine load and compression also differed between runs.

| Count | Previous generation (s) | Clang generation (s) |
| ---: | ---: | ---: |
| 3 | 104.401 | 76.416 |
| 4 | 281.874 | 181.497 |
| 10 | 756.819 | 459.424 |
| 11 | 291.204 | 171.575 |

The fourteen generation times sum to **8,430.011 seconds**,
down from 9,026.016. This exceeds the 5,000-second allowance before
query construction or proof assembly. Independent replay is measured
separately.

Pruning gates outside the queried polarities reduced one count-ten
pattern from 47.142 to 40.571 seconds. On a count-six pattern it raised
the time from 77.212 to 81.737 seconds. Grouping two count-ten patterns
with a shared five-cycle suffix left the program-counter check open
after 30,000 conflicts on that probe. The driver keeps the pattern searches
separate. The `fanout`, `writes` and `components` modes prune the compact
circuit for each pattern.

Another experiment split the program-counter match by the reference
inputs of each longer product. On three patterns at counts five, six
and ten the paired times fell from 102.319 to 100.608 seconds, 96.308
to 89.535 seconds and 55.566 to 54.586 seconds. The experiment used
a lower conflict allowance for individual terms. It is outside the
reported proof runs.

A separate search tried to exclude counts six through ten together.
It kept 2,193,849 original clauses, the full counter and both bounds.
The 1,350-second watchdog stopped it without a decision. The last
inprocessing report recorded 2,983,518 conflicts.

**The original formula is UNSAT.** Any satisfying assignment would
extend through the same acyclic counter definitions in every query.
The first condition covers zero and one. The other thirteen cover each
exact count from two through fourteen. The coverage audit found no gap,
and the independent checker accepted every conditional refutation.

The [case ledger](sc2024-liveness.csv) records the SHA-256 digests of
the full queries and uncompressed addition-only proof streams, plus
generation and replay times. The individual replays checked 58,192,433
additions in total, including 708,387 RAT steps. Their times sum to
9,095.782 seconds. Some checks overlapped with proof generation.
The source DIMACS digest is
`2bd42992b9096bb83b0051559968f8c7b4a1eeb33e6b0fb62637c0e9653a58c4`.
The `--open` command checks the cases and proof counts and reports both
totals separately from the whole-input decision. Counts six through ten
took 7,212.155 seconds to generate.

Build the three release drivers from the checkout root. Set `INPUT` to
the uncompressed original. Run the commands with a separate watchdog
for elapsed time. The solver budgets are conflict counts. For the exact
query the budget applies separately to each probe.

```sh
set -eu
bit=bits/tungsten-wassat
work=$(mktemp -d)
for tool in horn_search horn_rank_query horn_rank_proof
do
  bin/tungsten -o "$work/$tool" --release --fast --clang --lto "$bit/benchmarks/$tool.w"
done
c++ -std=c++17 -O3 -pthread "$bit/competition/check_extensions.cpp" -o "$work/check"
export WASSAT_PROFILE=1 WASSAT_LONG_SEARCH=1
"$work/horn_rank_query" slice 1 "$INPUT" > "$work/slice.cnf"
"$work/horn_rank_query" full 1 "$INPUT" > "$work/one.cnf"
WASSAT_KCHRONO=1 WASSAT_VIVIFY=0 WASSAT_WATCH_EXTRA=80 \
  "$work/horn_search" whole 450000 "$work/slice.cnf" "$work/one.raw" || test "$?" -eq 20
LC_ALL=C grep -v '^d ' "$work/one.raw" > "$work/one.drat"
for name in 2 3 4 5 6 7 8 9 10 11 12 13 14
do
  case "$name" in
    2|12|13|14) mode=selectors budget=250000 ;;
    3|4|5|6|7|8|9|10|11) mode=components budget=500000 ;;
  esac
  "$work/horn_rank_query" exact "$name" "$INPUT" > "$work/$name.cnf"
  "$work/horn_rank_proof" "$mode" "$name" "$budget" "$INPUT" "$work/$name.drat"
done
python3 "$bit/competition/check_horn_counts.py" "$INPUT" 14 --verify-with "$work/check" \
  --upper 1 "$work/one.cnf" --exact 2 "$work/2.cnf" --exact 3 "$work/3.cnf" \
  --exact 4 "$work/4.cnf" --exact 5 "$work/5.cnf" --exact 6 "$work/6.cnf" \
  --exact 7 "$work/7.cnf" --exact 8 "$work/8.cnf" \
  --exact 9 "$work/9.cnf" --exact 10 "$work/10.cnf" --exact 11 "$work/11.cnf" \
  --exact 12 "$work/12.cnf" --exact 13 "$work/13.cnf" --exact 14 "$work/14.cnf"
```

The [query audit](../competition/check_horn_counts.py) checks the
canonical DIMACS clause stream byte for byte, requires the same acyclic
counter definitions in every query and checks both halves of each
sorting comparator. It rejects any extra condition beyond the requested
threshold units. Without `--verify-with`, it reports uncovered counts
and skips proof replay. With the option it requires complete coverage
and replays each addition-only `.drat` file against its paired `.cnf`
before reporting a verdict on the original.

Run `python3 "$bit/competition/check_horn_counts_test.py"` to test the
coverage audit and the combined verdict, including a satisfiable input
with one refutable case. Run
`python3 "$bit/spec/horn_search_test.py" "$work/horn_search" DRAT_TRIM
--rank-tools "$work/horn_rank_query" "$work/horn_rank_proof"` with the
path to drat-trim. This includes a satisfiable formula with a refutable
two-instruction case and checks all eight proof modes. All 37 focused specs
passed on both engines. Run `python3 "$bit/competition/check_extensions_test.py"`
to test the forward checker, including the transition from guarded
proofs to coverage.

A separate local check compared the rank search with exhaustive
enumeration on 40 generated two-cycle circuits. All 37 SAT and three
UNSAT answers agreed. Of the 160 exact-count queries, the driver
produced 131 proofs in each of the seven path modes. Both drat-trim and
the forward checker accepted all 131 in each mode. The other 29 queries
returned open.

## One proof for the original liveness circuit

The `slots` mode of [horn_search](../benchmarks/horn_search.w) works
directly on the original DIMACS. It defines the two surviving slots of
each cycle and shares gates across all the comparisons. Each cycle has
three possibilities. Neither slot survives, only the first survives,
or both survive. Seven cycles give 2,187 patterns. For each pattern
Wassat tries the comparison for its number of survivors, using the
first comparison for zero survivors too. It must prove every required
check. An inconclusive check leaves the input open.

The [path search](../benchmarks/horn_rank_paths.w) keeps the common
variable numbers when dropping unused gates from each local formula.
It guards every local proof step with the pattern's conjunction. Once
all the patterns are excluded, Wassat rules out shorter prefixes by
unit propagation, ending at the empty prefix. This last check uses
only the slot definitions and the proved exclusions. It catches gaps
in the enumeration without assuming any count.

Using the release drivers above, run the solver under a separate
5,000-second wall clock limit including parsing and proof assembly.
The argument `500000` limits conflicts per probe. Replay is separate.

```sh
WASSAT_LONG_SEARCH=1 WASSAT_PROFILE=1 \
  "$work/horn_search" slots 500000 "$INPUT" "$work/slots.drat" || test "$?" -eq 20
"$work/check" "$INPUT" "$work/slots.drat"
```

On a synthetic seven-cycle circuit, the forward checker and drat-trim
both accepted the original-input proof with 44,978 additions, including
33,029 RAT steps, and no deletions. A satisfiable control whose only
counterexamples have zero survivors stayed open and produced no proof.
The 40 generated two-cycle circuits above also stayed open in this
mode. Their comparisons need not correspond to the survivor counts.

On #20 two short trials reached the two-survivor patterns. The saved
prefix from the second trial covers the zero-survivor case and all seven
one-survivor cases. Against the original formula the forward checker
accepted all 1,168,929 additions in that prefix and rejected a premature
empty clause appended as a negative control.

The original circuit's guard definitions cover all 2,187 patterns.
In a separate test the checker received all their exclusions as premises
to isolate the final coverage step. It accepted the 5,466 additions from
the seven-cycle control after renaming its slots. It rejected the same
derivation with the zero-survivor exclusion withheld. These tests
supply no timing credit. The fourteen checked cases remain the evidence
for #20.

For a decision without writing DRAT, omit the output path. Wassat's
default search settings differ between the two modes. On the first
nine patterns this command reproduced the proof run's conflict counts.

```sh
WASSAT_LONG_SEARCH=1 WASSAT_PROFILE=1 WASSAT_KSEARCH=1 WASSAT_KCHRONO=1 \
  WASSAT_SHRINK=1 WASSAT_OTFS=0 \
  "$work/horn_search" slots 500000 "$INPUT" || test "$?" -eq 20
```

### Sharing work across the final cycle

Use `grouped` in place of `slots` in either command above to search
all three endings of a pattern in one solver. On the seven-cycle
circuit this gives 729 groups. The first six cycles fix the root
assignments. The remaining two slots, `a` and `b`, give three cases.

| Condition | Additional survivors to try |
| --- | ---: |
| `-a` | 0 |
| `a -b` | 1 |
| `a b` | 2 |

The first case checks both values of `b`. Only the initial probes
common to all three searches run without an ending condition. Later
probes and every required check use the corresponding condition. The
solver keeps learned clauses across all three cases. After proving the
checks, it emits the clauses `a`, `-a b` and `-a -b` under the group's
guard. Propagation then excludes the group.

On the seven-cycle control both checkers accepted all 729 groups in
one proof with 18,532 additions, 9,701 RAT steps and no deletions.
Separate satisfiable controls require zero, one or two survivors in
the final cycle. Each left the search open with no proof.

On #20 a release driver compared the same nine patterns with and
without sharing. Each digit in the first column counts the survivors
in one cycle, in issue order. Each row includes all three endings.
Times include local gate selection, solver setup and search. They
exclude parsing, building the shared circuit and writing proofs.

| First six cycles | Separate (s) | Grouped (s) | Separate conflicts | Grouped conflicts |
| --- | ---: | ---: | ---: | ---: |
| `020121` | 3.848 | 3.279 | 54,142 | 37,407 |
| `201011` | 5.842 | 5.302 | 73,197 | 57,508 |
| `000111` | 8.002 | 4.031 | 110,996 | 47,741 |
| Total | 17.692 | 12.612 | 238,335 | 142,656 |

A separate 15-second trial of `grouped` with proof output completed
the first two groups on #20. The forward checker accepted the first
1,195,623 additions against the original DIMACS. It rejected an empty
clause appended immediately after those two groups.

### Reusing the simplified circuit

Each query resets the solver and propagates its fixed literals again.
After [simplification](../benchmarks/horn_rank_fanout.w), fixed variables
no longer occur in the local clauses. The grouped search now keeps a
unit only if a probe or required comparison mentions that variable,
in either polarity. The initial propagation and proof of the fixed
literals are unchanged.

A second release comparison on #20 measured the same three groups
with and without this filter. Both searches closed all 27 required
checks. The times again exclude parsing, shared setup and proof output.

| First six cycles | Fixed variables | Retained | All units (s) | Filtered (s) |
| --- | ---: | ---: | ---: | ---: |
| `020121` | 45,397 | 107 | 3.256 | 3.049 |
| `201011` | 35,128 | 87 | 5.264 | 4.877 |
| `000111` | 17,523 | 67 | 4.016 | 3.633 |
| Total | 98,048 | 261 | 12.536 | 11.559 |

Both checkers accepted the seven-cycle control proof again, with
identical bytes. These samples cover three of 729 groups and give
no decision on the full input.

### Choosing write probes for a group

The last cycle can complete or interrupt a sequence of three cycles
with one surviving instruction each. Previously, each ending chose
whether to compare individual inputs of the write selectors. Even for
earlier writes, this could put the probes in different orders and end
the shared search early. The grouped search now tries these comparisons
for all three endings if any one of them has such a sequence. It still
shares only identical initial probes and requires every state check
under its own condition.

This changes probe selection for 94 of 729 groups on #20. The table
compares five affected groups in a release driver, using the timing
boundaries above. Both versions closed all 45 required checks.

| First six cycles | Per ending (s) | Per group (s) | Conflicts per ending, summed | Conflicts per group |
| --- | ---: | ---: | ---: | ---: |
| `201011` | 4.647 | 4.131 | 52,548 | 46,995 |
| `000111` | 3.506 | 3.287 | 43,939 | 41,651 |
| `001110` | 1.672 | 1.588 | 20,099 | 19,234 |
| `202011` | 1.793 | 1.801 | 26,824 | 27,653 |
| `020111` | 4.007 | 3.928 | 50,475 | 50,253 |
| Total | 15.625 | 14.735 | 193,885 | 185,786 |

The five groups took 5.7% less time overall. One was slightly slower.
A separate experiment shared additional probes between the two
endings with a surviving first slot. It cut 670 probes on three groups
but increased time from 7.319 to 7.333 seconds, so the driver still
uses the common prefix of all three endings.

### Timed decision on the original input

One release run of Wassat's `horn_search` benchmark driver returned
`s UNSATISFIABLE` with exit code 20 in **4,303.863 seconds**, including
parsing, circuit construction, search and output. That left 696.137
seconds of the 5,000-second wall limit. The driver read the original
uncompressed DIMACS and received no case results or proof files.

The trace covers all 729 groups and their 2,187 endings. Propagation
found a root contradiction in 136 groups. The search recorded 30,785,270
conflicts across the run. To reproduce the decision, use the release
driver built above and a 5,000-second external wall limit.

```sh
WASSAT_LONG_SEARCH=1 WASSAT_PROFILE=1 WASSAT_KSEARCH=1 WASSAT_KCHRONO=1 \
  WASSAT_SHRINK=1 WASSAT_OTFS=0 \
  "$work/horn_search" grouped 500000 "$INPUT" || test "$?" -eq 20
```

The timed run omitted proof output. The independent check uses the
14 earlier count cases, which took 8,430.011 seconds to generate and
9,095.782 seconds to replay. A separate audit matched every query to
the original clauses, checked coverage of counts zero through fourteen,
and matched all proof digests and replay receipts. Generating a fresh
proof within 5,000 seconds remains open.

## Reproduction

The [retry ledger](sc2024-retry.json) records the release binary, original
input digest, settings, cutoff and measured wall time for each run.
All runs used a shared machine. Decompression and independent replay
are separate from solver time.

Run these commands from the bit directory, substituting local paths for
the solver, uncompressed inputs, checker and proof file.

```sh
WASSAT_LONG_SEARCH=1 WASSAT_PROFILE=1 WASSAT_FLOAT_WITNESS=1 \
  wassat FLOAT.cnf --sequential --fast > witness.txt
c++ -O3 -std=c++17 competition/check_guarded_float.cpp -lz3 -o check_guarded_float
./check_guarded_float FLOAT.cnf witness.txt

WASSAT_LONG_SEARCH=1 WASSAT_PROFILE=1 wassat SCHUR.cnf --sequential --fast
c++ -std=c++17 -O3 -march=native -pthread competition/check_schur.cpp -o check_schur
./check_schur SCHUR.cnf 2

WASSAT_DRAT_ARM=heavy WASSAT_KSEARCH=1 WASSAT_PROFILE=1 WASSAT_VIVIFY=0 \
  WASSAT_PRE_TICKS=1400000000 WASSAT_PRE_HEAVY_TICKS=2000000000 \
  wassat SOKOBAN.cnf --sequential --drat PROOF
drat-trim SOKOBAN.cnf PROOF -b

WASSAT_DRAT_ARM=heavy WASSAT_KSEARCH=1 WASSAT_PROFILE=1 \
  wassat HARDWARE.cnf --sequential --drat HARDWARE_PROOF
drat-trim HARDWARE.cnf HARDWARE_PROOF -b

python3 benchmarks/sc2024_retry.py --open
python3 benchmarks/sc2024_retry.py --archives DIR
python3 benchmarks/sc2024_retry_test.py
```

The four Schur examples passed on the compiled and interpreted engines.
The preprocessing specs passed on both engines. On the release used for the Schur run,
the direct DRAT suite verified 56 proofs and 56 open controls, including
a multi-chunk proof that matched the in-memory output byte for byte.

The archive check compares the saved settings, solver outputs and evidence
digests with the ledger. For #20 it also checks the sequence of groups,
conflict totals and all 14 query, proof and replay records. Repeat the
independent checks above to verify the underlying UNSAT arguments.
The local archives remain outside Git.
