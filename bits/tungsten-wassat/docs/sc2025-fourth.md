# SC2025 fourth pass

Wassat decided **12 more of the 84 open inputs** from the
[third pass](sc2025-third.md), bringing cumulative local coverage to
**328/400**.
A separate checker verified each new SAT model against every original
clause. The 10 new UNSAT decisions agree with published verdicts.
They have no fresh proofs.
The [ledger](sc2025-fourth.csv) lists all 84 IDs.
The [fifth pass](sc2025-fifth.md) follows the 72 that remained open.

The slowest selected run took 498.48 seconds on `bp4_CB_LP_FPBLE.normalised`.
Each selected run used a single CPU thread and stayed within the
[5,000-second Main Track limit](https://satcompetition.github.io/2025/tracks.html).
These are local wall times on a shared Mac. Coverage combines multiple
runs, settings and builds. An official result would also require a
uniform submission and certificates.

| Evidence | Added | Cumulative |
| --- | ---: | ---: |
| SAT with a checked model | 2 | 154 |
| UNSAT with an independently replayed proof | 0 | 78 |
| Other UNSAT matching published verdicts | 10 | 85 |
| Other UNSAT with a mathematical cross-check | 0 | 7 |
| UNSAT report only | 0 | 4 |
| Open | | 72 |

## What worked

The final release (`lines`) produced all 12 decisions across two settings.
The earlier releases are included in the ledger to show the retries.

| Search | SAT | UNSAT | Selected wall time per input |
| --- | ---: | ---: | ---: |
| Placement matching | 0 | 9 | 2.71–498.48 s |
| Guarded demands | 1 | 0 | 5.35 s |
| Latin line inference | 0 | 1 | 20.50 s |
| Local search, seed 11 | 1 | 0 | 163.02 s |

### Matching pyramid placements

In the [matching search](../lib/slot_matching.w), positive clauses suggest
a set of required choices. Their variable ranges suggest slots. Wassat
must establish that each slot can accommodate at most one choice. It
probes both signs of shared wires on a private copy of the original
formula. If a wire setting rules out a placement by unit propagation,
that placement requires the opposite setting. Every pair of live
placements in the same slot must require opposite settings of at least
one common wire. A missing exclusion makes the search decline the input.

With as many required choices as slots, a solution induces a perfect
matching. A failed augmenting search rules out the current branch. Given
a matching, an unmatched edge can belong to another perfect matching only
on an alternating cycle. Wassat removes unsupported placements, propagates
the results and repeats. If necessary it splits on the first required
choice and then on the wires shared by the most slots.

Seven instances combine an ordered axis with a fixed central label
on that axis. See the generator’s [pyramid constraints](https://github.com/acmihal/bel_pyramid/blob/main/src/bel_pyramid/strategies.py).
Two further instances limit the labels available on inner layers.
The harder one needed 221,519 search nodes.

### Inferring Latin lines

The shuffled quasigroup input supplies 49 disjoint cells. It lacks the
explicit disjunctions the [Latin decoder](../lib/selector_latin_decode.w)
used to recognize rows and columns. The decoder uses shared neighbors
to suggest seven-cell lines. On each proposed line, it covers all choices
with seven sets of pairwise incompatible literals, checking each exclusion
against a binary clause after root propagation. Seven cells must choose
seven different sets, so each set supplies a required disjunction.

The existing decoder checks the grid and symbol mapping again. It now
checks the binary exclusions as it enumerates line permutations so the
tables fit within the existing size limit. On the original input Wassat
recovered all 14 lines and closed the search in 107,719 nodes. The new
derivation runs only in fast search.

### Repairing a one-clause miss

Two earlier walks on `case1.normalised` ended with one unsatisfied clause.
The [guarded demand search](../lib/guarded_demand.w) found 50 variables
that enable disjunctions and rule out possible witnesses through binary
clauses. It reduced 3,677 demands to 2,102 that could conflict. A tabu
walk scores changes to the guards, using the number of positive binary
occurrences as a weight estimate. When it finds a better feasible set,
Wassat proposes the available witnesses, solves the residual clauses
and checks the full assignment. The score alone cannot decide the input.

The standalone CPU walk solved `VanDerWaerden_pd_2-3-27_663`
with seed 11 in 4,078,366 flips. Its output passed the same independent
model check as the guarded search.

## Reproduction and checks

Use the [isolated release toolchain](sc2025-coverage.md#reproduction-and-checks)
with `--release --fast --clang --lto`. Search uses the input clauses.
It has no table of stored assignments, per-instance scheduling hints or
access to expected results. The harness checks DIMACS sizes and IDs
before each run and validates output after it. Timers include startup,
parsing, solving and writing the answer. Independent jobs ran concurrently.

* **Long** loads [the long-search settings](../benchmarks/sc2026-long.env)
  and `WASSAT_PROFILE=1`, then runs `wassat INPUT --fast --sequential`.
* **SLS 11** runs `wassat sls INPUT --flips 2000000000 --seed 11` on the
  CPU without environment overrides.

The new fast-mode searches can be disabled individually with
`WASSAT_SLOT_MATCHING=0`, `WASSAT_GUARDED_DEMAND=0` and
`WASSAT_SELECTOR_LATIN=0`. No new setting is needed in the long profile.

The ledger records 70 trials on 56 distinct inputs. Another 28 had no
fresh run. The ten-second screen checked for quick decisions. The
remaining 72 inputs include 25 SAT, 34 UNSAT and 13 unknown in
the local archive. These trials do not establish how many of them would
finish with 5,000 seconds each.

Numeric batch cells give elapsed seconds to a decision. A blank means
the batch skipped that input. The ledger distinguishes an explicit
`unknown` from a timeout. The `max_budget_s` column covers this pass only.
Nine preliminary launches failed on an expression in the first matching
build. All nine inputs were rerun after the fix. The table and ledger
include only valid trials. For repeated decisions the ledger prefers
the final build, then the shortest wall time on that build.

The focused specs passed 29 compiled and 23 interpreted examples.
All 116 [generated cases](../benchmarks/model_proposal_test.py) passed.
Four earlier satisfiable pyramid controls still returned checked models.
With a one-conflict budget, one input per new search returned `UNKNOWN`
in both fast and DRAT modes without entering the new searches.

| Batch | Build | Mode | Limit (s) | Runs | SAT | UNSAT | Timeout | Unknown |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `fourth-long` | latin | Long | 2,100 | 2 | 0 | 0 | 2 | 0 |
| `fourth-gates` | latin | Long | 840 | 3 | 0 | 0 | 3 | 0 |
| `fourth-machine` | latin | Long | 830 | 1 | 0 | 0 | 1 | 0 |
| `fourth-walk` | latin | SLS 11 | 520 | 2 | 0 | 0 | 2 | 0 |
| `fourth-guards` | guards | Long | 660 | 9 | 1 | 6 | 2 | 0 |
| `fourth-schedule` | guards | SLS 11 | 340 | 3 | 1 | 0 | 2 | 0 |
| `fourth-lines` | lines | Long | 1,300 | 4 | 0 | 4 | 0 | 0 |
| `fourth-repeat` | lines | Long | 90 | 7 | 1 | 6 | 0 | 0 |
| `fourth-screen` | lines | Long | 10 | 32 | 0 | 0 | 32 | 0 |
| `fourth-sls` | lines | SLS 11 | 205 | 4 | 1 | 0 | 3 | 0 |
| `fourth-diagnosis` | lines | Long | 35 | 2 | 0 | 0 | 2 | 0 |
| `fourth-color` | lines | SLS 11 | 240 | 1 | 0 | 0 | 1 | 0 |

| Release build | SHA-256 |
| --- | --- |
| `latin` | `176988527f497ceab664726bc39d302f87b4c9c10fc8bdc1f223e81248ef3685` |
| `guards` | `1b8c356a67eb2703dc2c5de87901725335bc93955930caea0c470958f02fea8a` |
| `lines` | `b5241c2a009c4e567513cb70c77a45900aa43d913283ecb81295a126d4bf1c7f` |
