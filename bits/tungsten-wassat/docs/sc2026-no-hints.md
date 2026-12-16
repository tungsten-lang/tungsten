# SC2026 without scheduling hints

**400/400 under 5,000 seconds per input**, with one release executable,
one configuration and no auxiliary scheduling file. On December 15,
2026, Wassat ran once on each of the 400 distinct published GBD IDs.
The [raw results](sc2026-no-hints.csv) record one solver ID,
`wassat-92fd2fa3567c8b3a`. Every verdict agrees with the
[previous run](sc2026-uniform.csv). The median was 0.137334 seconds,
381 inputs finished in under a minute and 397 in under 500 seconds.

| Three longest searches, by GBD prefix | Search | Seconds |
| --- | --- | ---: |
| `d9fe50de72fb` | Staged truth tables | 2,527.280 |
| `cc42cc7a8022` | Staged elimination | 2,397.403 |
| `b76b9699c2de` | Staged truth tables | 1,831.581 |

The harness replayed **207 SAT models** against the original clauses,
including 16 inputs with no published verdict. Of **193 UNSAT decisions**,
163 matched published verdicts. The remaining 30 retain the harness
status `unsat-unverified` and its full PAR-2 penalty. The audit matched
these by full GBD ID to [earlier independent checks](sc2026-coverage.csv).
That gives 370 decisions accepted directly by the harness and 400
with the additional evidence. A [separate proof run](sc2026-proofs.md)
subsequently generated and checked fresh refutations for all 30. Its
generation and verification costs are outside the fast run's timings.

This was a local wall-clock measurement on a shared 16-core Apple
M3 Max with 64 GiB of memory. The batch took 63 minutes 40 seconds
with up to three inputs running concurrently. Wassat can use multiple
threads per input. The 5,000-second limit includes startup, parsing,
all solver work and output. Model replay is outside the timer.
The separate corpus check verified the DIMACS structure and GBD
identifiers of all 400 original files.

## What changed

The [previous run](sc2026-uniform.md) gave every process a file of
job descriptions and prices for two scheduling instances. This run
omits the file. Wassat receives only the DIMACS path and `--fast`.
The [settings](../benchmarks/sc2026-long.env) are unchanged, including
the published [R-Novelty seed and ordering](sc2026-coverage.md#greentao-progression-search).
The public inputs informed solver development. This measures performance
on that set.

| Scheduling input | Horizon | Previous run with proposals | DIMACS alone |
| --- | ---: | ---: | ---: |
| `j3037_9_rggt_bm1` | 58 | 29.269 s | 88.712 s |
| `j3045_4_rggt_bm1` | 48 | 1.305 s | 2.382 s |

Both returned UNSAT through `project_inferred`. The 58-slot result
agrees with the [independent schedule replay](sc2026-j3037-scheduling.md).
The 48-slot result agrees with the published verdict. The timer now
includes all the work to infer the project and calculate prices.
The solver reads no PSPLIB files, stored prices or mode assignments.

## How the solver recovers the projects

1. [Find a candidate encoding](../lib/project_recover.w). Consecutive
   positive triples suggest modes, binary implications suggest ordered
   start thresholds and clauses relating the two suggest occupied
   slots. Tracing the Horn clauses back from forced-false outputs
   groups resource constraints by slot. The last two outputs propose
   project-wide limits.
2. [Prove the implications](../lib/project_verify.w). Unit propagation
   checks the mode choices, thresholds, horizon and occupied slots.
   A candidate precedence survives only if every possible start and
   mode of the earlier job rules out every premature start of the
   later one.
3. [Recover two resource budgets](../lib/project_budget.w). Ordered
   ternary decision diagrams describe sufficient conditions for each
   overflow output. An integer perceptron tries to separate the most
   expensive allowed combination from the cheapest forbidden one.
   The solver builds a second diagram to check that each over-budget
   combination really forces the corresponding output.
4. Enumerate simultaneous modes. Wassat keeps a set whenever there is
   a common slot where propagation cannot rule out the overlap. It
   checks that every retained set has all its subsets, then indexes
   single-job additions by the complete set of modes. Each permitted
   set is available throughout the horizon. This can admit extra schedules.
5. [Calculate prices](../lib/project_pricing.w). A small simplex solver
   proposes mode charges and two budget multipliers. The search uses
   rounded nonnegative integers and recomputes the maximum charge
   over every retained set. A cut requires an integer lower bound on
   the cost of the remaining work to exceed the available charge.
   Numerical optimality plays no role in the refutation.
6. [Search backward](../lib/project_schedule.w). Reflecting each
   interval `[s,e)` to `[h-e,h-s)` preserves the simultaneous sets,
   durations and budgets while reversing precedence. At each completion
   the search tries subsets of ready jobs. A job that could already have
   started at the previous event can move there, adding load only in
   the preceding interval. The earlier branch comes first in search
   order. Workers divide the search after five completion events and
   check that every prefix was covered.

The projection can only establish infeasibility. A missed encoding,
failed check, exhausted budget or surviving schedule leaves the
original formula available to the rest of the portfolio. The older
external proposal path remains available explicitly.

## Reproduction

Use the [SC2026 corpus and score cache](../README.md) with
`SATBENCH_2026` and `SC2026_CACHE` set as in the README. These
commands build a release executable with a fresh compiler cache.
The earlier coverage CSV only orders the harness queue, longest first.
The harness removes inherited solver settings and records
`hints_sha256=none`. It checks the executable and settings digests
before each launch and after the batch.

```sh
bit=bits/tungsten-wassat
bench="$bit/benchmarks"
out=$(mktemp -d)
TUNGSTEN_CACHE_DIR="$out/compile" bin/tungsten compile "$bit/bin/wassat.w" \
  --out "$out/wassat" --clang --release --lto --fast
python3 "$bench/sc2026_uniform.py" --dir "$SATBENCH_2026" --solver "$out/wassat" \
  --jobs 3 --order "$bit/docs/sc2026-coverage.csv" --output "$out/run.csv"
python3 "$bench/sc2026_uniform.py" --audit "$out/run.csv" --solver "$out/wassat"
```

To check the saved results without rerunning the solver, use the
same score cache. The audit checks IDs, timings, solver identity
and verdict evidence. It does not replay the models or proofs.

```sh
python3 bits/tungsten-wassat/benchmarks/sc2026_uniform.py \
  --audit bits/tungsten-wassat/docs/sc2026-no-hints.csv
```
