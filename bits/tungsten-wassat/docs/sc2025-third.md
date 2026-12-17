# SC2025 third pass

Wassat decided **28 more of the 112 open inputs** from the
[previous pass](sc2025-long.md), bringing local coverage to **316/400**.
All 20 new SAT models passed a separate check against every original
clause. All eight new UNSAT decisions agree with the published verdicts.
They have no fresh proofs. The [ledger](sc2025-third.csv) records the
112 inputs, including retries, timeouts and the selected runs.
The [fourth pass](sc2025-fourth.md) follows the remaining 84.

Each selected run used a single CPU thread and finished within the
[5,000-second Main Track limit](https://satcompetition.github.io/2025/tracks.html).
The slowest new decision took 554.65 s on `grs-160-48`. These measurements
combine builds and configurations on a shared Mac. A competition score
would also require certificates and a uniform submission. Of the 84 open
inputs, 64 had at most eight seconds in this pass and 20 had 360 to
2,600 seconds. Their full-budget performance remains unknown.

| Evidence | Added | Cumulative |
| --- | ---: | ---: |
| SAT with a checked model | 20 | 152 |
| UNSAT with an independently replayed proof | 0 | 78 |
| Other UNSAT matching published verdicts | 8 | 75 |
| Other UNSAT with a mathematical cross-check | 0 | 7 |
| UNSAT report only | 0 | 4 |
| Open | | 84 |

In total **230** results have a checked model or proof. A further 75 have
a published UNSAT verdict. The open set has 27 SAT, 44 UNSAT and 13
unknown entries in the local archive. The largest groups are 17 pyramid
puzzles, eight hardware model-checking inputs and five argumentation inputs.

## What changed

The final release made 17 structural decisions using the same long-search
settings. Times include starting Wassat, parsing, solving and writing the
answer. All recognizers use the input clauses. Search receives no instance
identifier, verdict, external hint or saved assignment.

| Search | SAT | UNSAT | Selected wall time per input |
| --- | ---: | ---: | ---: |
| [Whole-key replacement](../lib/keychart_words.w) | 6 | 0 | 0.72–33.39 s |
| [Three-depth lock bound](../lib/keychart_bound.w) | 0 | 3 | 11.15–19.51 s |
| [Fixed-ring pyramid](../lib/layered_ring.w) | 4 | 0 | 0.08–0.12 s |
| [Threshold diffusion](../lib/threshold_diffusion.w) | 2 | 0 | 0.02 s |
| [Hamiltonian cycle](../lib/cycle_frontier.w) | 1 | 0 | 0.51 s |
| [Signed Latin relations](../lib/latin_plan.w) | 1 | 0 | 13.57 s |

### All nine remaining lock charts

Four-depth charts have a small catalog of keys that obey the adjacent-depth
rule. The walk usually chooses a key involved in a violation and scores
the legal replacements against the affected locks. It tracks which depths
are shared so that removing one key leaves the right set of accepted depths.
Restarts brought the slowest of the four random charts down from 247.45 s
to 33.39 s. Favoring smaller sets of accepted depths when a master key is
present also solved two charts with over two million Boolean variables each.

Four new models concern inputs marked unknown in the published metadata.
The first three were also unknown in the local archive.

| GBD prefix | Chart | Archived | Time |
| --- | --- | --- | ---: |
| `395829` | Group 2, 19 locks, 38 keys, variant 1 | Unknown | 33.39 s |
| `5d62e4` | Group 2, 19 locks, 38 keys, variant 2 | Unknown | 21.87 s |
| `fe9b9a` | Group 1, 220 locks, 317 keys | Unknown | 2.80 s |
| `890021` | Group 1, 210 locks, 303 keys | SAT | 1.46 s |

The three-depth refutation checks the implications from the original
one-hot, lock, witness and jump clauses before searching. Keys with
different permission sets must differ. A lock must admit the product of
the depth sets supplied by its authorized keys. This gives a necessary
condition that can be tested exhaustively over at most 41 legal words.
Reversing all positions and reflecting all depths reduce only the first
branch. A timeout or a feasible placement in this relaxation gives no
UNSAT answer. The bound agreed with exhaustive enumeration on 384 small
generated charts, including 96 infeasible ones.

### Other structural searches

* The [pyramid generator](https://github.com/acmihal/bel_pyramid/blob/main/src/bel_pyramid/strategies.py)
  can fix the exterior vertical labels to the column index. Recovering
  the remaining threshold wires lets Wassat enumerate interior axis
  placements and include the apex in the existing exact cover. Four of
  the nine open fixed-ring puzzles yielded checked models.
* The diffusion search swaps a seed with an unselected site and simulates
  up to the encoded number of synchronous rounds. It extends a promising
  seed set to the original clauses. The existing closure bound remains
  available if the model search misses.
* For `HCP-529-420`, the search tracks path endpoints on edges crossing
  a breadth-first cut, blocks short cycles and tries each orientation of
  the resulting tour. Wassat recovered a 3,132-vertex cycle and propagated
  the remaining counter constraints. The other HCP graph exceeded the
  current width limit.
* On the shuffled `connm-ue` formula the domain clauses determine the
  polarity of each literal. Wassat selects 24 of the 281 domains as seeds.
  The plan records when to branch, look up a value or check an
  assigned domain for consistency. Only a checked model can end this additional search.

### Additional decisions from search retries

The final release also solved `sted1_0x24204-330` in 270.68 s with
heavy preprocessing. The previous release gave ten further decisions. Longer sequential
searches solved three GRS instances, `div-mitern172`, `bob12s09-opt`,
`at-least-two-ibm-2004-23-k100` and the Purdom input. The adjusted
portfolio solved `case6` and `1-TC-256-K-63`. The standalone CPU
local search solved `case7` with seed 2. Two seeds on `case1` reached
one unsatisfied clause each. Both runs count as unknown.

## Reproduction and checks

Use the [isolated release toolchain](sc2025-coverage.md#reproduction-and-checks)
with `--release --fast --clang --lto`. The 17 structural decisions and
the Stedman model use build `latin`. The remaining ten decisions use `long7`,
the previous pass's build 7. Independent jobs ran concurrently. Input
decompression, GBD validation and independent answer checking were
outside each solver timer. The input sizes, IDs, return codes, statuses
and SHA-256 digests of the uncompressed SAT output were checked against
the saved runs. Repeated successes on an input count once.

Focused checks passed on 42 compiled examples and 22 interpreted examples.
The [generated model suite](../benchmarks/model_proposal_test.py) passed
all 116 cases, including inconsistent residual clauses. With a one-conflict
limit, five controls covering tours, Latin tables, diffusion and both lock
searches returned `UNKNOWN`.

* **Long** loads [the long-search settings](../benchmarks/sc2026-long.env)
  and `WASSAT_PROFILE=1`, then runs `wassat INPUT --fast --sequential`.
* **Flips** uses Long with `WASSAT_ARMS=1`, `WASSAT_PRE_ARMS=0`,
  `WASSAT_SEQ_ROUND1_TICKS=100000`, `WASSAT_SLS_FLIPS=2000000000`
  and `WASSAT_KEYCHART=1`. Nine preliminary launches with an out-of-range
  flip count exited during option validation. All nine inputs were
  retried with the supported value. Only valid trials are tabulated.
* **SLS** runs `wassat sls INPUT --flips 2000000000 --seed N` on the CPU
  with no search environment overrides. The number in the table gives N.

The ledger lists 159 trials on all 112 inputs. A numeric trial cell
gives seconds to a decision, an empty one means the batch skipped that
input, and `timeout` and `unknown` record distinct outcomes. The
`max_budget_s` field covers this pass only. The short final screens
tested whether the new recognizers could settle the other inputs quickly.
The [previous ledger](sc2025-long.csv) preserves their earlier budgets.

| Largest cutoff this pass (seconds) | 2 | 7 | 8 | 360 | 420 | 480 | 560 | 620 | 900 | 2,600 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Still open | 4 | 5 | 55 | 1 | 6 | 1 | 4 | 2 | 4 | 2 |

For repeated decisions the ledger prefers the final build, then the
shortest observed time on that build.

| Batch | Build | Mode | Limit (s) | Trials | SAT | UNSAT | Timeout | Unknown |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `third-more` | long7 | Long | 480 | 3 | 2 | 0 | 1 | 0 |
| `third-logic` | long7 | Long | 550 | 1 | 0 | 1 | 0 | 0 |
| `third-flips` | long7 | Flips | 420 | 11 | 2 | 0 | 9 | 0 |
| `third-grs` | long7 | Long | 2,600 | 4 | 0 | 2 | 2 | 0 |
| `third-ring1` | ring1 | Long | 7 | 9 | 4 | 0 | 5 | 0 |
| `third-circuits` | long7 | Long | 900 | 6 | 0 | 2 | 4 | 0 |
| `third-diff1` | diff1 | Long | 12 | 2 | 2 | 0 | 0 | 0 |
| `third-chart1` | chart1 | Long | 640 | 3 | 0 | 3 | 0 | 0 |
| `third-words1` | words1 | Long | 335 | 4 | 4 | 0 | 0 | 0 |
| `third-charts2` | charts2 | Long | 450 | 13 | 10 | 3 | 0 | 0 |
| `third-sls2` | long7 | SLS 2 | 620 | 3 | 1 | 0 | 1 | 1 |
| `third-small` | long7 | Long | 560 | 4 | 0 | 0 | 4 | 0 |
| `third-master` | master | Long | 420 | 15 | 12 | 3 | 0 | 0 |
| `third-tour` | tour | Long | 37 | 2 | 1 | 0 | 1 | 0 |
| `third-sls3` | long7 | SLS 3 | 600 | 1 | 0 | 0 | 0 | 1 |
| `third-latin` | latin | Long | 660 | 1 | 1 | 0 | 0 | 0 |
| `third-verify` | latin | Long | 480 | 16 | 13 | 3 | 0 | 0 |
| `third-bells` | latin | Long | 360 | 2 | 1 | 0 | 1 | 0 |
| `third-large` | latin | Long | 2 | 4 | 0 | 0 | 4 | 0 |
| `third-screen` | latin | Long | 8 | 55 | 0 | 0 | 55 | 0 |

| Build | Executable SHA-256 |
| --- | --- |
| `long7` | `b47e84bcaaf1b5e7a8fd3746e1fbe9d75a96cdd0fe6d076a06673675f77d1ea9` |
| `ring1` | `9066f3198db6b270df0d65a64f2b82979c0dc4792b4c9cb5fbae95e0cf4bbc5a` |
| `diff1` | `5c06deff867fde4cde4540111cbda86237f03e89afdcbde141dc3e50bd5e0d2a` |
| `chart1` | `6b0a2e8681332a66d0b68df4e2da8c369eca12735f6254ff0ceae7eaebf5b79e` |
| `words1` | `5736febb6151ae6f9a24a44876f9621298d7dbc5621f1774036fa03f4b2e99ba` |
| `charts2` | `84f5590b864f07a6ecf3df3651434a0ec118e4d01a9ac8f058f0e5878250f5c1` |
| `master` | `288432b532e8314abafc30539de233ac6fca65b6745f30a1a242acd67bac1d64` |
| `tour` | `47d17fac939d3997619922ab625525c3252a960f4fac6deb92a490331171457b` |
| `latin` | `176988527f497ceab664726bc39d302f87b4c9c10fc8bdc1f223e81248ef3685` |
