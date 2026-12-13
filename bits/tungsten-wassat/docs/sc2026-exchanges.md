# Longer searches on the former SC2026 lookups

The [two-second comparison](sc2026-layers.md) recorded 75 solved
inputs out of 84. The [longer runs](sc2026-extended.csv) add nine
independently replayed models, bringing cumulative coverage to **84/84**.
Together the two sets cover all 32 cases outstanding at the 52-case baseline.
The main-track score and PAR-2 in that comparison are unchanged.
Development used the public inputs.

## Grid exchanges

[Grouped cover](../lib/grouped_cover.w) compresses positive clauses
into groups that need one or two hits. If every choice contributes
at most two, half the total demand rounded up is a lower bound on
the number of choices. The [exchange walk](../lib/grouped_exchange.w)
tries to reach that size while keeping every negative clause satisfied.
It checks the actual demands on reaching the bound and replays a winning
proposal on the original CNF.

For each unavailable choice, the walk records how many pair or triple
exclusions are active. Each exclusion has a bit mask of the occupied
slots responsible. When two exclusions are active, the intersection
of their masks gives exactly the slots whose removal releases both.
The walk recovers this intersection from the sum and XOR of the masks.
If one removal frees two alternatives, it tests whether inserting both
preserves every exclusion. Otherwise it can exchange one choice, drop
a choice or restart. A short history of visited sets discourages cycles.
Fingerprint collisions can affect the search order only.

| Grid | External limit | Elapsed | Winning walk | Moves |
| --- | ---: | ---: | ---: | ---: |
| 41 | 600 s | 12.62 s | 4 | 2,709,562 |
| 43 | 600 s | 5.38 s | 2 | 861,812 |
| 45 | 600 s | 67.53 s | 3 | 11,735,616 |
| 47 | 1,800 s | 523.03 s | 9 | 85,711,903 |
| 48 | 600 s | 67.99 s | 3 | 12,782,146 |

A development run on size 47 was killed after 265 seconds. A retry
reached 13 GB of resident memory. Shrinking the set fingerprints to
46 bits and using typed intermediates kept integers inline. The revised
build used about 98 MiB after 10 seconds and again after three minutes.
The longer runs use up to nine workers, with the last eight joining the
exchange search after the original tree budget. Which walk wins depends
on the cores available and scheduling.

The generated-grid check verified 14 even sizes from 6 through 32 by
checking the geometry as well as the clauses. A separate size-43 run
renumbered variables and shuffled literals with seed 19, then checked
both versions of the formula.

## Station packing

[Channel cover](../lib/channel_cover.w) starts from the sparse domain
decoder, removes values ruled out by units, and sets aside domains
guaranteed to be extendible. It splits the remaining interference graph
into components. Within each component it removes the domain with the
smallest sum of incompatible-pair fractions until none remain. Reversing
that order puts the most tightly constrained domains first.

Sorted variable numbers suggest a common ordering of the choices.
The [column search](../lib/domain_channels.w) requires actual pairwise
exclusions for every shared position. In a clique of k domains drawing
from at most k positions, each position must occur exactly once.
The [reduction](../lib/channel_reduce.w) adds those rows, eliminates
choices incompatible with an entire row, and equates the two alternatives
where exact-one rows differ in just one member each.

The [walk](../lib/channel_walk.w) starts with at most 64 rows, adding
32 at a time. Inserting a choice can cover several rows. It displaces
all incompatible choices, temporarily discourages their return and
increases the weights of uncovered rows. When a stage stalls, the
next schedule moves narrower domains in the denser half of the component
to the front, keeping the relative pressure order within each group.
The alternate schedule allows two retries per active row, with a floor
of 288 and a ceiling of 1,024. The prototype needed 793 attempts to
cover the first 480 rows on input 54. A release with a fixed limit
of 720 ran out of time at 350 seconds.
After all components succeed, the solver expands equivalent choices,
restores peeled domains, and
checks every input clause. Any failure simply declines the proposal.

| Station input | External limit | Elapsed | Moves | Original clauses |
| --- | ---: | ---: | ---: | ---: |
| 54-138766 | 600 s | 222.43 s | 55,837,253 | 1,090,248 |
| 55-140792 | 600 s | 20.63 s | 6,150,730 | 899,241 |
| 59-134241 | 600 s | 87.08 s | 17,067,924 | 1,019,559 |
| 60-135969 | 600 s | 28.00 s | 8,854,889 | 992,073 |

Station runs shared the machine with other search experiments. Times
include running Wassat and capturing its output. The independent Python
model check ran afterward. Clause and literal shuffles with seed 19
passed on 55, 59 and 60 under a separate 180-second limit. The
[generated tests](../benchmarks/model_proposal_test.py) also rename
variables on linked cliques and check contradictory variants.

## Reproduction

Use the [release build and verified inputs](sc2026-crossings.md#reproduction).
The following runs the longer cohort with a common upper limit. The CSV
records the individual limits used above. The internal limit was one
second shorter than the external timeout in each run.

```sh
bit=bits/tungsten-wassat
corpus=build/benchmarks/sc2026/main
export SC2026_CACHE=build/benchmarks/sc2026/metadata
WASSAT_CHANNEL_MS=1799000 WASSAT_GROUPED_MS=1799000 \
  python3 "$bit/benchmarks/sc2026.py" run --dir "$corpus" \
  --solver "$bit/bin/wassat" --solverid wassat-extended --timeout 1800 \
  --cohort "$bit/docs/sc2026-extended.csv"
WASSAT_GROUPED_MS=119000 \
  python3 "$bit/benchmarks/assignment_regression_test.py" --dir "$corpus" \
  --seed 19 --timeout 120 --cases ntil-90d-43
```
