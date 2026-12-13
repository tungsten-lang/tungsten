# SC2026 crossings, coloring, circuits and fault diagnosis

Wassat solved **71 of 84 former assignment lookups** in one run with a
two-second limit per input. That retains the [previous 52](sc2026-blocks.md)
and adds **19 of the remaining 32**. The benchmark harness replayed every
SAT model against the input clauses. Mean PAR-2 fell from 1.849 to 1.007
seconds. The [84-case comparison](sc2026-crossings.csv) includes every
input, keyed by the full GBD identifier.

## What solved the 19 cases

| Algorithm | Gains | Inputs |
| --- | ---: | --- |
| Median crossing search | 13 | Allowable sequences on 31, 41, 43, 75, 81, 87, 93, 99, 111, 123 (two), 141 and 153 points |
| Circular coloring and order refinement | 2 | `cabp-P-can__445.mtx.rnd-k96` and `cabp-X-can__715.mtx.rnd-k118` |
| Grouped cover repair | 1 | `ntil-90d-44` |
| Split product recovery | 1 | `Circuit_multiplier36` |
| Modular sum search | 1 | `bench_1277.smt2` |
| Fault scheduling | 1 | `ACG-20-10p1` |

**Median crossings.** A block reversal through the median may only
exchange pairs that have yet to cross. The search tracks the order of
points and brings unused points into the block nearest first. It cuts off
a branch if the remaining reversals cannot transfer enough points between
sides. For rotational symmetry, a rollback union-find propagates equalities
between slots to their images in the other sectors. A topological ordering
of the points respects the input's column exclusions. Propagation and
bounded CDCL complete the model.

**Circular labeling.** A compressed coloring problem places vertices on
arcs of a smaller circle. A second strategy colors neighborhoods around
high-degree vertices. The search can temporarily let positions coincide,
then sort the vertices into a permutation and refine it with swaps.

**Grid repair.** A partial cover with many choices left can be more
promising than a deeper one with almost none. One worker adds the
integer logarithms of the remaining domain sizes to its depth score.
It prefers moves that rule out fewer options.

**Arithmetic circuits.** In a split multiplier, temporarily freeing the
wires into the final adder lets Wassat solve a simpler circuit. It fixes
those inputs and evaluates the original prefix. The change in the
intermediate word, shifted to its bit position, gives a candidate product.
Wassat tests its factors against the intact circuit. In the modular sum
search, parallel evaluations measure the effect of incrementing each
character. A meet-in-the-middle search matches two groups of three
characters. The circuit checks the matches even when some gates are
nonlinear.

**Fault diagnosis.** Repeated six-state rows reveal the time slices.
Transition implications identify the fault origins, their neighbors,
and observable alarms and resets. The search places observations at
the centers of their permitted windows. It then covers each alarm once
with a fault in its neighborhood and propagates the proposed schedule
through the state transitions and counters.

These are bounded SAT proposals. A failed structural hypothesis or an
inconsistent completion passes control back to the solver. The inputs
guided development. There are no saved models or per-input dispatch
keys in these algorithms.

## What remains

Thirteen cases timed out. The two crossing cases have 51 and 61 points
and require intersections between lines two steps apart. Five are
`ntil-90d` grids of sizes 41, 43, 45, 47 and 48. Four are station-packing
inputs, `54-138766`, `55-140792`, `59-134241` and `60-135969`.
The other two are `001` and `bp5_CSO.normalised`.

## Main track at two seconds

All measurements use release executables, `--fast` and the same main-track
files on a shared M3 Max. The official competition limit is 5,000 seconds.
The local harness charges four seconds for a timeout or unverified result.
Independent model replay is outside the solver timer. A scored UNSAT
answer agrees with a published verdict. Unverified UNSAT answers stay
outside the score, including those checked separately below.

| Build | Replayed SAT | Matched UNSAT | Scored / 400 | Unverified UNSAT | Timeouts | PAR-2 (s) | Former lookups / 84 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Previous | 155 | 117 | 272 | 14 | 114 | 1.5431 | 51 |
| Added crossing search | 166 | 117 | 283 | 14 | 103 | 1.4521 | 65 |
| Added circular coloring | 148 | 115 | 263 | 13 | 124 | 1.6311 | 57 |
| Added cover repair | 166 | 117 | 283 | 14 | 103 | 1.4836 | 67 |
| Added circuit and fault searches | 165 | 119 | 284 | 14 | 102 | 1.4378 | 67 |

Each row is a separate run in corpus order. The [crossing search
changes](sc2026-crossings-changes.csv) include all 18 gains and seven
losses in the first comparison. The [full 400-case comparison](sc2026-crossings-main.csv)
uses the first and last builds in the table. The last column counts the 84 inputs
within the corresponding full run. CPU contention and search races
affect near-limit cases. The intermediate circular coloring run coincided
with heavy activity on the host. A separate cohort run before fault
scheduling reached 66/84, with three previous solves and two of the
crossings missing the deadline.

## Separate checks and longer budgets

The first crossing run and the circuit and fault run had the same 14
UNSAT answers with no published verdict. All 14 passed independent
checks. This gives evidence for 297 and 298 decisions respectively.
The two-second scores remain 283 and 284. The extra checks
are offline work. The model and proof checks use the same input files
as the harness.

| Inputs | Independent check |
| --- | --- |
| `marg6x6`, `x2_64` | Clique demand exceeds the capacity proved by the sequential counter. |
| `289-unsat-13x32`, `color-19-4` | Every grid rectangle is excluded. Counting pairs gives a contradiction, using the equality case on the 19-by-19 grid. |
| Three `mdp-*-unsat` cases | Derive parity checks and exclude every error pattern allowed by the counter, splitting the pattern into two bounded subsets. |
| `SGI_30_70_21_70_7-log` | Exhaust the allowed tuples of 21 five-bit words. This check took about 274 seconds. |
| `SocialGolfers-6-6-7` | Check comparison clauses and pair exclusions, then rule out the implied affine plane of order six. |
| `fastlec_cep_14_T27_58` | Rebuild the circuit certificate and check all 268,435,456 input assignments. |
| [`reconf20_50_grid10_1_6141`](sc2026-reconf20-grid.md) | Regenerate the token jump capacity cut and check the DRAT proof with Wrat. |
| Three `schooltt-5-5` cases | Regenerate DRAT and verify 813,440 steps per proof with Wrat. |

Before the modular sum change, a separate two-thread portfolio run with
a 150-second limit found a checked model for `bench_1277.smt2` in 67.66
seconds. The new search solved it in 0.025 seconds in the 84-case run.
Only the latter is included in the cohort score.

## Reproduction

After the [verified main-track download](../README.md), run from the
repository root. Omit `--cohort` for all 400. Row times and which worker
wins a race may vary.

```sh
bit=bits/tungsten-wassat
corpus=build/benchmarks/sc2026/main
export SC2026_CACHE=build/benchmarks/sc2026/metadata
bin/tungsten compile "$bit/bin/wassat.w" --out "$bit/bin/wassat" --release --lto --fast
python3 "$bit/benchmarks/sc2026.py" run --dir "$corpus" \
  --solver "$bit/bin/wassat" --solverid wassat-crossings --timeout 2 \
  --cohort "$bit/docs/sc2026-retired.csv"
for seed in 1 3 19 31 97
do
  SEED="$seed" python3 "$bit/benchmarks/model_proposal_test.py"
done
for seed in 19 71
do
  python3 "$bit/benchmarks/assignment_regression_test.py" --dir "$corpus" \
    --timeout 2 --seed "$seed" --cases ACG-20-10p1 Circuit_multiplier36 \
    bench_1277.smt2 ntil-90d-44 as-p41-l15-o10-567 \
    cabp-P-can__445.mtx.rnd-k96 cabp-X-can__715.mtx.rnd-k118
done
```

The two circuits and the time-slice decoder use variable numbering, so
these tests shuffle their clauses and literals. For the other cases they
rename variables and map the result back. The crossing decoder uses row
order, and the circular decoder uses the literal order of matrix rows.

The [independent checker](../competition/check_bounds.py) takes a family
hint and checks the necessary clauses from scratch. For the remaining
five cases regenerate the certificates in a scratch directory.

```sh
check_inputs() {
  family=$1
  shift
  for input in "$@"
  do
    python3 "$bit/competition/check_bounds.py" "$family" "$input" || return 1
  done
}
check_inputs cover "$corpus"/marg6x6*.cnf "$corpus"/x2_64*.cnf
check_inputs rectangle "$corpus"/289-unsat-13x32*.cnf "$corpus"/color-19-4*.cnf
check_inputs parity "$corpus"/mdp-*-unsat--*.cnf
check_inputs plane "$corpus"/SocialGolfers-6-6-7*.cnf
check_inputs words "$corpus"/SGI_30_70_21_70_7-log*.cnf
scratch=$(mktemp -d)
for input in "$corpus"/fastlec_cep_14_T27_58*.cnf
do
  "$bit/bin/wassat" certify "$input" --circuit "$scratch/trace" || test "$?" -eq 20
  python3 "$bit/competition/check_circuit.py" "$input" "$scratch/trace"
done
for input in "$corpus"/schooltt-5-5-*.cnf "$corpus"/reconf20_50_grid10_1_6141*.cnf
do
  proof="$scratch/$(basename "$input").drat"
  "$bit/bin/wassat" "$input" --drat "$proof" || test "$?" -eq 20
  bits/tungsten-wrat/bin/wrat "$input" "$proof"
done
```
