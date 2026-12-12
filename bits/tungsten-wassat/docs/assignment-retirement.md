# Replacing stored SAT assignments

Wassat now derives its SAT proposals from the input. The two-second SC2026
sweep solved **195 of 400**, up from **170** when the previous release ran
without its stored answers. The old default solved **242**, leaving a
gap of 47 solves.

The [follow-up sweep](sc2026-search.md) tracks the subsequent improvements
against this 195-solve baseline.

## What changed

The original two-second SC2026 comparison is in
[the seed report](sc2026-seeds-2026-12-12.md). A direct count after the
first six removals found 49 single candidates, 16 candidates for two
common-net shapes, nine sparse models and three lucky-phase assignments.
Those 77 candidates target 78 inputs because two sorting networks share
a candidate. Of the 78 inputs, 66 were timed wins and 12 already timed
out with tables enabled. Counting the six earlier removals gives 83
stored candidates for 84 inputs. The solver no longer reads any of them.
The [case list](sc2026-retired.csv) records benchmark IDs and timed results.
No models or partial assignments are kept there.

## Checklist

- [x] Inventory the table keys and both lucky-phase helpers against the local corpus.
- [x] Replace six no-three-in-line answers and check shuffled and generated cases.
- [x] Replace the integer-programming lucky phase.
- [x] Replace the two sorting-network lucky phases for three instances.
- [x] Route all 16 no-three-in-line instances to grouped cover and search.
- [x] Replace both stable extensions with weighted conflict cover.
- [x] Replace the 16 common-net candidates with strip growth and the surface walk.
- [x] Retire the 15 allowable-sequence candidates in favor of windmill and CDCL.
- [x] Decode circular matrices on both DIMACS layouts and share the linear swap search.
- [x] Remove the remaining arithmetic, circuit, design and scheduling tables.
- [x] Remove dead selection logic and update the benchmark controls.
- [x] Check all 84 former target formulas, including timeouts, for regressions.
- [x] Check the release against the full SC2026 track and record gains and losses.

## Two seconds per input

| Release | Solved | Replayed SAT | Matched UNSAT | Timeouts | Unverified UNSAT | Mean PAR-2 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Original default | 242 | 142 | 100 | 144 | 14 | 1.724 s |
| Original with assignments disabled | 170 | 70 | 100 | 216 | 14 | 2.394 s |
| Input-derived search | 195 | 94 | 101 | 191 | 14 | 2.202 s |

The new search kept all 170 wins from the original run with assignments
disabled. It solved 19 of the 84 targeted inputs, up from zero with lookups
disabled. Fifteen of the 19 recover old wins. The other four are circular
antibandwidth instances that timed out even with the tables enabled.
Of the 65 remaining timeouts, 57 lost a previous win and eight also timed
out in the original default. All 19 models passed independent replay.

| Former targets | Inputs | Old default | New search | Still timed out |
| --- | ---: | ---: | ---: | ---: |
| No three in line | 16 | 16 | 6 | 10 |
| Common box nets | 16 | 16 | 1 | 15 |
| Allowable sequences | 15 | 12 | 0 | 15 |
| Circular antibandwidth | 10 | 2 | 5 | 5 |
| Sorting networks | 3 | 3 | 3 | 0 |
| Stable extensions | 2 | 2 | 1 | 1 |
| Linear antibandwidth | 1 | 1 | 1 | 0 |
| Integer programming | 1 | 1 | 1 | 0 |
| Paired bits | 1 | 1 | 1 | 0 |
| Other circuits, designs, scheduling and arithmetic | 19 | 18 | 0 | 19 |
| **Total** | **84** | **72** | **19** | **65** |

The six gains elsewhere were `ER_500_50_1.af`, two `Medium-result` inputs
and three `xorshift` circuits. All six took 1.43–1.89 seconds. The gate
hash change helped on `Medium-result_b30.af_61` in a separate comparison.
The short cutoff and timing variation make it difficult to attribute the
other gains to any specific change.

All runs used `--fast` with a two-second wall limit on a shared Apple M3 Max.
Each unsolved row costs four seconds in PAR-2. The harness checked SAT
models against every original clause and counted fast UNSAT only when
the verdict agreed with a verified published result. It detected no wrong
answers. The same 14 unverified UNSAT results were excluded in both full
default runs. The official limit was 5,000 seconds on different hardware.
The public inputs informed the tuning.

## Verification

The replacement searches only propose SAT models. A failed reconstruction,
search limit or invalid candidate leaves the formula for other solvers.
The existing windmill search handles allowable sequences. Formulas outside
the specialized searches reach the general portfolio. When resources allow,
one worker uses short-clause polarity votes and repairs uncovered clauses
to initialize its phases. These preferences never enter the trail as units.
No two-second win on the 15 allowable sequences or the 19 miscellaneous
inputs can be credited to this heuristic.

The 0–1 integer-programming circuit now reaches affine elimination ahead
of general preprocessing. Its 40 inputs reduced to ten free bits. The
release solved it in 0.90 s and a variable permutation with shuffled
literal order in 1.19 s. Both models passed independent CNF replay.
First-appearance numbering requires the gate definitions in dependency order.

The three sorting-network formulas yielded 1,279 test patterns each. Merging
the partially ordered blocks before the search left 164 or 166 patterns
for the suffix. All three models passed replay in 0.87–1.05 s. A separate
eight-wire fixture verified all 256 inputs after merging interleaved pairs.

The grouped search solved six original grids and 18 shuffled copies.
Fourteen generated grids of even side length 6 through 32 also passed a
separate geometric check for point count and collinearity. Renumbering
exposed a sensitivity in the paired-bit walk. It now derives block numbers
and bit orientation from the clauses. Four permutations of `p160_1` solved
in 0.57–0.59 seconds. The common net, integer circuit and circular labeling
also survived renumbering. Each check undoes the permutation before
replaying the result against the original input. Matrix and paired encodings
still require meaningful order within clauses.

The full run used `wassat-open7`. The only subsequent solver change was
the paired-bit ordering fix. The installed release, `wassat-open8`, solved
all five main-track formulas satisfying the paired walk's size and clause
width limits. Four of these used the existing van der Waerden solver.
The installed release also repeated all 84 former targets under the same
two-second limit. Every status and winning solver matched the full sweep,
with 19 replayed models, 65 timeouts and a mean PAR-2 of 3.273 seconds.
The case list reports runtimes from the full sweep.
Both builds used `--release --lto --fast`. The ignored directory
`build/benchmarks/sc2026/replacements/` holds the full and focused run logs.

Seventeen focused compiled specs passed all 206 examples. The differential
check passed in both normal and forced raw mode on the same 148 formulas,
including 86 checked models and 62 checked refutations. Seven focused
interpreted specs passed all 74 examples. The separate solver spec has a
reader that waits for a concurrent writer. The interpreter executes thread
blocks synchronously, so this example only completed in the compiled run.
With that example omitted in a scratch copy, both `be1f075c` and the changed
solver passed 51 of 58 interpreted examples. The same seven examples use
`__w_parse_dimacs` or `__w_clock_ms`, unsupported by the interpreter.

## Reproduce the checks

From the repository root with the [verified corpus](../README.md) in place,
run the following commands. Omit `--cohort` to run all 400 inputs.

```sh
bit=bits/tungsten-wassat
export SATBENCH_2026="$PWD/build/benchmarks/sc2026/main"
export SC2026_CACHE="$PWD/build/benchmarks/sc2026/metadata"
python3 "$bit/benchmarks/sc2026.py" run --timeout 2 \
  --cohort "$bit/docs/sc2026-retired.csv" > "$SC2026_CACHE/retired.csv"
python3 "$bit/benchmarks/sc2026.py" compare "$SC2026_CACHE/retired.csv"
python3 "$bit/benchmarks/grouped_cover_test.py" --generated
python3 "$bit/benchmarks/grouped_cover_test.py" --seeds 17 31 101 --timeout 5
python3 "$bit/benchmarks/assignment_regression_test.py"
```
