# Tungsten Wassat

Wassat is a native CDCL SAT solver written in Tungsten. It can return fast
trusted answers or emit independently checkable WRAT, LRAT, and DRAT
refutations. [`tungsten-wrat`](../tungsten-wrat) deliberately has its own
DIMACS parser and proof checker, so it does not share Wassat's trust boundary.

Wassat selects its search policy automatically from the parsed formula.
The environment variables below support controlled experiments.

Wassat generated [verified DRAT proofs](docs/sc2026-wassat-drat.md)
for all ten SC2026 inputs that previously used CaDiCaL. The last five
took 21 to 386 seconds each on one release build. These opt-in modes
emit ASCII DRAT for the original DIMACS input and return `UNKNOWN` if
recognition or search fails.

```sh
wassat certify circuit.cnf --byte-drat circuit.drat
drat-trim circuit.cnf circuit.drat -U -f -u
wassat certify shifts.cnf --roster-drat shifts.drat
wassat certify puzzle.cnf --naked-drat puzzle.drat
wassat certify square.cnf --latin-drat square.drat
wassat certify graph.cnf --regular-drat graph.drat
wassat certify miter.cnf --adder-drat miter.drat
c++ -O3 -std=c++17 -pthread competition/check_extensions.cpp -o check_extensions
./check_extensions shifts.cnf shifts.drat
```

The byte mode proves candidate bit equalities by propagation and bounded
case splits. It reuses local parity proofs only across identical clause
templates, translating each literal back to the original wire. The roster
mode introduces fresh weighted counters, proves adjacent exchanges of
terms, and bounds each prefix by its remaining budget and last two days.
The Sudoku mode proves progress constraints for naked singles, the Latin
mode derives permutation constraints from selector trees, and the graph
mode counts common neighbors using the input's degree counters.
`check_extensions` replays addition-only DRAT with reverse unit
propagation and RAT on the newest fresh variable. It has no rules
specific to any of these problems. Proof files can be much larger than
the structural certificates.

The native gate-miter sweep runs automatically in unrestricted `--fast` and
standalone `--drat FILE` solves. It recognizes grouped gate definitions feeding
an asserted XOR or XNOR, simulates the two cones, and uses incremental Wassat
queries to prove candidate implications. The refutation is checkable against
the original CNF. Set `WASSAT_GATE_MITER=0` for a baseline comparison.
[Proof and cross-family measurements](docs/sc2026-sqrt-mitern168.md)

For a disjunction of several XOR/XNOR outputs, Wassat also checks for a
numbered sequence of complete lookup-table definitions. It resolves constants,
complemented aliases, and unused gate inputs before comparing the functions.
When all mismatch outputs simplify to false, it emits a structural refutation.
[Goldberg circuit and certificate](docs/sc2026-goldb-heqc-k2mul.md)

For 32-input circuits Wassat first tests partial assignments with a
three-valued simulation. It discards a group only when the asserted output
is impossible for every completion. It checks the remaining assignments
in Gray order. Set `WASSAT_MITER_CUBES=0` to use the original full walk.
The 28-input evaluator always uses the full walk.

For both widths, `certify --circuit` writes a gate certificate with
original DIMACS clause references. The standalone checker rederives the
local tables and evaluates every input independently. Use `--native` to
compile the checker's Boolean expressions with Clang in a temporary
directory. The default checker needs only Python. This certificate format
is separate from the competition DRAT stream.

```sh
bits/tungsten-wassat/bin/wassat certify problem.cnf --circuit problem.cert
python3 bits/tungsten-wassat/competition/check_circuit.py problem.cnf problem.cert
python3 bits/tungsten-wassat/competition/check_circuit.py --native problem.cnf problem.cert
```

[SBDP profile](docs/sc2026-sbdp-circuit.md) · [32-input results and independent replay](docs/sc2026-cubes.md)

## Build

From the repository root:

```sh
bin/tungsten compile bits/tungsten-wassat/bin/wassat.w \
  --out bits/tungsten-wassat/bin/wassat --release --lto --fast
```

For the Clang timings in the [SC2026 follow-up](docs/sc2026-coverage.md#coverage-across-runs),
add `--clang` to the compile command. This selects the LLVM backend even
where Tungsten defaults to Cinder.

The binary's complete command reference is available through:

```sh
bits/tungsten-wassat/bin/wassat help
```

## Solve

An explicit answer contract is required:

```sh
wassat problem.cnf --fast
wassat problem.cnf --fast --conflicts 100000
wassat problem.cnf --proof out.wrat
wassat problem.cnf --lrat out.lrat
wassat problem.cnf --drat out.drat
wassat problem.cnf --drat out.drat.gz
wassat problem.cnf --proof out.wrat --drat out.drat
```

`--sequential` (or `WASSAT_SEQUENTIAL=1`) keeps one thread running at a time,
so the process uses a single core:

```sh
wassat problem.cnf --fast --sequential
```

The pipeline is the same; the waiting moves. The lucky dives and the bounded
scout run on the main thread. Each scout-stage side worker then gets a turn as
long as the scout took (at least 200 ms), which is the time it would have had
beside it. In the race, the structural workers take their turn first, each to
its own bound; then one raw search, the light and heavy preprocessed
renderings, and the walker run round-robin. A CDCL turn is a number of ticks
of propagation work, sixteen million at first and doubling to 512 million, so
an arm whose conflicts or propagations are expensive cannot hold the round
and the schedule does not depend on machine load. The heavily preprocessed
arm gets three turns' worth. The cover-split lane needs concurrent workers and
is skipped. Workers are still started as threads and waited for one at a
time, and several stages keep their wall-clock deadlines, so runs are
single-core but not yet reproducible to the conflict.

`--fast` enables the full trusted engine. Proof modes use only transformations
whose certificate obligations are implemented. `--conflicts` caps the
*aggregate* conflicts across all CDCL stages, including local core search,
bounded variable addition, the scout probe, the raw-kernel race, and the
final solve. `--conflicts 0` is unlimited. Once a positive budget runs out,
Wassat returns `s UNKNOWN` unless preprocessing or root propagation can
decide the formula without another search conflict. The reported conflict
count covers all stages.

With experimental `WASSAT_CIRCUIT_CONES=1`, plain DRAT mode also races a bounded
comparison-circuit specialist beside its final search when the original clauses
match its structural admission checks.
The specialist proves local signal equalities and returns a complete proof
against the original CNF; its compact solvers share the same aggregate conflict
budget. A miss cancels only the specialist and ordinary search continues.
The fast portfolio admits the same specialist as an additional worker and
retains its proved aliases and proof prefix across ordinary allocation rounds.
Resident-memory planning uses detected RAM rather than a fixed GiB ceiling.
Automatic admission remains suspended during qualification. Explicit private
query ownership reduced standalone b18 peak memory from 30.82GB to 464MB while
preserving its independently checked proof. The full fast portfolio still needs
phase-throughput and memory qualification before default activation.
Sequential and hinted-proof modes retain their existing routes. See the
[implementation and qualification notes](docs/circuit-cones-2026-11-17.md).

The main solver inspects variable, clause, literal, binary, ternary, and unit
counts. That policy chooses among raw or preprocessed kernels, bounded local
search, a CDCL probe, diversified raw-kernel arms, EVSIDS or VMTF branching,
target phases, trial-propagation lookahead, learned-clause vivification, and
database reduction. Policy selection is deterministic for a formula. Concurrent
races intentionally sample several search trajectories, however, so the winning
arm and wall time can vary with scheduling.

Two search schedules exist in the core. The older one restarts on a
Glucose-style glue test with a trail-size veto, bumps both branching
heuristics on every conflict and reduces the clause database by glue when
it passes a size limit. The other follows Kissat (`Wassat#enable_kissat_search`):
bias-corrected glue averages decide focused restarts every few conflicts,
stable mode restarts on reluctant doubling, the two alternate in growing
phases, each mode bumps only the heuristic it decides with (plus
reason-side literals), reductions come at conflict intervals and keep the
trail, and inprocessing vivifies clauses with conflict analysis. In a race
the heavily preprocessed arm and two of the raw arms run the Kissat schedule
and the rest keep the older one, which reaches a model sooner on several
satisfiable families. The `--drat` solver, which the Main-track
entry point runs, uses the Kissat schedule with target phases and
chronological backtracking. `WASSAT_KSEARCH=0` or `1` forces one schedule
everywhere; like the other `WASSAT_*` variables it is a measurement hook, not
a solver mode.

Two opt-in experiments target long searches. `WASSAT_LEARNED_WINDOW=N`
lets the Kissat schedule drop long learned clauses after `N` conflicts
without use, including low-glue clauses. The usual protection for clauses
of at most six literals stays in place, as does protection for current
reasons above the root. To measure more aggressive deletion, lower
`WASSAT_LEARNED_KEEP_SIZE` from 6 to 3, 4 or 5. Leaving the window unset
or setting it to zero keeps the existing reduction schedule.

`WASSAT_PARITY_FACTOR=1` lets an inconclusive raw scout hand complete
parity tables of width four through eight to staged preprocessing as
[shared ternary equations](docs/detour-review.md#december-2026-follow-up).
It runs only in unbudgeted `--fast` mode on wide clauses. Missing or
partial tables cannot introduce assumptions. The output model is
projected back to the input variables and checked against the original
clauses.

Structural detour probes without monotone chains reuse a packed short-clause
occurrence index and native assignment scratch. They preserve clause order,
implication order and the existing assignment cutoff. Transition probes retain
status and trail length without copying unused implication lists; state probes
still collect implications for pruning and phase hints. Profiling reports
trial count, occurrence visits, literal inspections, assignments and copied
implications, plus the selected scout conflict cap.

Selected local cores use append-only on-the-fly strengthening (OTFS). When CPU
and memory remain after the ordinary fast-mode workers are counted, the raw
race also adds one import-only OTFS specialist without replacing or publishing
into the established arms. OTFS never mutates a live reason clause and remains
disabled in proof modes.

Strict, bounded structural recognizers run before generic search when the
formula shape warrants them. One recognizes domains of 3--6 values
constrained by complete ternary Latin relations, finds a small generating
set, and searches only those seed domains while propagation determines the
rest. With `WASSAT_LONG_SEARCH=1`, fast mode can also recover signed
domains of width 4–6. It plans the order of table lookups and consistency
checks once, then reuses that order across seed assignments for up to
600 seconds. Only a model verified on the original clauses can end this
extra search successfully. A generic exact-one block-CSP engine covers coloring, permutation,
and Hamiltonian-shaped encodings whose blocks carry complete at-most-one
sets. An arithmetic two-coloring lane extracts Van der Waerden, Schur,
Pythagorean, Ramsey, and Green--Tao scopes from the literal clauses,
verifies every scope's mathematical shape, and decides by exhaustive
bounded search -- no extremal constant is consulted, after a tally-based
predecessor was caught refuting satisfiable formulas. A generic
gate-circuit lane enumerates free inputs of any topologically ordered
two-input-gate network under a total gate-evaluation budget. SAT models
are checked against the original CNF; exact UNSAT answers remain fast-only
except where a lane names a witness variable set whose original-clause
star the proof solver then refutes on its own, emitting a checkable proof.

In unbudgeted `--fast` mode the formula-chain scout checks the endpoint
witnesses, selectors and transitions of a monotone formula. It needs a
spare worker. The interval-packing search derives item dimensions from
pair clauses and checks whether an exact tiling exists. The transition
capacity check counts necessary actions and proves their mutual exclusion
by binary implications. The treewidth check can read compact 32-bit
formulas directly. To disable these checks individually, set
`WASSAT_FORMULA_CHAIN`, `WASSAT_INTERVAL_PACKING`,
`WASSAT_TRANSITION_CAPACITY` or `WASSAT_TREEWIDTH` to zero.

For longer searches, the following environment variables accept a wall
budget of 1 to 3,600,000 milliseconds per search. They apply to unbudgeted
`--fast` runs on the wide clause representation. A timeout returns control
to the portfolio. The [follow-up measurements](docs/sc2026-frontier.md)
include commands and the checks required by each search.

| Variable | Search |
| --- | --- |
| `WASSAT_ARITH_COVER_MS` | Find a hitting set avoiding monochromatic triples or quadruples. Normally shares the 50 ms arithmetic budget. Zero disables this search. |
| `WASSAT_TERNARY_MS` | Branch on both signs of a variable in pure 3-CNF, favoring short residual clauses. |
| `WASSAT_DIFFUSION_MS` | Swap seeds to reach a threshold network's target within its encoded number of rounds, then try the closure bound if needed. |
| `WASSAT_DEMAND_MS` | Check a modulo totalizer and bound the unavoidable cost of dropping labels. |
| `WASSAT_PROJECT_MS` | Recover and check a multi-mode schedule from DIMACS, then search for a refutation. |
| `WASSAT_RNOVELTY_MS` | Search for a model by flipping a variable in an unsatisfied clause with R-Novelty+. |

Only the arithmetic search runs by default. With a positive budget,
`WASSAT_ARITH_COVER_WORKERS` and `WASSAT_PROJECT_WORKERS` select 1 to 12
workers for the corresponding searches, up to the available CPU count.
The default is one. `WASSAT_SEQUENTIAL=1` keeps both searches single-threaded.

For [R-Novelty+](lib/rnovelty.w), `WASSAT_RNOVELTY_SEED` selects an
unsigned 32-bit MT19937 seed (default 1). `WASSAT_RNOVELTY_ORDER` accepts
`input` (default) or `maxima` to reproduce historical clause and literal
ordering. `WASSAT_RNOVELTY_OFFSET` restores 0 to 65,535 unused leading
variable numbers for the initial draws and decimal ordering (default 0).
The search accepts up to 65,535 variables, one million clauses and six
million literals, with 1 to 32 distinct variables per clause. It can
only propose a SAT model. Wassat checks it against the original clauses.

For depth bounds on sorting networks, set `WASSAT_FLAT_64=1` and
`WASSAT_SORTING_BOUND_MS` to a budget of 1 to 86,400,000 milliseconds
in `--fast` mode. This opt-in search projects the input to at most 11
wires and tries to refute every possible first layer. It can only
return UNSAT. `WASSAT_SORTING_WORKERS` selects 1 to 4 workers, capped
at the CPU count. The default is one, as is the limit under
`WASSAT_SEQUENTIAL=1`. A conflict limit or proof request disables it.

With a positive scheduling budget and `WASSAT_PROJECT_HINTS` unset,
Wassat looks for order-encoded start times, three modes per job and
resource constraints in the input. It checks the inferred restrictions,
computes prices and searches backward from the deadline. This path
reports `project_inferred` when it proves infeasibility.

To supply [external proposals](docs/sc2026-frontier.md#project-scheduling)
instead, set `WASSAT_PROJECT_HINTS` to the generated file.
A single file can contain up to 16 proposals
separated by a line containing `---`, with a 4 MB limit on the whole
file. Wassat checks each projection and its prices independently against
the CNF, in file order, under one deadline. If no projection proves
infeasibility the original formula continues to the portfolio.

`WASSAT_LONG_SEARCH=1` enables an adaptive policy for unbudgeted
`--fast` solves. It stages elimination on large sparse circuits, races
two learned-clause policies over one rendering of dense truth tables,
and restricts long R-Novelty walks to mixed-width formulas without
short clauses. The [full settings](benchmarks/sc2026-long.env) also
enable the optional searches and set their wall budgets. The outer
timeout still belongs to the harness.

For circular-label encodings, a bounded model constructor orders a bipartite
graph's two color classes by degree-ordered breadth-first traversal and places
them on opposite arcs. It tries at most eight roots, reuses fixed native
buffers, and checks every graph edge before lifting and replaying every
original CNF clause. An eligible fast-mode scout runs this construction in
parallel. A miss ends the proposal without repeating the later search. The
early circular search can also check capacity bounds against the input. The
early worker shares cancellation, respects memory admission, and is disabled
for finite conflict budgets and proof requests. Profiling reports traversal
visits, roots tried, edge checks, replay, allocations and join times.
`WASSAT_CYCLIC_ORDER=0` disables the construction; `WASSAT_CYCLIC_SCOUT=0`
disables its early launch for comparisons.

A bounded single-track Gray-code recognizer checks a sufficient subset of
original clauses: every column has a selected cyclic rotation of the first,
complete XOR definitions expose adjacent-bit flips, and each cyclic edge has
exactly one flip. All columns therefore have the same even flip count F, so
W words and B bits require W = B*F. A failure of divisibility by 2B gives a
counting refutation, with no instance-name or answer lookup. Missing rotation,
XOR, or exact-one clauses make recognition decline. This route is fast-only;
proof modes retain proof-producing CDCL. `WASSAT_GRAY_TRACK=0` disables it.
A cached-width admission check skips unrelated layouts before allocation.
The clause checks use fixed native arrays; profiling reports scanned clauses,
rotation relations, complete XOR gates, exact-one pairs, and candidate layouts.

For topologically numbered two-input circuits with a conjunction sink and
25–32 primary inputs, a bounded model search evaluates 64 neighboring input
assignments per word. Target weights, random two-bit neighbors, and restarts
help escape local maxima. It reuses native scratch arrays and accepts a model
only after checking every original clause; misses resume ordinary solving in
both fast and proof modes. The search stops at 16,384 batches, 134,217,728 gate
evaluations, or a polled 200 ms deadline, whichever comes first. Cancellation
and the deadline are checked every 32 batches. This is a bounded startup probe;
an admitted miss can add that work before the solving arms start. Profiling
reports batches, gate evaluations, best target count, and the stop reason.
`WASSAT_KLIEBER_LOCAL=0` disables this extension for comparisons. Circuits with
at most 24 primary inputs use exhaustive staged search. Those workers share a
compact program of 32-bit gate records, retain native 64-bit target masks, and
poll an atomic result flag after each batch. A single publisher reserves the
assignment slot before writing it; the caller joins every worker before
reading the result. Profiling reports preparation/search time and each worker's
completed batches, gate evaluations, and target stages. Exhausting this search
is still only a model-search miss; ordinary solving supplies any UNSAT answer.

A bounded adder-conservation checker reconstructs two AND-inverter circuits
from complete original gate clauses and input-equality clauses. Canonical
XOR and majority identities expose half/full adders. Counted rewrites preserve
an integer weighted sum of common input products; distinct lower bit positions
then force the selected output bits equal. Opposite unit requirements give a
fast-mode refutation. Missing premises, inconsistent weights, unsuccessful
reduction, cancellation or resource limits fall through to ordinary solving.
Proof modes retain proof-producing CDCL. There are no instance identifiers,
stored weights or answer tables. Admission requires topological variable
numbering, two units, clauses of width at most three, at most 64 primary input
roots, 10,000 variables and 40,000 clauses. The CLI polls a 100 ms deadline;
the checker also caps nodes, XOR width, operations and work visits. An admitted
miss adds bounded startup work. Fixed native scratch and counted token buffers
are reused during recognition and reduction. Profiling reports gates, canonical
nodes, XOR/majority rewrites, adder operations, counted reductions, work visits,
initial terms, target rank, elapsed time and stop reason.
Half-adder exclusions are decided once in the existing operation-state buffer.
The counted reduction loop uses typed native token access, preserves operation
order and multiplicities, and polls cancellation and deadline every 256 visits.
Additional counters report exclusion lookups, excluded half adders, reduction
passes and token-availability attempts.
`WASSAT_ADDER_CONSERVATION=0` disables this route for comparisons.

A bounded Mycielski checker recovers three-bit graph colors from complete
original XOR clauses and edge-disjunction clauses. It checks a common palette
against local domain clauses, then verifies successive graph layers down to an
edge. Each layer has an apex, independent shadows, and a bijection whose exact
neighborhoods match the preceding graph; this raises its chromatic lower bound
by one. A lower bound larger than the palette proves UNSAT in fast mode.
No instance name, expected graph size or stored answer establishes a result.
Proof requests retain proof-producing CDCL. Missing XOR premises, incompatible
coordinate layouts or polarity frames, failed graph checks, cancellation and
limits all fall through. Coordinates must form disjoint, consistently ordered
triples; signed literals are normalized through checked edge relations.
Admission is limited to 10,000 variables, 40,000 clauses of width at most three,
512 graph vertices and two million work visits. The CLI polls a 50 ms deadline;
an admitted miss can add bounded work before the solving arms start. Fixed
native buffers hold clause-support masks and graph data; only populated hash
slots are visited, and each recursive layer reuses a slice of scratch arrays.
Profiling reports XORs, vertices, edges, palette size, lower bound, layers,
work visits, domain clauses, apex candidates, neighborhood comparisons,
occupied support groups, elapsed time and stop reason.
`WASSAT_MYCIELSKI=0` disables this route for comparisons.

A bounded matching-balance checker derives a graph from positive choice
clauses: each participating variable must occur in exactly two distinct rows.
It checks bipartiteness component by component, then verifies every original
negative binary needed to make each row in a candidate component exact-one.
A selected edge contributes once to each side, so unequal side counts give a
counting refutation. No board geometry or identifier layout is assumed.
Incomplete incidence or exclusions make recognition decline. This route is
fast-only; proof requests retain proof-producing CDCL. It uses fixed native
buffers, at most 4,096 variables and 50,000 clauses, rows of width at most 32,
and a polled 20 ms CLI deadline. Counters track rows, edges, components, side
sizes, clause visits, exclusion checks, and cancellation/deadline stops.
`WASSAT_MATCHING_BALANCE=0` disables it for comparisons.

A second model-only route groups small clauses by their variable support and
computes each block's exact forbidden truth table. Its Boolean algebraic
normal form can expose disjoint nonlinear variable pairs whose function is
shared across constraints. Those pair functions become linear coordinates;
packed Gaussian elimination over GF(2) finds a candidate, which is lifted
back to Boolean variables and checked against every original clause. This
route never reports UNSAT. It tolerates clause/literal ordering and identifier
changes; incompatible pair functions, higher-degree terms, or a failed model
check fall back to normal search. Limits are 1,024 Boolean variables,
32,768 clauses, 1,024 support blocks, and clause widths two through six;
the CLI only attempts maximum widths four through six, with a polled 50 ms
deadline. Fixed native buffers avoid per-row allocation. Counters track ANF
operations, elimination rows/words, rank, checked literals, and stop reasons.
`WASSAT_PAIR_AFFINE=0` disables it for comparisons.

A model-only arithmetic circuit route reconstructs up to three-input Boolean
truth tables, then uses 64-lane one-hot evaluations to infer equal-sum item
weights. A balanced greedy split and a bounded two-item exchange produce a
candidate; every original clause must pass before SAT is returned. Failure
or an unsupported circuit falls back to normal search, never UNSAT. It uses
input clauses, not instance names, stored weights, or answer tables. Numeric
variable order must provide a useful topological order; clause order can
affect heuristic recognition. A cheap primary-layout check skips unrelated
inputs. Limits are 512 primary inputs, 200,000 variables, 800,000 clauses,
30 output bits, a polled four-million-clause-visit limit, and a 50 ms CLI
deadline.
Fixed native buffers are reused across evaluations; the model is allocated
at its final size. Cancellation is checked during recognition, evaluation,
exchange search, and clause replay. `WASSAT_PARTITION_CIRCUIT=0` disables it.
Profiling reports clause visits, truth-table candidates, gate evaluations,
pair inserts/probes, checked clauses, candidate models, and the stop reason.

A bounded resolution-cover arm runs beside CDCL on large, repetitive inputs.
Width-four prefixes retain the post-scout route; wider prefixes can also
start the arm beside the initial scout, with no extra grace wait on a miss.
Checked chains use original clauses of at most eight literals and record
which assignments each resolvent excludes. A complete cover proves UNSAT;
an all-but-one cover entails its remaining assignment. Only another checked
cover or propagation through original clauses can derive a refutation.
If the remaining formula is binary, iterative strongly connected components
can construct a candidate model. SAT is published only after complete
original-clause replay; an inconsistent or unsupported residual declines.
The worker reuses typed-array scratch, allocates the compact binary graph
once at its measured size, and polls cancellation, a 15-second deadline and
a work cap. Proof modes bypass this arm. `WASSAT_RESOLUTION_COVER=0` disables
it; `=1` bypasses shape and arm-pin gates for experiments while retaining
resource and proof checks. Profiling reports resolution steps, clause scans,
derived units, residual clauses, active graph variables, graph visits,
replayed clauses, model verification, stop reason and elapsed time.

Watch-pool rebuilds retain the compact layout for sparse formulas until
three pool overflows demonstrate repeated repacking. They then reserve
bounded headroom for individual dense lists; globally dense formulas keep
their existing policy. Lucky dives can stop after a completed watch
repair; they reset the retained root queue so a resumed solver propagates
those units again. Ordinary CDCL and inprocessing still complete propagation.
The `watch_recycle` profile includes `cancelled_repairs`.

The native raw race also has a bounded exact circuit arm. It derives each
output's complete two-input truth table from all its defining CNF clauses,
then checks unit and wider assertions over every primary-input assignment in
64-assignment batches. Incomplete definitions reject the plan. It accepts at
most 24 inputs, 8,192 variables and 32,768 clauses, subject to a 134,217,728
batch-operation limit. Evaluation reuses fixed buffers and polls cancellation
between batches. Only exhaustive refutation publishes UNSAT; a surviving
assignment leaves the other arms running. This arm is fast-only and produces
no proof certificate. `WASSAT_SMALL_CIRCUIT=0` disables it for comparisons;
`WASSAT_PROFILE=1` reports its batches, gate evaluations, assertion checks,
stop reason, and elapsed time.

A separate model-only keychart arm derives four-depth key domains and lock OR
supports from the input CNF. It searches legal adjacent-depth choices, then
repairs near models with incremental CDCL assumptions on whole keys. Failed
cores release keys; auxiliary variables remain free. Additional constraints
are enforced by the original CNF solver and a complete model check. No stored
models, instance identifiers, or expected verdicts are used, and this lane
never publishes UNSAT. The walk caches exact move costs, reuses its buffers,
and polls cancellation every 16 moves. It first tries to repair a candidate
with at most two violated key/lock pairs. If that repair consumes 4,096
conflicts without a result, the walk uses its remaining move allowance to
seek a one-pair candidate. A reusable snapshot retains the first repair candidate
only when refinement starts. Refinement reuses the CDCL arena and learned clauses; a failed
refinement retains the earlier candidate and its expanded set of free keys.
The entire attempt uses at most 20,000 moves and 50,000 repair conflicts.
Repair also participates in the race's aggregate conflict budget.

The keychart arm preserves all baseline arms and requires a spare CPU and
room for another CDCL arena. It is disabled for explicitly rounded races and
for pinned `WASSAT_ARMS` runs unless `WASSAT_KEYCHART=1` opts in. Set
`WASSAT_KEYCHART=0` to disable it for comparisons. `WASSAT_PROFILE=1` reports
moves, candidate evaluations, violated pairs, weight updates, snapshots,
refinement attempts, repair queries, conflicts, cumulative key relaxations,
elapsed times, and cancellation. Recognition currently
accepts the ordered four-depth encoding with at most 64 keys, 64 locks,
16 positions, 50,000 variables and 100,000 clauses.

With `WASSAT_LONG_SEARCH=1`, unbudgeted fast mode first tries a
whole-key search on four-depth charts of up to eight positions. Each
move replaces one key with a legal depth sequence. The score includes
the violations added or removed at every affected lock. On charts with
a common master key it also favors smaller sets of accepted depths.
This search can handle up to 384 keys and 384 locks, subject to incidence
and memory limits. It stops after five million moves or 300 seconds.
`WASSAT_KEYCHART=0` also disables this search.

For three-depth charts with two to four positions, `keychart_bound`
checks the one-hot, authorization, denial and adjacent-depth clauses
needed for an exhaustive refutation. The search operates on distinct
permission sets and prunes words that would allow a denied key. A
feasible placement or timeout leaves the ordinary solver in charge.
This fast-only bound has a one-second budget, raised to 600 seconds
for long search. Set `WASSAT_KEYCHART_BOUND=0` to disable it.

The raw race can also construct a common unfolding net for two surfaces.
It recovers their transitions, mapping variables, relative rotations and two
anchors directly from the CNF. For up to 62 squares the worker spends up
to one second growing a connected patch. A shortest-path table bounds
how far the two surfaces must travel together to reach the second anchor.
Each repair frees blocked squares, keeps the component containing both
anchors and grows it again. If needed, the worker then tries four-square
rings on thin boxes and a permutation walk on the full mapping.
Every candidate is completed by original-CNF assumption solving and checked
against every original clause. A failed proposal never publishes UNSAT.

This worker preserves existing arms, requires a spare CPU and memory for a
completion arena, and limits search to 60 seconds and completion to 4,096
conflicts, with cooperative cancellation. Recognition supports 8–64 squares.
Automatic admission starts at 54. The walk records its initial layout and
skips swaps, rotations and block moves that would leave it unchanged. Set
`WASSAT_BOX_NET=0` to disable it or `=1` to opt into smaller supported shapes
and pinned-arm experiments. Rounded and aggregate-budget races bypass it.
`WASSAT_BOX_NET_REGROW=0` skips patch growth. Also set
`WASSAT_BOX_NET_STRIP=0` to measure the permutation walk alone.
`WASSAT_BOX_NET_FRESH_PERIOD=4` restores the older restart schedule for
the walk. The default is 1. Profiling reports clause scans, path nodes,
moves, evaluations, restarts, repair conflicts, replay work and stage times.
Search reuses fixed scratch arrays without allocating on each move.

Dense conflict-constrained covering formulas (positive rows of width three
and up plus negative binary conflicts, at least 350 variables, twenty
conflicts per variable, and every variable in eight rows on average) are
decided by cases instead of by a portfolio. One-row-per-variable CSP
renderings of the same clause shape stay with the race. A positive row is an
exact case list: case *i* asserts its *i*-th variable and denies the earlier
ones. Wassat takes the narrowest row, refines each case once on the narrowest
row it leaves undecided, and gives every case its own CDCL over the input
plus that case's unit clauses; up to twelve workers claim cases from the list
while the local-search arm walks the whole input. A model of any case is
replayed against the input. UNSAT is published only when every case of the
list completed its own refutation; a stopped, unclaimed or retired case
leaves the verdict to the ordinary pipeline. Cases share no learned clauses.
With `--sequential` or a single worker, Wassat solves one case at a time,
releases its solver before the next case and omits the local-search arm.
The lane is fast-only and skipped under a finite `--conflicts` budget.
`WASSAT_COVER_SPLIT=0` disables it; profiling reports cases, workers, refuted
and retired cases, total and largest-case conflicts, and build/search times.
The same family is why trial-propagation branching is admitted only for
choice formulas whose variables sit in at most eight long clauses on average:
with every variable in about 120 rows it replaced the branching heuristic of
every arm by 32 trial propagations per decision.

Circuit formulas (hardware model checking, equivalence checking) repeat the
same sub-circuit many times, and two gates of one kind over the same inputs
have the same output. In fast mode Wassat reads AND gates of up to 64 inputs,
XOR constraints over three to five variables and if-then-else gates from the
input clauses, hashes them by kind and inputs, and merges the outputs of
equal gates in a union-find over literals. Every gate that mentions a merged
variable is rewritten through the representative map, simplified through
constants and repeated or complementary inputs, and hashed again, so a merge
walks up the circuit a layer at a time. A gate is a set of input clauses
equivalent to "output = kind(inputs)", so each unit and equivalence found
holds in every model of the input.

The generic search (scout, raw race, preprocessing arms) is then given the
formula rewritten through that map: constants are evaluated, every literal
becomes its representative, a clause that shrinks to one literal makes a new
constant (followed to a fixpoint), clauses that became equal are written
once, and each merged variable keeps one unit or two binaries that give it
its value, so the result has exactly the models of the input. Closure and
rewriting alternate while the rewriting uncovers units. On
veer_axi-p06 (521,158 variables) this merges 261,833 variables, of which
65,952 are constants, and drops 547,070 duplicate clauses in about a second;
the search that follows takes 10 s instead of 29 s. The nine arles_thres10
inputs of SAT Competition 2025 rewrite to an empty clause. The rewritten
formula replaces the input only when it is at least a tenth shorter: a
formula that is nearly the input in other words only moves the search onto
another trajectory, which measured as a net loss on satisfiable inputs. In
that case, for a large input whose closure merges under one variable in 200,
and for a closure that ends in a clash, the search gets the earlier form:
the input with the units and equivalence binaries appended (a clash becomes
one more equivalence and is refuted by propagation). The lane publishes no verdict of its own, and the
structural recognizers and routing policy keep reading the input as written.

Extraction is bounded by a work allowance proportional to the input; the
8-second wall limit is a backstop (a 2-second limit made the lane come back
empty on a busy machine), and stopping early only loses merges. A `c gate
closure` line reports what was done. `WASSAT_GATE_CLOSURE=0` disables the
lane, `WASSAT_GATE_CLOSURE_REWRITE=0` keeps the appending form, and
`WASSAT_GATE_CLOSURE_DUMP=1` prints the rewritten formula or the appended
clauses, which `benchmarks/gate_closure_test.py` checks against all models
of small random circuits.

A raw-kernel scout is bounded by propagations as well as by conflicts (two
million plus two per clause). On large circuit formulas one conflict can cost
thousands of decisions, and a conflict cap alone let the scout run for many
seconds before the race started. `WASSAT_SCOUT_PROPS=0` restores the
conflict-only bound.

Five fast-mode counting certificates read the input before any search. Each
uses only clauses that are present, so extra clauses cannot make one wrong,
and each declines in well under a second when its shape is absent.

- Parity sum (`lib/parity_sum.w`). Parity constraints over one to five
  variables are read from their clauses, and exact cardinality constraints in
  the binomial encoding are reduced mod 2. A connected set of them in which
  every variable occurs an even number of times and the right-hand sides sum
  to 1 is contradictory. This decides Tseitin formulas on any graph in one
  pass. It is the sum of a whole component, not Gaussian elimination.
  `WASSAT_PARITY_SUM=0` disables it.
- Demand against room (`lib/threshold_cover.w`). From a variable asserted by
  a unit clause, implication-only definitions (conjunctions, two-way choices
  and if-then-else nodes, as in a MiniSat+ decision diagram of a cardinality
  constraint) give a lower bound on the number of true leaf variables;
  disjointness is checked on explicit support sets. The leaves are split
  greedily into pairwise exclusive groups, at most one true each. More
  demanded than groups is a contradiction (K rooks on fewer than K rows).
  When the groups leave room, the room is counted exactly, as the
  independence number of the exclusion graph (branch and bound over its
  connected components). A counter written as one node per (position, count)
  is read too: its definitions are taken in one direction of the variable
  numbering, nodes ruled out by unit clauses are discarded, and the clause
  over its first position serves as the root. 1-ET-256-K-65 (an independent
  set of 65 among 256 binary words where 50 is the most) and both 1-ET-512
  inputs (102 and 120 demanded, 100 possible) take 0.2 to 0.7 s; no solver
  here decided them in a minute.
- Covering bound (same file). The variables of the all-positive clauses are
  split into exclusive groups; a model covers every positive clause with at
  most one variable a group, and the Hunter-Worsley bound caps what such a set
  covers at the groups' largest degrees minus the least pairwise overlap per
  extra group. With no overlap this is the pigeonhole count.
  `WASSAT_THRESHOLD_COVER=0` disables both.
- Relayed pigeonhole count (`lib/relay_count.w`). A choice clause is one
  whose every literal implies a relay literal, and a relay has a clause
  offering it tokens; two (relay, token) pairs are exclusive when the
  four-literal clause forbidding both is present. Choice clauses that cannot
  share a relay must land in different exclusive classes, so more of them
  than classes is a contradiction. This is the relativized pigeonhole
  principle with any number of resting places, read over literals, so
  scrambled signs change nothing. `WASSAT_RELAY_COUNT=0` disables it.
- The clique-coloring check in `lib/coloring.w` now also accepts the formula
  with unit clauses added and up to 2000 vertices. It counts distinct slot
  pairs in byte tables: it used to hash the pairs of a column into one word,
  where two pairs share a bit from 11 slots on, and to count edge clauses
  rather than distinct pairs, so a formula with one needed clause missing
  (and another written twice) was reported unsatisfiable.
  `benchmarks/clique_coloring_test.py` builds exactly those.

Bounded variable addition (`lib/bva.w`, SimpleBVA) factors products of binary
and ternary clauses: all clauses `(Ri | mj)` become `(mj | x)` and `(Ri | -x)`
for one fresh `x`. The rewritten formula has other variables than the input,
so it does not feed the race. When a dense formula (24 small clauses a
variable or more) shrinks at least eightfold, one bounded CDCL run decides the
factored formula; a model is cut back to the input's variables and replayed,
and a miss falls through to the ordinary route. `WASSAT_BVA=0` disables it;
`WASSAT_BVA_DUMP=1` prints the factored formula and keeps every reduction,
which `benchmarks/bva_test.py` checks against all assignments of the input.
`benchmarks/parity_sum_test.py`, `benchmarks/threshold_cover_test.py` and
`benchmarks/relay_count_test.py` test the certificates by enumeration and
against a reference solver.

The finite-domain arm of the race (`lib/domain_walk.w`: verified exact-one
domains with binary exclusions, up to 128 domains of 32 values) wraps its
weighted walk in a tabu search: unweighted conflict counts per value, the
best non-tabu move of any domain in conflict, and a value just left stays
tabu for a few moves plus a share of the domains in conflict. One trial of
6 million moves runs before the walk and longer ones after it, until the
arm's wall limit (45 s, on a spare core). It finds models only, and each goes
through the same replay of every original clause. Forced-satisfiable random
CSPs are where it matters: frb80-14-1, which neither this solver nor the
references solve in a minute, takes about a second.

Lanes that used to hide behind the MDP recognizer's miss now live in their
own files (`sdp`, `backdoor`, `grouped_cover`, `sgi`, `schooltt`, `symmetry_fix`, `vdwb`)
behind a fingerprint-gated registry in `lib/specialists.w`, which records
the winning lane's name in a `c lane:` line for per-lane accounting in the
SC2026 harness. The same registry admits the early pair-affine and partition
model searches, each with a 50 ms budget. In proof mode the registry skips
the uncertified McSplit refutation. Attempts to certify a school timetable
refutation count against `--conflicts` even when ordinary search takes over.

The guarded timetable search joins a lesson's time, room, course selector
and resource flags into one choice. It has 600 ms to propose a model and
checks that model against every original clause. Set
`WASSAT_GUARDED_SCHEDULE=0` to skip it. For `--drat`, a capacity clique
can prove that too many mandatory rows compete for the same columns.
Wassat derives every missing exclusion from the input and writes a
pigeonhole proof. Set `WASSAT_CAPACITY_CLIQUE=0` to skip this search.
Both shortcuts respect explicit conflict limits by deferring to the
budgeted solver.

The early affine circuit search reduces primary choices by parity elimination
and tests the free inputs in batches of 64. It can recover gate numbering
from first appearances. The sorting-network search merges partially ordered
wire blocks and runs a shorter search on the distinct patterns that remain.
Both paths check their models against the original clauses.

Wassat no longer ships per-instance assignment tables. The
[retirement report](docs/assignment-retirement.md) records the initial
results. The [SAT search sweep](docs/sc2026-search.md),
[circuit sweep](docs/sc2026-cubes.md),
[finite-domain reductions](docs/sc2026-reductions.md) and
[timetable results](docs/sc2026-schedules.md) compare later
releases on all 400 inputs. The
[common-net and cover results](docs/sc2026-regrowth.md),
[circular labeling, tensor and design results](docs/sc2026-designs.md),
[timetable, union circuit and exact cover results](docs/sc2026-blocks.md)
and [crossing, coloring, circuit and fault results](docs/sc2026-crossings.md)
compare search on the 84 former lookup targets. The
[layered designs and word columns report](docs/sc2026-layers.md)
records 75 of 84 at two seconds. [Grid exchanges and channel
covers](docs/sc2026-exchanges.md) solved the other nine with longer
budgets. All 84 models were checked against the original clauses.
The [latest two-second sweep](docs/sc2026-frontier-main.csv) scored
302 of 400, with 26 further UNSAT answers independently checked.
The [single-configuration run without scheduling hints](docs/sc2026-no-hints.md)
reached **400 of 400** under the 5,000-second wall limit. Its slowest
result took 2,527.280 seconds. The harness replayed 207 SAT models and
matched 163 published UNSAT verdicts. A [separate proof run](docs/sc2026-proofs.md)
generated and checked fresh refutations for the other 30 UNSAT results.
The [raw results](docs/sc2026-no-hints.csv)
retain their unverified harness status. This local run used multiple
threads and a published R-Novelty seed and ordering. Both projects from
the [previous run](docs/sc2026-uniform.md) were inferred directly from
DIMACS and solved in 88.712 and 2.382 seconds. The
[earlier coverage table](docs/sc2026-coverage.csv) gives the selected
runs and verification methods across builds.

The [proof-inclusive trials](docs/sc2026-certified.md) verified all 207
models and 193 fresh refutations. Each selected trial took under 5,000
seconds including proof generation. Two inputs needed retries. Wassat
produced the evidence directly for 306 inputs, repository tools helped
with 84, and CaDiCaL generated 10 proofs. The
[trial manifest](docs/sc2026-certified.csv) records replay time separately.
The [follow-up trials](docs/sc2026-wassat-proofs.md) replace those ten
proofs with Wassat output and retain the other 390 results.
The [DRAT measurements](docs/sc2026-wassat-drat.md) cover all ten
replacements in clausal form across three Wassat builds.
Wassat generated [direct DRAT proofs](docs/sc2026-direct-drat.md) for
74 of the 84 inputs that used separate proof generators. The latest pass
added two word circuits with `--reach-drat` and Social Golfers with
`--design-drat`. Across these trials Wassat produced 119 DRAT proofs,
43 VeriPB proofs and 21 circuit certificates. Ten UNSAT results still
use separate proof generators.

Wassat decided **358 of 400** SC2024 main-track inputs under 5,000 seconds
each across multiple release builds and configurations. Independent checks
cover [all 152 SAT and 206 UNSAT results](docs/sc2024-review.md). Wassat
[generated direct DRAT proofs](docs/sc2024-review.md#direct-drat-proofs)
for the last 64 unchecked results, including 20 knight's tours and
13 linked-list inputs. Run
`python3 benchmarks/sc2024_main.py --remaining` to list the 42 inputs
without a timed decision.

The [single-build run](docs/sc2024-uniform.md) counts fresh models and
direct DRAT proofs separately from those historical results. Use
`wassat compete INPUT DIRECTORY` with an empty directory. A SAT answer
includes the model on stdout. An UNSAT answer leaves `proof.drat` or
`proof.drat.gz` in that directory.

For a proof run with a tight time budget, `WASSAT_PROOF_FIRST=1 wassat
compete INPUT DIRECTORY` skips the preliminary decision run. A single
sequential worker reads the original formula and starts logging DRAT
immediately. It uses staged preprocessing on compact 32-bit inputs and
the heavy search otherwise. On formulas with at least a million clauses
the heavy worker scales the preprocessing budgets with the clause count.
The worker can still return a checked SAT model. On UNSAT it leaves
`proof.drat.gz`, which can be checked with
`gzip -dc DIRECTORY/proof.drat.gz | drat-trim INPUT -w`.

For conflict graphs on subsets, `wassat certify input.cnf --independent-drat proof.drat`
can prove bounds by counting disjoint pairs, triples and four-sets.
For two-color instances with short exclusions and longer sets to hit,
`wassat certify input.cnf --color-drat proof.drat.gz` records a propagation
proof as the search rules out each choice. Both methods are available to
`compete`. The [subset and two-color measurements](docs/sc2024-uniform.md#subset-and-two-color-proofs)
are audited separately with `python3 benchmarks/sc2024_uniform.py --layers`.

The [first SC2024 measurements](docs/sc2024-coverage.md) cover 355 inputs.
The [follow-up](docs/sc2024-followup.md) records timed trials on all 144
open inputs. The [third pass](docs/sc2024-long.md) covers the remaining
21 and reports independent checks alongside decision times. The
[retries](docs/sc2024-retry.md) completed all 355 from that initial set.
On the last of those inputs,
Wassat's [grouped search](docs/sc2024-retry.md#timed-decision-on-the-original-input)
returned UNSAT in 4,303.863 seconds. The independent
[14-case proof](docs/sc2024-retry.md#splitting-the-liveness-circuit-by-instruction-count)
took 8,430.011 seconds to generate in separate runs.

With `WASSAT_LONG_SEARCH=1`, Wassat can check a disjunction of output
differences between two ordered circuits with up to 24 inputs. It
evaluates 64 assignments at a time. For an independent exhaustive
check, run `python3 competition/check_miter.py input.cnf`.

The SC2025 reports distinguish checked models and proofs from decisions
supported by published results. See the [initial measurements](docs/sc2025-coverage.md),
[longer follow-up](docs/sc2025-long.md), [third pass](docs/sc2025-third.md),
[fourth pass](docs/sc2025-fourth.md), [fifth pass](docs/sc2025-fifth.md)
and [sixth pass](docs/sc2025-sixth.md).
The fifth pass also [checked the four earlier UNSAT reports](docs/sc2025-fifth.md#four-earlier-unsat-results-checked).
The [sequential results](docs/sc2025-seventh.md) cover 399 inputs
across builds and retries, including one with the optional affine
comparison driver. Run `python3 benchmarks/sc2025_coverage.py` from this
directory to check the ledgers and list the remaining inputs. Use
`--csv` for one row per formula.

The [fixed SC2025 run](docs/sc2025-uniform.md) reproduced all 399 decisions
with one release and one entry point. Wassat handled 398 directly. One
used the optional affine comparison. The longest run took 3,359.82 seconds.
Run `python3 benchmarks/sc2025_uniform.py` to audit that measurement.

The [standalone SC2025 run](docs/sc2025-standalone.md) reproduced
**399/400** with one Wassat release and configuration. Wassat now
[checks bounded floating-point inequalities](docs/float-bound.md)
directly from DIMACS, removing the last dependency on the external
exporter and arithmetic checker. Run
`python3 benchmarks/sc2025_uniform.py --standalone` to audit this run.

The [direct DRAT measurements](docs/sc2025-direct-drat.md) track fresh
Wassat proofs for the 216 UNSAT inputs separately. The ledger identifies
the release, command, generation time and independent checker for each
verified proof. Run `python3 benchmarks/sc2025_drat.py` to audit it.

For a three-depth lock chart, use
`wassat certify input.cnf --chart-drat proof.drat`. For a two-output
circuit synthesis lower bound, use `--synthesis-drat`. Both modes derive
a smaller problem inside the proof, then exhaust the remaining choices.
Replay either with `check_extensions input.cnf proof.drat`.

For an ordered AND circuit with a constant input and an asserted output,
`--fold-drat` merges duplicate gates, proves each link back to the input
and translates the search proof. For very large circuits use
`check_extensions input.cnf proof.drat --large`. This raises the variable
limit to 75 million and can require several gigabytes of memory.

For a cover with conditional requirements, use
`wassat certify input.cnf --obligation-drat proof.drat.gz` to stream
the search tree into a gzip archive. Use `--paired-cover-drat` for
cycles of four exactly-one rows. Both modes accept plain ASCII output
when the filename omits `.gz`. Decompress before replay with
`check_extensions`. For small shuffled circuits, `--local-drat`
branches on the recovered inputs and proves conflicts in the original
clauses.

For complete Ramsey clique families, use `--ramsey-drat`. It can also
derive a smaller graph on the nonneighbors of a vertex and bound that
graph's edge count. For large sparse circuits, `--closure-drat` can
pack the live variables after elimination and map the subsequent search
proof back to the original numbering. Both modes accept a `.drat.gz`
destination. After decompression, use `check_extensions` for the Ramsey
proofs and `drat-trim` for the gate proofs with deletions.
Closure proofs support `WASSAT_GATE_SWEEP=1` and `WASSAT_GATE_PROBE=1`.
The sweep proves both directions of each proposed equivalence on a
small set of gates. The probe records implications on the rewritten
clauses before Wassat uses them in another round of gate simplification.
Large sparse circuits use the same search defaults as adaptive solving.

For an unsigned multiplier comparison, use
`wassat certify input.cnf --product-drat proof.drat` and replay with
`check_extensions input.cnf proof.drat`. This mode looks for ordered
gate definitions after two equal-width input words. It can compare a
single output bit or an entire word, including circuits using radix-four
Booth recoding. Simulation suggests wire matches. Wassat must prove
each match it uses and refute the original comparison. A failed search
returns `UNKNOWN`.

For dense clause products, `wassat certify input.cnf --bva-drat proof.drat`
records the fresh variables introduced by bounded variable addition and
appends the reduced search's proof. The resulting DRAT refers to the
original input.

For acyclic circuits, `WASSAT_TABLE_CIRCUIT_MS` gives fast mode a time
budget in milliseconds to reconstruct gates from clauses with the output
literal first. It evaluates up to 4,096 assignments at once. Each model
must satisfy the original CNF. An unsuccessful search leaves the normal
solver in charge.

For disjunctions of circuit assertions, `assertion_split` checks the
gate definitions before expanding the alternatives. It tries to refute
each alternative using a subset of the original clauses. Every case must
close. A satisfiable subset or an unfinished search sends the original
formula back to ordinary search. This runs only in fast mode without
a conflict limit. Set `WASSAT_ASSERTION_SPLIT=0` to disable it.

For comparisons of sums of Boolean products, `product_circuit` checks
the inequalities against the defining gates, then searches for a
weighted sum that cancels every product while retaining a strict
inequality. Wassat checks the cancellation with integers. This fast
search has a 30-second limit and skips conflict-limited runs.
Set `WASSAT_PRODUCT_CIRCUIT=0` to disable it or `WASSAT_PRODUCT_DUMP=1`
to print a certificate for the [independent checker](benchmarks/verify_product_balance.py).

For circuits that define intermediate words through pairs of assertions,
`functional_circuit` uses ordered decision diagrams to check that each
input combination determines exactly one output word. It substitutes
those bits into the remaining assertions and checks their conjunction.
Only a contradiction decides the input. The search runs in fast mode
without a conflict limit and falls back after 60 seconds or ten million
nodes. Set `WASSAT_FUNCTIONAL_CIRCUIT=0` to disable it.

For circuits with repeated conditional equalities, `guard_closure`
checks the defining clauses for each AND, parity gate and multiplexer.
When two wires agree under both values of a guard, it merges them
and propagates the equality through the circuit. Every branch must
close before the solver reports UNSAT. This search runs only in
unlimited-conflict fast mode. Set `WASSAT_GUARD_CLOSURE=0` to disable it.

On topologically ordered circuits with a guarded XOR of two wide
conjunctions, `comparison_split` checks both values of the guard.
It also recognizes a nested equality between an AND gate and an OR
gate with two shared inputs and complementary guards.
Simulation suggests which signals might be equivalent. A bounded
search must prove the equivalence before any substitution. Incremental
CDCL then checks each possible disagreement and every other asserted
output. The search runs only in fast mode without a conflict limit.
It has a 420-second budget, extended to 1,200 seconds with
`WASSAT_LONG_SEARCH=1`, and falls back on any incomplete check.
Set `WASSAT_COMPARISON_SPLIT=0` to disable it.

Two searches for dense formulas run in fast mode without a conflict
limit. Each has a 120-second wall budget. On positive triples with
sparse negative rows, `monochrome_walk` fixes pure positive variables,
splits the remaining hypergraph and searches each component. Only a
model that satisfies the original input can win. On formulas with many
units and longer exclusions, `row_split` probes the residual constraints
and uses positive clauses to cover the search space. It runs up to four
workers, or one with `--sequential`. Every case must close for UNSAT.
Use `WASSAT_MONOCHROME_WALK=0` or `WASSAT_ROW_SPLIT=0` to disable the
corresponding search.

On sparse finite-domain formulas, a domain can wait if every combination
of its neighbours' choices leaves it a legal value. Wassat bounds how many
values each neighbour can block, sets aside domains with spare values and
restores them in reverse order after solving the rest. The first walk
temporarily forbids returning to a value just left, unless that move would
set a new low for conflicts. Use `WASSAT_SPARSE_DOMAIN=0` to disable the
worker or `WASSAT_BVA=1` to retain the original preprocessing density test.

For a longer attempt on disjoint domains with binary exclusions, set
`WASSAT_CHANNEL_MS` to a positive millisecond limit. The optional
[channel cover search](docs/sc2026-exchanges.md#station-packing)
solves connected components separately. It finds groups that must use
every available channel, merges equivalent choices, and grows a partial
cover before restoring the domains set aside. It checks every input
clause and falls through on any miss.

For coverage quotas encoded with aliases and sequential counters, fast
mode tries a short search before indexing the formula for parity and gate
closure. A timeout still permits the longer search alongside CDCL.
`WASSAT_QUOTA_COVER=0` disables both attempts. Wassat checks every
proposed assignment against the original clauses.

For binary adder trees, `counter_cover` can recover additional cover
rows when setting a group of inputs to zero would force a contradiction.
It checks the assignments on the complete input. Set
`WASSAT_COUNTER_COVER=0` to disable this search.

Three fast-mode bounds also use the structure of cover problems.
`WASSAT_AIS_CLIQUES=0` disables the clique incidence bound for vertex
cover. `WASSAT_TENSOR_BOUND=0` disables the binary matrix rank bound
for sums of products. `WASSAT_EVEN_COVER=0` disables exhaustive search
for four-element sets with an even partition and a comparator counter.
These paths leave proof production to the regular proof engines.

For regular Ramsey graphs, the solver checks the degree counters and
the complete families of forbidden cliques and independent sets. On
12-regular graphs with 25 vertices, it enumerates the possible local
graphs and tests if the remaining vertices can supply the missing
degrees. `WASSAT_RAMSEY_BOUND=0` disables this and the earlier Ramsey
bounds.

On large, dense formulas dominated by binary clauses, `unit_phases`
fixes the original units and tries each uniform polarity for free variables.
If neither works, `dense_cover` can cover positive rows greedily, using
a bit matrix for negative pair exclusions on up to 8,192 variables.

On sparse circuits in the compact 32-bit layout, `periodic_dive` solves a
prefix of up to 131,072 variables. It looks for at least three repetitions
in the middle half of that assignment and continues the shortest period.
A failed replay falls through to the full polarity dives. All three shortcuts
require a check of the original clauses. `WASSAT_LUCKY=0` disables them
along with the regular polarity dives.

When a raw CDCL race or windmill search has a third regular worker, that
worker can initialize its branching phases from signed Jeroslow–Wang
scores. A second pass through the clauses changes the least certain free
variable in each uncovered clause. Root assignments stay fixed. The
scores only steer search. Set `WASSAT_CLAUSE_PHASES=0` to disable this step.

The experimental `WASSAT_BACKDOOR_SEARCH=1` picks
variables that cover the most remaining all-positive clauses, then tries
unit propagation and a negative-polarity dive. It handles up to 63 positive
clauses and 32 seeds, with a two-million watch visit budget. A miss falls
through to ordinary search.

The default `grouped_cover` lane searches for sparse assignments.
It compresses positive clauses that each omit one variable from a common
set. Choosing a variable shared by all the clauses or any two from the set
covers the whole group. Negative pairs and triples rule out choices during
search. The lane checks a complete model against the CNF and falls through
on any miss. The limits are 640 variables, 32 groups, 1.5 million clauses,
five million search nodes per worker and a shared 1.5-second deadline.
With eight or more groups, up to eight workers explore the original search,
repairs of deep partial solutions and independent restarts. One repair
worker scores partial solutions by depth and remaining domain sizes,
then favors choices that leave more options open. Repairs rebuild the
exclusions after dropping choices.

When every choice supplies one or two hits, an additional worker tries
to pack the minimum number of choices. It can replace one blocked choice
with two compatible ones. `WASSAT_GROUPED_MS` sets the shared time limit
in milliseconds. Above the default of 1500, the tree searches keep their
usual budget and those workers can spend the remaining time on separate
exchange walks. [Longer grid runs](docs/sc2026-exchanges.md) use this
option. `--sequential` or
`WASSAT_GROUPED_REPAIR=0` keeps only the original search.
`WASSAT_GROUPED_COVER=0` disables the whole lane.

`cover_walk` covers positive rows by inserting a variable and evicting
every conflicting neighbor. It increases the penalty on rows that stay
uncovered. On sparse covers where most rows have a unique variable that
excludes every other member, the walk favors that variable and delays
penalty increases. `paired_walk` treats bits that always occur together as one
four-valued variable and updates only the affected forbidden tuples.
Pairs must be adjacent within each clause. Their order during search
comes from the clauses, so renumbering variables preserves the walk.
Disable them with `WASSAT_COVER_WALK=0` or `WASSAT_PAIRED_WALK=0`.

The circular labeling search reads both ordinary and compact DIMACS arrays.
It reconstructs the distance graph from implications and exclusions, tries
a bipartite ordering, then anneals permutations with the same swap kernel
used for linear labels. For large separation requirements, workers can
color high-degree neighborhoods or solve a smaller circular coloring
problem and spread the colors over arcs. A relaxed placement can put
several vertices in one position. Sorting the vertices restores a
permutation before swap search. `WASSAT_CYCLIC_WALK=0` disables the lane.
In unrestricted fast mode, `cyclic_bound` can prove that a clique, an
even-distance neighborhood or a forced class of a four-coloring exceeds
its available positions. Each proof checks the original row constraints
and the required distance edges. Use `WASSAT_CYCLIC_BOUND=0` to skip
these checks or `WASSAT_CYCLIC_QUARTERS=0` to skip the four-color test.

`windmill_order` searches for allowable sequences by tracking the order
of points through successive block reversals. For threefold symmetry,
identifying two points also identifies their rotated images. The search
undoes these identifications on backtracking. For sequences requiring
intersections two rows apart, a second search joins forced chains into
point trajectories. It discards trajectories that leave a chain with
no compatible choice, then chooses a cover where no pair crosses twice.
Set `WASSAT_WINDMILL_ORDER=0`
to skip this search or `WASSAT_WINDMILL=0` to skip both windmill searches.

`fault_schedule` infers a repeated network of six-state automata and
extracts the observable events from selector windows. It searches for
faults whose neighborhoods explain each alarm once, then propagates
the schedule through the original constraints. `WASSAT_FAULT_SCHEDULE=0`
disables it.

For a split multiplier with numbered gates, `split_product` temporarily
frees an intermediate word to recover the target from a change in the
product. When the input bits have been reordered, it can also probe the
two half-sum adders. Toggling one bit or a pair that generates a carry
recovers the bit weights. The solver relaxes just the adder clauses,
corrects the product and tries factors on the intact circuit. Disable multiplier
searches with `WASSAT_MULTIPLIER=0`. For comparisons of 32-bit sums of
characters, `word_sum` estimates each character's contribution by
evaluating several inputs in parallel and matches two groups of three
characters. `WASSAT_WORD_SUM=0` disables this search.

Three more circuit checks run in unrestricted fast mode. `square_residue`
reduces adder equations to a square congruence and proves the target
is a nonresidue. `signed_product` checks a signed overflow comparison
by verifying the product coefficients and the leading-bit test.
`word_closure` extracts a set of required 12-bit words and checks
whether any initial value can generate all of them under a relaxation
of the transition rules. Each check has a separate disable switch,
`WASSAT_SQUARE_RESIDUE=0`, `WASSAT_SIGNED_PRODUCT=0` and
`WASSAT_WORD_CLOSURE=0`, respectively. The [coverage report](docs/sc2026-coverage.md)
includes independent checks for the three arguments.

Three searches propose SAT models in both fast and proof modes.
`unit_orbits` recovers a group multiplication table from parity circuits,
`discrepancy` chooses prime signs for a multiplicative sequence and
`brent` searches for a binary matrix multiplication algorithm. Each
replays the original clauses and falls back if the proposal fails. A
positive conflict limit skips them. To disable one, set
`WASSAT_UNIT_ORBITS=0`, `WASSAT_DISCREPANCY=0` or `WASSAT_BRENT=0`.

For reduced SHA-1 circuits with a free input block, `word_columns`
works backward from the running state to the message words. It solves
the middle bit positions first, then handles the two ends together
where rotations wrap around. Set `WASSAT_WORD_COLUMNS=0` to skip this
search. All of these proposals require a satisfying assignment to the
original clauses.

For layered squares, `layered_triples` reads unary labels from the
indicator gates. It tries permutations of labels on each axis and
solves an exact cover for the cell labels shared across layers. The
cover uses each unordered triple exactly once. For fixed outer rings
it enumerates interior axis placements and chooses the apex labels as
part of the exact cover. Set
`WASSAT_LAYERED_TRIPLES=0` to disable this search.

For tours with paired direction variables, `cycle_frontier` uses a
breadth-first vertex ordering and tracks the endpoints of partial
paths on up to 15 crossing edges. It rejects premature cycles, tries
both tour orientations and checks the counter constraints against the
original CNF. This model search runs in unbudgeted fast mode with
`WASSAT_LONG_SEARCH=1` for up to 30 seconds. Set
`WASSAT_CYCLE_FRONTIER=0` to disable it.

Several searches reconstruct variables from the clauses. Binary tensor
decomposition shares rank-one corrections across matrix slices. Quasigroup
search fills the multiplication table in orbits under a cyclic permutation.
Social golfer search rotates a single partition and relabels players to
match two fixed rounds. Disable individual searches with
`WASSAT_TENSOR_RANK=0`, `WASSAT_QUASIGROUP=0` or `WASSAT_SOCIAL_GOLFER=0`.

Course scheduling recovers days, consecutive periods and shared resources
from the timetable clauses. For schedules without room choices it fits
courses into one or two blocks, rescheduling any that get displaced.
In fast mode, Wassat can also prove that a set of courses requires more
periods than its teachers can cover. It checks the teaching requirements
and exclusions by unit propagation on the original clauses.
Union circuit synthesis builds all the sets
with one missing input by recursively pairing smaller sets. For exact
covers where each choice meets three requirements, a local search replaces
conflicting triples until each row is covered once. Their switches are
`WASSAT_COURSE_BLOCKS=0`, `WASSAT_UNION_CIRCUIT=0` and `WASSAT_TRIPLE_COVER=0`.

These searches propagate their proposed choices and solve any remaining
binary clauses. Later propagation passes can skip clauses already satisfied
by fixed values. Only a model that passes replay against every original
clause can answer SAT. A miss leaves the formula undecided.

To fetch and verify the full SC2026 main track, run these commands from
the repository root. The download is about 2.2 GB compressed. Keep the
expanded formulas and published scores together under the ignored build
directory. A second fetch reuses completed files.

```sh
export SATBENCH_2026="$PWD/build/benchmarks/sc2026/main"
export SC2026_CACHE="$PWD/build/benchmarks/sc2026/metadata"
harness=bits/tungsten-wassat/benchmarks/sc2026.py
python3 "$harness" fetch --all
python3 "$harness" verify --deep
python3 "$harness" audit
```

`audit` checks the recorded runs and verdicts in the
[coverage report](docs/sc2026-coverage.md) against the published IDs.
It reads the CSV files and does not run solvers or proof checkers.

For one binary, one configuration and one timed attempt per input, see
the [DIMACS-only run](docs/sc2026-no-hints.md). Its harness records
the executable and settings digests and the absence of scheduling hints
separately from the earlier cumulative results.

To recheck the 84 formulas previously targeted by stored assignments,
pass `--cohort bits/tungsten-wassat/docs/sc2026-retired.csv` to `run`.
The harness matches the full GBD IDs and reports missing files before
starting the run. The [retirement report](docs/assignment-retirement.md)
also gives commands for generated and renumbered inputs.

Deep verification streams each formula, checks its DIMACS counts and
literal ranges, and recomputes the GBD identifier from the clause tokens.
To compare experimental greedy seeding on and off, use a release binary
and a common time limit. Both configurations enable grouped cover.

```sh
python3 "$harness" run --compare-backdoors --timeout 60 > "$SC2026_CACHE/backdoors.csv"
python3 "$harness" compare "$SC2026_CACHE/backdoors.csv"
```

The harness rotates the order per instance. It reports solved counts, wrong
answers, mean PAR-2, and gains and losses relative to the run without the greedy dive.
Each configuration has its own solver ID in the CSV. SAT models are checked
against the input. Fast UNSAT results count only when they agree with a
verified published verdict. An unresolved UNSAT claim incurs the same
penalty as a timeout, twice the time limit.
The [original SC2026 comparison](docs/sc2026-seeds-2026-12-12.md)
measures the contribution of the stored assignments and describes the
first six removals. To check generated formulas, shuffle solved grids
and renumber representative former lookup cases,
run the following from the repository root with a release build.

```sh
python3 bits/tungsten-wassat/benchmarks/grouped_cover_test.py --generated
python3 bits/tungsten-wassat/benchmarks/grouped_cover_test.py --seeds 17 31 101 --timeout 5
python3 bits/tungsten-wassat/benchmarks/model_proposal_test.py
python3 bits/tungsten-wassat/benchmarks/assignment_regression_test.py
```

The subgraph-isomorphism lane (`lib/sgi.w`) reads the direct encoding with
one variable per (pattern vertex, host vertex) over 30 host vertices and
decides it by an exact graph search, after checking that every restriction
the search uses has its clause. It was admitted for 22 pattern vertices
only; it now takes 4 to 22 (SGI_30_60_20_50_3-dir, 20 pattern vertices: about
a second, undecided by every solver here in a minute).
`benchmarks/sgi_test.py` compares it with a reference solver on random and
damaged formulas.

The rectangle-coloring certificate (`lib/rectangle_bound.w`: color a grid so
that no rectangle has four corners of one color) recognized square grids
only. It now reads R x C grids too and counts along rows and along columns:
a line of L cells holds a minimum number of same-colored pairs, and each
(pair of positions, color) can serve one line. 289-unsat-13x32 of SAT
Competition 2026 (13 x 32, four colors: 480 pairs needed, 312 available) is
refuted in 0.3 s.

Another recognizer accepts only a complete, topologically ordered 32-bit
xorshift/fold circuit: variables 1--32 are its sole inputs, every later
variable has the expected XOR/AND/OR definition, and exactly one accumulator
word is pinned by trailing units. Wassat reconstructs the exact sequence of
word XORs and ripple additions, then partitions the bounded 2^32 input
domain across native workers. Linear elimination groups 256 inputs at a
time that agree in the low bit of every state and in the XOR of their
second bits. This fixes all carries into bit one, so the first candidate
can rule out a whole group by its two lowest output bits. Surviving groups
share a table of state differences computed from the circuit. A preimage
is replayed through every gate and checked against the original CNF.
Domain exhaustion publishes no verdict.

Additional model-only lanes recognize canonical fixed-width Fermat circuits;
the public 4--60-bit sum-of-three-cubes layout, under a strict operand,
eight-bit cube-anchor, and pinned-result signature; Bryant-style 8--36-bit
Minimum Disagreement Parity samples with their exact unary error counter;
synchronizing automata; edge-matching grids; and the compact 5x5
sliding-puzzle transition encoding. A further strict lane reconstructs compact
guarded-transition encodings for Stedman and Erin triples and searches their
induced Hamiltonian cycle. Two clean-room lanes construct Gardam's published
21-term Hantzsche--Wendt group-ring unit from the group law, and recover
distance-pruned knight-tour position/square supports before generating a tour.
Wassat also recognizes the signed successor-matrix knight encoding, propagates
partially pinned Stedman calls, and recovers comparison constants in wide
SAT-X cube circuits. The earlier cube search covers non-negative roots below
2048. Its triangle-free Ramsey bound checks degree counts and
enumerates the remaining neighborhoods on 18 vertices.
[SC2025 measurements and derivations](docs/sc2025-stedman-argumentation-2026-11-18.md)
The lanes otherwise use bounded arithmetic, information-set decoding, or
combinatorial search, then construct or complete a Boolean assignment. A
structural miss or exhausted bound falls through; a hit is still published
only after the complete model satisfies the original DIMACS.
The MDP recognizer follows Randal E. Bryant's MIT-licensed public generator;
the complete license is retained in
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

Every SAT model is reconstructed after preprocessing and checked against the
original formula before it is printed.

For Summle puzzles, Wassat recovers the numbers and target from the CNF,
searches expressions over disjoint input occurrences, then completes and checks
the Boolean model. The SC2025 instance reaches 8638 in six operations.
[Measurements and witness](docs/summle-2026-11-18.md)

Wassat can also recover compact domains from binary-clause components and
signed one-hot domains from disjoint choice rows. It turns each two-domain
clause into a table of forbidden value pairs and checks the resulting model
against the input. [SC2025 random-CSP measurements](docs/compact-domains-2026-11-18.md)

`wassat certify input.cnf --veripb proof.pbp` can export a cutting-planes
refutation when the choice clauses require more mutually exclusive allocations
than there are colors, including when each row names its colors in a different
order. It can also certify a [teacher capacity shortage](docs/sc2025-long.md#two-newly-certified-unsat-inputs),
an odd-charge component of XOR equations with even
incidence for every variable, or a contradiction propagated through locally
proved implications. The command returns 20 with a certificate or 0 with
`s UNKNOWN` when recognition misses. Use `veripb --cnf input.cnf proof.pbp`
to check the certificate against the original formula.
[Capacity results](docs/polynomial-clique-capacity-certificate-2026-11-17.md) ·
[Parity results](docs/parity-certificates-2026-11-18.md) ·
[Local induction results](docs/local-induction-2026-11-18.md) ·
[Competition measurements and research comparisons](docs/sc2025-specialists-2026-11-18.md)

Exit codes follow the SAT Competition convention, so a competition harness can
score a run without parsing its output: **10** for `s SATISFIABLE`, **20** for
`s UNSATISFIABLE`, **0** for anything else that is not an error (`s UNKNOWN`,
`help`, `version`), and **1** for a usage or input error. Every verdict path
obeys it — the serial solve, the scout, lucky, local-search and raw-kernel
race arms, a preprocessing refutation, `sls`, and both halves of `portfolio`.

## Input and artifact safety

The CLI accepts strict DIMACS CNF. It rejects malformed or duplicate headers,
wrong clause counts, unterminated clauses, non-integer tokens, overflowing
counts and literals, out-of-range variables, and native XNF/XOR syntax.

For mappings from 16 MiB to just under 2 GiB, up to twelve workers can
scan plain DIMACS with one clause per line. The first pass counts literals
and clauses independently in each chunk. The second fills disjoint slices
of the exact sizes found. Comments, unusual whitespace, split clauses and
syntax errors go through the general scanner. Use `--sequential` or
`WASSAT_PARALLEL_PARSE=0` to use that scanner throughout.

Before publishing SAT, Wassat checks the assignment against the original
clauses. It removes auxiliary variables and reconstructs OR and XOR pairs
by setting the even member of each pair false.

### DIMACS with XOR clauses

Use the explicit converter for CryptoMiniSat-style parity input:

```sh
wassat convert tensor.xcnf --out tensor.cnf
wassat tensor.cnf --proof tensor.wrat
wrat tensor.cnf tensor.wrat
```

The input header remains `p cnf V C`; `C` counts both ordinary and XOR
clauses. `x1 -2 3 0` and `x 1 -2 3 0` mean that the XOR of those signed
literals is true. Duplicate variables cancel, negative literals toggle the
parity, and a linear-size Tseitin chain introduces fresh variables after `V`.
Original variable IDs are preserved. `--out -` writes the expanded CNF to stdout.
The converter checks the whole input before atomically replacing its output,
and rejects output aliases of the source.

This is an interchange format, **not native Gaussian-elimination support**.
Solve and check refutations against the emitted CNF. A proof for that CNF must
not be handed to WRAT together with the unexpanded XOR input. General XNF and
OPB/pseudo-Boolean input are not supported by this converter.

Wassat checks both certificate paths for aliases of the input and each
other before clearing stale certificates. This includes symlinks, hardlinks,
and new names that differ only in case or Unicode spelling on filesystems
that treat those names as equal. Search writes to a unique temporary file
beside each destination. Wassat flushes and renames a completed UNSAT proof,
then flushes its parent directory. SAT, UNKNOWN, and malformed input leave
no final proof.

Proofs written to `-` go to stdout; status and model text then go to stderr so
the proof stream stays standalone.

## Proofs

- `--proof` emits WRAT with a `wrat 1` header.
- `--lrat` emits the same hinted body without the WRAT header.
- `--drat` emits plain DRAT, compressed with gzip for a file ending in `.gz`.
- Requesting WRAT/LRAT and DRAT together emits both streams in lockstep.

Hinted search steps record antecedents from the first-UIP conflict cone in
dependency order. Hinted preprocessing additions carry their own RUP chains.
Deletions use clause IDs in the hinted stream and literal content in DRAT.

`WASSAT_MODEL_REPAIR=1` enables an experimental root pass in the plain
DRAT preprocessor, including the preprocessed proof workers in `compete`.
For a candidate literal L, flipping L to true can only break clauses of
the form (¬L ∨ D). For each one, Wassat assumes ¬L and falsifies D.
If every check produces a propagation conflict, every model with L false
already satisfies all those tails. Wassat writes L as a RAT unit, commits
it and propagates before trying the next candidate. A model with L true
still satisfies the original formula. The pass skips frozen inputs, raw
search and hinted or dual output.

The pass tries up to 4,096 polarities, prioritizing those that satisfy
many clauses per clause at risk. It checks its work budget between
propagations, targeting half the remaining light budget or 64 million
ticks, whichever is smaller. `WASSAT_PROFILE=1` reports the number tried
and committed. Use a RAT-capable checker such as `drat-trim -f` to check
every addition, including steps outside the final proof core.

A `--drat` search writes every clause it drops in a database reduction as a
deletion (except clauses that are still the reason of an assignment), then
reclaims their arena space, so neither the solver nor the checker carries
the dead clauses. Preprocessing and search flush complete lines in
roughly 1 MiB buffers. For gzip output each buffer becomes a separate
gzip member. Decoding the concatenation reproduces the original DRAT
bytes, including the final empty clause. On AProVE07-21 deletion logging
took the proof from
1.37M additions with 14.8k deletions (drat-trim: 470 s) to 0.93M additions
with 0.91M deletions (drat-trim: 15 s), and peak memory from 1.7 GB to 51 MB.

The trimmer validates the entire hinted grammar before pruning:

```sh
wassat trim full.wrat --out core.wrat
wassat trim full.wrat --out core.wrat --drat core.drat
```

It rejects malformed headers, IDs, terminators, duplicate additions, and
forward derived-step citations. Its output is still untrusted and should be
checked independently.

Clause-label sidecars can narrate a trimmed core:

```sh
wassat explain core.wrat --labels problem.labels
```

Each nonblank labels line must be `<positive-clause-id><tab><label>`. Missing,
zero, malformed, and duplicate IDs are errors.

## Portfolio

Proof mode preprocesses once, starts isolated worker processes over one reduced
artifact, and atomically stream-splices the winning proof onto the
preprocessing prefix:

```sh
wassat portfolio problem.cnf --proof out.wrat
wassat portfolio problem.cnf --proof out.wrat --timeout-ms 60000
wassat portfolio problem.cnf --proof out.wrat --dir /path/to/work-parent
```

The default deadline is 300,000 ms. A deadline returns `s UNKNOWN`, terminates
workers, removes partial proofs, and cleans the unique run directory.

Trusted portfolio mode uses in-process CDCL arms with learned-clause sharing:

```sh
wassat portfolio problem.cnf --fast --threads 4
wassat portfolio problem.cnf --fast --threads 4 --timeout-ms 60000
wassat portfolio problem.cnf --fast --threads 4 --no-share
wassat portfolio problem.cnf --fast --threads 4 --gpu
```

When preprocessing eliminates a variable, the portfolio skips any pruning
clause that mentions it. The variable gets its value during reconstruction.

Fast portfolio mode runs without a deadline unless given `--timeout-ms`.
Cancellation is cooperative. The coordinator joins all threads before it
returns, and the optional GPU arm checks the deadline between dispatches.
The GPU arm returns models only and is therefore available only with `--fast`.

For experiments with the automatic multi-arm race in a regular `--fast`
solve, set `WASSAT_ROUND1` to a positive conflict count and
`WASSAT_RACE_TRACE=1` to report per-round propagation work and shared-clause
traffic on stderr. `WASSAT_REWARD=5` scores raw arms by propagations per
tick of watch-list work. The default scoring policy is unchanged.

## Stochastic local search

The standalone CCAnr-family engine returns SAT or UNKNOWN, never UNSAT:

```sh
wassat sls problem.cnf --flips 10000000 --seed 1
wassat sls problem.cnf --flips 10000000 --seed 1 --pre
wassat sls problem.cnf --gpu --flips 10000000 --seed 1 \
  --walkers 256 --noise 48
```

`--walkers` and `--noise` are rejected without `--gpu`. The GPU executes the
exact requested flip bound, including a final partial dispatch and zero flips.
Every reported model passes the original-formula check.

Fast mode also races a CPU SLS specialist when the parsed task fits its
resident-memory policy. The ordinary ceiling is 256 MiB to protect the CDCL
arms from allocator and memory-bandwidth interference. A bounded automatic
exception keeps the specialist on dense few-variable kernels up to 288 MiB;
this is formula inspection, not a user-selected solver mode.

## Library API

```tungsten
use wassat

formula = wassat_parse_cnf(read_file("problem.cnf"))
solver = Wassat.new(
  formula["nvars"], formula["clauses"], WASSAT_PROOF_DRAT
)

result = solver.solve_budget(10000)
result = solver.solve_budget(10000) if result["status"] == 0
result = solver.solve_budget(0) if result["status"] == 0
```

Status is `1` for SAT, `-1` for UNSAT, and `0` for UNKNOWN. A positive budget
means additional conflicts for that call. Continuation preserves learned
clauses, activities, restarts, reductions, and the hidden proof prefix.

`solve_assuming` and `solve_assuming_budget` implement fresh MiniSat-style
queries over one learned database. UNSAT-under-assumptions includes a failed
assumption core. Zero and out-of-range literals are rejected before solver
arrays are accessed. When preprocessing is used, assumed variables must be
frozen before preprocessing or survive it unchanged:

```tungsten
pre = WassatPreprocess.new(nvars, clauses, WASSAT_PROOF_NONE)
pre.freeze(variable)
artifact = pre.run
wassat_check_assumptions(artifact, assumptions)
```

Internal typed-array access in hot propagation and analysis loops remains
unchecked for performance; public assumption and phase-seeding boundaries
validate their literals.

### Optional finite algebra obligations

`lib/algebra_certificate.w` is an opt-in bridge for arithmetic algorithms that
have already reduced a finite obligation to Boolean clauses. It supplies
`WassatFiniteBooleanProblem`, including linear-parity helpers, and proves an
entailed clause by running Wassat on its negation and replaying the resulting
WRAT proof through the independent `tungsten-wrat` checker.

```tungsten
use bits/tungsten-wassat/lib/algebra_certificate

problem = WassatFiniteBooleanProblem.new([:x, :y, :z])
problem.add_equations([[1, 1, 0], [0, 1, 1]], [0, 0])
x = problem.variable(:x)
z = problem.variable(:z)
certificate = problem.certify_clause([-x, z])
<< certificate.verified?
```

The certificate establishes only the exported Boolean consequence. The
arithmetic layer must separately certify that its number-field, local-image,
Galois-action, or Selmer data was encoded correctly. The bridge is therefore
not loaded by either `use wassat` or `use algebra`, and a WRAT refutation alone
is never presented as a descent or rank certificate.

## Verification and benchmarks

Competition-facing build/run wrappers, source-only staging, strict SAT-model
checks, and the DRAT-to-`cake_lpr` preflight are maintained in
[`competition/`](competition/README.md). The Main entrypoint writes ASCII DRAT
to the required `proof.out`; the Parallel entrypoint runs the trusted adaptive
fast path, including shared-memory races when the formula policy selects them.

The maintained system-description source is
[`docs/satcomp-system-description.md`](docs/satcomp-system-description.md).
Render its revision and line-count placeholders into the one- or two-page PDF
with:

```sh
python3 bits/tungsten-wassat/benchmarks/render_system_description.py
```

Formula-router experiments use paired same-binary interventions rather than
passive portfolio winners. The collector strips ambient `WASSAT_*` settings,
interleaves policies, verifies SAT models, records all repetitions, and assigns
families to deterministic disjoint splits. The labeler emits signed PAR-2
utility, and the compiled Koala trainer compares shallow trees, a small random
forest, linear SVC, logistic regression, and pure-L2 ElasticNet. Its pinned
31-feature ABI includes bounded exact-one coverage, binary occurrence-graph
sketches, and variable-occurrence concentration. It exports a standalone
Tungsten tree only when validation beats the conservative baseline:

```sh
python3 bits/tungsten-wassat/benchmarks/router_dataset.py \
  --dir /path/to/sc2026 --solver /path/to/wassat --out /tmp/router.jsonl \
  --policy sls_off:WASSAT_SLS_FLIPS=0 --policy baseline \
  --verdict sat --timeout 2 --reps 3
python3 bits/tungsten-wassat/benchmarks/router_labels.py /tmp/router.jsonl \
  --baseline sls_off --treatment baseline --out /tmp/router.csv
bin/tungsten -o /tmp/train-router \
  bits/tungsten-wassat/benchmarks/train_router.w
/tmp/train-router /tmp/router.csv /tmp/generated_router.w
```

The environment policies above are internal measurement interventions, not
solver modes. A failed export gate leaves the runtime policy unchanged.

The default repository spec gate builds a fresh Wassat CLI and runs all Wassat
specs, including the native parser, process portfolio, deadlines, atomic proof
publishing, randomized continuation agreement, compiled CLI smoke tests
(version/help, SAT models, WRAT/DRAT certificates, stdout proofs, malformed
input, the aggregate conflict budget), and independent proof replay. The
independent `tungsten-wrat` checker spec runs in the same gate:

```sh
scripts/test-specs.sh
```

The differential test checks small formulas by exhaustive search. It runs
ordinary and portfolio solves in both fast and proof modes, checks every
model against the original formula, and replays each UNSAT certificate with
`tungsten-wrat`. The fixed cases cover preprocessing, renumbering, clause and
literal reordering, polarity reversal, OR and XOR expansion, and guarded
capacity proofs with a satisfiable one-clause deletion. Set
`SMALL_CASES` to vary the number of additional random formulas (default 64).
`CASES=0` runs these checks offline. Positive values add comparisons with
CaDiCaL on larger formulas.

```sh
CASES=0 python3 bits/tungsten-wassat/benchmarks/differential.py
CASES=300 WASSAT=/path/to/wassat WRAT=/path/to/wrat \
  CADICAL=/path/to/cadical python3 bits/tungsten-wassat/benchmarks/differential.py
```

The Kissat search profile has its own differential. It forces the profile
onto every arm, compresses its schedule so that short searches switch modes,
reduce above the root and vivify many times, and checks the threaded race,
the sequential pipeline and the DRAT path (proofs through `tungsten-wrat`)
against CaDiCaL:

```sh
CASES=60 WASSAT=/path/to/wassat WRAT=/path/to/wrat \
  python3 bits/tungsten-wassat/benchmarks/kissat_search_test.py
```

`benchmarks/prop_bench.w` runs one solver on one thread. Choose the input
as written (`raw`), a race arm (`light`, `heavy`) or the prepared search
after the raw scout (`staged`). In the [staged comparison](docs/sc2026-coverage.md#measuring-the-search)
the benchmark skips the scout and applies the budget to CDCL alone.
Limits can be conflicts, wall time or ticks. A tick is a unit of
propagation work (one per dequeued literal, one per eight watch or binary
entries scanned, one per long clause opened), so a tick limit gives the same
answer on a loaded machine as on an idle one:

```sh
bin/tungsten compile bits/tungsten-wassat/benchmarks/prop_bench.w \
  --out /tmp/prop-bench --release --lto --fast
/tmp/prop-bench problem.cnf 0 0 heavy 600      # 600 million ticks
WASSAT_KSEARCH=1 /tmp/prop-bench problem.cnf 0 0 heavy 600
```

The portable performance corpus is generated locally:

```sh
python3 bits/tungsten-wassat/benchmarks/gen_instances.py /tmp/satbench
BENCH=/tmp/satbench WASSAT=/path/to/wassat \
  python3 bits/tungsten-wassat/benchmarks/reference.py
```

Set `SATLIB_ROOT` to add the optional SATLIB parity families. Set `LR5_37`
and/or `LR5_41` to add frontier instances.  The suite always materializes
three pinned LRC(13) Goddyn--Wong terminal-lift CNFs (p=181, 223, 281) under
`/tmp`, checks their SHA-256 digests, and requires their known UNSAT verdicts.
When the official 2026 corpus is present, the dedicated xorshift lane checks
all eleven emitted models against the original DIMACS:

```sh
SATBENCH_2026=/path/to/2026-main WASSAT=/path/to/wassat \
  XORSHIFT_BUDGET=30 python3 bits/tungsten-wassat/benchmarks/reference.py
```
They exercise a structured certificate workload; they do not constitute an
LRC(13) proof.  No benchmark script assumes a specific checkout path.

## Current limits

Wassat supports incremental solving through assumption literals
(`solve_assuming` / `solve_assuming_budget`) over one persistent learned
database, with a failed-assumption core on UNSAT; it does not support
incremental clause addition/removal, nor native XOR/XNF input syntax. The
trusted fast path does recognize bounded CNF-rendered parity subsystems:
Gaussian elimination can refute an inconsistent subset or back-substitute a
candidate model, but SAT is published only after checking every original
clause. Proof portfolio workers do not share learned clauses, by design; the shared threaded
portfolio is trusted-only (`--fast`), and the implicit raw-kernel thread race
is enabled only after passing sustained fixed-capacity stress. GPU local
search currently uses Metal and is model-only.
