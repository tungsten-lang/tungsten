# SC2026 after removing the stored assignments

Wassat solved **228 of 400**, up **33** with no losses. All 33 gains were
SAT models checked against the original files. The harness found no wrong
answers. It counted fast UNSAT only when a verified published verdict
agreed. Each timeout or unverified UNSAT cost four seconds in PAR-2.

The [next sweep](sc2026-cubes.md) uses this run as its baseline and
checks each new circuit refutation independently.

| Two seconds per input | Solved | Replayed SAT | Matched UNSAT | Timeouts | Unverified UNSAT | Mean PAR-2 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Landed search | 195 | 94 | 101 | 191 | 14 | 2.202 s |
| Follow-up search | 228 | 127 | 101 | 158 | 14 | 1.878 s |

Of the 84 formulas once targeted by stored assignments, 25 solved, up
from 19. Four new grids (38, 39, 42 and 46), one common net and one
van der Waerden coloring account for the six gains. The remaining 59
timed out. The old default with stored assignments solved 242 overall.
Compared with that run, the follow-up solved 37 different formulas and
missed 51 old wins, a net gap of 14.

The [33 changes by instance](sc2026-search-changes.csv) give full IDs,
wall times and winning searches. The gains break down into ten periodic
dives, eight unit completions, five xorshift circuits, four grouped
covers, two dense covers, three CDCL races and one ordinary polarity dive.
All eleven xorshift circuits solved in 0.07–1.21 seconds.

The [initial retirement report](assignment-retirement.md) gives the
195-solve baseline for the search in `e7e3ae17`. Both sweeps used all 400
main-track formulas, `--fast` and a two-second wall limit per instance on
a shared Apple M3 Max. The official limit was 5,000 seconds on different
hardware. These public inputs informed the tuning.

## Checks

- [x] Compare the parser and storage layouts with the strict scanner.
- [x] Check dense model proposals and fallbacks against original clauses.
- [x] Check the grouped search on generated grids and shuffled inputs.
- [x] Exercise xorshift carries, unsigned boundaries and cancellation.
- [x] Reject a periodic continuation contradicted by a late clause.
- [x] Run focused specs and the model and certificate differential checks.
- [x] Compare the combined release with the baseline by full GBD ID.

## How the searches work

- **Grouped covers.** Two workers keep subsets of deep consistent branches
  and rebuild the remaining choices. Other workers share a queue of short
  randomized restarts alongside the original search. The node limit is per
  worker. All workers share the deadline.
- **Dense binary clauses.** One proposal fixes the units and tries both
  polarities for all other variables. Another treats negative pairs as
  conflicts and picks compatible members of uncovered positive rows.
- **Large circuits.** For compact, sparse inputs, a short polarity dive
  can expose a repeating assignment. The prefix function finds the shortest
  period in an interior window. Wassat extends it only as a proposal.
  The period and the signs come from the current input.
- **Xorshift.** Elimination finds changes to the input that preserve the
  lowest bit of each state and the parity of their next bits. All carries
  from the low bit are therefore fixed. One evaluation can eliminate
  256 inputs if the low two output bits disagree with the target.

The full original CNF must accept each model. A failed proposal makes no
UNSAT claim. For files from 16 MiB up to the signed 32-bit array limit,
a parallel parser can also count and fill disjoint clause ranges. It accepts
a strict subset of DIMACS and defers other input to the general parser.

The ten circuits solved by the periodic dive took 0.33–1.40 seconds each.
An intermediate build with the parser and the ordinary dives solved five
of them. The remaining five timed out in that run.

One common net, `1x1x13_1x3x6_pair_2_1_1_4_2_0`, finished in 1.97 seconds.
On three additional runs with the same subprocess timeout, the new build
returned one checked model at the cutoff and timed out twice. The landed
build timed out three times. The coloring `vdw_4_8_n145` and `x9-11033.sat`
finished in 1.96 and 1.21 seconds in the sweep but timed out on all three
repeats with both builds. Treat these three CDCL race gains as variable.
The ordinary polarity dive on `13.normalised` repeated in 1.42–1.50 seconds
with three checked models, while the landed build timed out three times.

The full run logs are local to `build/benchmarks/sc2026/replacements/`.
The comparison uses `wassat-open7.csv` from the retirement report and
`wassat-repair13.csv` from this pass. The targeted repeats used the landed
`wassat-open8` and the final `wassat-repair13`. Repeat results do not
replace any rows of the full sweeps.

## Verification

Ten focused compiled specs passed 157 examples. Three interpreter-compatible
specs passed 35 examples. An extra interpreted run of the compiled-only
parser capacity spec produced the same 16 unsupported `__w_parse_dimacs`
errors as the landed commit. All 21 examples passed compiled.

The normal and forced raw differential runs each checked 86 SAT models
and 62 UNSAT certificates. The large-file CLI tests covered two dense
SAT proposals, stale proofs, a malformed final chunk and a sparse file
larger than 2 GiB. In a separate comparison, the parallel scanner accepted
all 160 generated inputs and 28 of 160 single mutations. Both buffer layouts
matched the strict scanner on every accepted input. The other 132 went to
the general scanner.

The grouped search passed on ten original grids and 30 shuffled versions
using seeds 17, 31 and 101. The check undid each variable permutation and
replayed the model against the original input. Fourteen independently
generated grids passed a geometric check of point count and collinearity.
Renumbering tests also passed on a common net, a paired-bit formula, an
integer-programming circuit and a circular labeling problem.

## Reproduction

With the [verified corpus](../README.md) in place, run from the checkout root.

```sh
bit=bits/tungsten-wassat
dir="$PWD/build/benchmarks/sc2026"
export SC2026_CACHE="$dir/metadata"
export SATBENCH_2026="$dir/main"
solver="$dir/wassat-search"
bin/tungsten compile "$bit/bin/wassat.w" --out "$solver" --release --lto --fast
python3 "$bit/benchmarks/sc2026.py" run --solver "$solver" --timeout 2 > "$dir/search.csv"
python3 "$bit/benchmarks/sc2026.py" compare "$dir/search.csv"
python3 "$bit/benchmarks/grouped_cover_test.py" --solver "$solver" --generated
python3 "$bit/benchmarks/grouped_cover_test.py" --solver "$solver" --seeds 17 31 101 --timeout 5
python3 "$bit/benchmarks/assignment_regression_test.py" --solver "$solver"
python3 "$bit/benchmarks/parser_large_test.py" "$solver"
```
