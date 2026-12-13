# SC2026 trajectories, word columns and layered triples

Wassat solved **75 of 84** former assignment lookups in one two-second
run. It retained all 52 baseline solves and added **23 of the remaining
32**. The [84-case comparison](sc2026-arcs.csv) records the full GBD
identifier, time and result for every input.

Three searches extend the [71-case crossing run](sc2026-crossings.md).
Each starts from the input clauses, generates a proposal and checks a
completed assignment against the entire input. They make no UNSAT claims.

## What changed

### Intersections two steps apart

The 51- and 61-point allowable sequences require a common point between lines
two steps apart as well as between consecutive lines. Both requirements
link positions within the reversed blocks. For a proposed sequence of
directions, [the trajectory search](../lib/windmill_tracks.w) joins
those positions into chains, then enumerates ways to link chains into
the path of one point through a half-turn.

Each chain must appear exactly once. Two paths are compatible only if
their order can change at most once. If they share a row, the change
must take place there. The cover can drop an outer pair or join central
positions to produce different block sizes. A counter decoded from the
input bounds how many blocks may have odd size. The solver tries cuts
and orientations of the resulting cycle against the column exclusions.

### Word columns

The arithmetic circuit in `001` has 23 rounds and 16 free input words.
The [word search](../lib/word_columns.w) fills the unconstrained output
bits and proposes intermediate states. Subtracting the other terms of
each round recovers its message word, leaving seven word expansion
equations. The solver chooses the low five bits of intermediate sums
to prevent a borrow across the rotation boundary. It then solves the
middle bit positions in descending round order and joins the high and
low positions that wrap around. A separate forward evaluation in
[the spec](../spec/word_columns_spec.w) checks 17 through 23 rounds.

### Layered squares

The beginning of `bp5_CSO.normalised` defines indicators on triples of
unary labels. Their occurrence counts reveal squares of sides 9, 7, 5,
3 and 1. They contain 165 cell occurrences in total, exactly the number
of unordered triples with repetition on nine labels.

The [design search](../lib/layered_triples.w) shuffles the row and
column labels of each square. A repeated pair within a cell rules out
all labels for that cell. For surviving placements, a dancing links
search chooses one label per cell shared by every layer that contains
it, covering each possible triple once. The solver orients the axes
to satisfy reflection constraints. Unit propagation reduces the large
set of gates to a small residual formula solved by bounded CDCL.

Both larger synthetic designs with seven and nine labels passed
independent replay with variable permutations from seeds 19 and 71.

## Two seconds per input

The 84 cases are fixed by the [retired cohort](sc2026-retired.csv).
Each row is a complete release run with independent SAT replay.
A timeout costs four seconds in PAR-2. The comparison starts at
[52 of 84](sc2026-blocks.md), before the crossing searches.

| Build | Replayed / 84 | Gains | Missed previous solves | PAR-2 (s) |
| --- | ---: | ---: | ---: | ---: |
| Previous | 52 | 0 | 0 | 1.8488 |
| Crossing, coloring, circuit and fault searches | 71 | 19 | 0 | 1.0067 |
| Added trajectories | 70 | 20 | 2 | 1.0778 |
| Trajectories repeat | 70 | 20 | 2 | 1.0719 |
| Added word columns | 71 | 21 | 2 | 1.1310 |
| Word columns repeat | 72 | 21 | 1 | 0.9715 |
| [Added layered triples](sc2026-layers.csv) | 74 | 22 | 0 | 0.8678 |
| Extended trajectories during main-track run | 72 | 23 | 3 | 1.0888 |
| [Extended trajectories, standalone](sc2026-arcs.csv) | 75 | 23 | 0 | 0.8647 |

All three new models passed replay on the original inputs. In the
74-case run, `001` took 0.045 seconds, `as-p51-l19-o8-II-568` took
0.305 seconds and `bp5_CSO.normalised` took 0.581 seconds. Runtimes
vary on the shared machine. The earlier runs intermittently missed
`ntil-90d-46`, a common-net case, a linear antibandwidth case and
`vdw_4_8_n145`. The first direct test of the layered solver also
timed out during concurrent work.

Ten inputs timed out in the 74-case run. Five are `ntil-90d` grids of
sizes 41, 43, 45, 47 and 48. Four are station packings `54-138766`,
`55-140792`, `59-134241` and `60-135969`. The last is
`as-p61-l22-o8-II-568`. A search timeout leaves the answer unknown.

## Extending the trajectory search

The number of direction changes in a half-turn must be odd. For an
even number of rows, Wassat now tries two consecutive repeats at the
start before it tries isolated repeats. For each proposed trajectory,
every chain it leaves uncovered must have a disjoint trajectory that
respects the crossing order and the two budgets. Removing unsupported
trajectories can invalidate other choices, so the search repeats this
test until the list stops shrinking.

On the 61-point input the filter reduced 8,750 choices to 577. The
release found a cover in 13,252 nodes and replayed the full CNF in
two focused runs with solver times of 0.259 and 0.255 seconds.
Both sizes passed the two variable permutations below. They also
passed replay in proof and DRAT modes. A one-conflict limit returned
unknown on each input.

The first 84-case run with the extension missed a common-net input
and grids 40 and 46. The standalone repeat retained all earlier
solutions. It took 0.119 seconds on the 51-point input and 0.267 on
the 61-point input. The five grids and four station packings listed
above timed out in that run. [Longer searches](sc2026-exchanges.md)
subsequently solved all nine.

## Main track at two seconds

The [400-input comparison](sc2026-arcs-main.csv) pairs the extended
trajectory release with the earlier 52-case release. It gained 28 and
lost two compared with the earlier full run. The [layered triples
run](sc2026-layers-main.csv) predates the change for the 61-point case
and gained 26 and lost five. The times include startup. Replay and
subsequent checks are outside the two-second budget.

| Build | Replayed SAT | Matched UNSAT | Scored / 400 | Unverified UNSAT | Timeouts | PAR-2 (s) | Former lookups / 84 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Previous | 155 | 117 | 272 | 14 | 114 | 1.5431 | 51 |
| Added layered triples | 175 | 118 | 293 | 14 | 93 | 1.3652 | 73 |
| Extended trajectories | 181 | 117 | 298 | 14 | 88 | 1.2870 | 75 |

The 14 UNSAT answers without published verdicts match the same 14
[checked independently](sc2026-crossings.md). Including those checks
accounts for 307 decisions in the second run and 312 in the third.
The third run solved all 75 cases from the standalone run. Its two
losses were `7` and `ER_500_50_1.af`, previously solved in 1.505 and
1.766 seconds. The second run missed `ntil-90d-46`. The machine was
shared during both runs. A separate size-46 profiling process used
several cores during part of the third run. Near-limit times vary.

## Reproduction

Use the [same release build and verified corpus](sc2026-crossings.md#reproduction).
The two-second comparison includes solver startup and excludes the
independent replay. Omit `--cohort` for the full run. The following
commands run from the repository root.

```sh
bit=bits/tungsten-wassat
corpus=build/benchmarks/sc2026/main
export SC2026_CACHE=build/benchmarks/sc2026/metadata
bin/tungsten compile "$bit/bin/wassat.w" --out "$bit/bin/wassat" --release --lto --fast
python3 "$bit/benchmarks/sc2026.py" run --dir "$corpus" \
  --solver "$bit/bin/wassat" --solverid wassat-arcs --timeout 2 \
  --cohort "$bit/docs/sc2026-retired.csv"
for seed in 19 71
do
  python3 "$bit/benchmarks/assignment_regression_test.py" --dir "$corpus" \
    --seed "$seed" --timeout 2 --cases 001 as-p51-l19-o8-II-568 \
    as-p61-l22-o8-II-568 bp5_CSO.normalised
done
```

The arithmetic circuit decoder uses word numbering, so its test permutes
clauses and literals. The other decoders use the order of the gates.
Their tests shuffle literals, rename variables and map the model back to
the original numbering.
