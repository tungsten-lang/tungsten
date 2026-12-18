# SC2025 with one Wassat release and one configuration

The same [entry point](../benchmarks/sc2025_entry.py) decided **399 of 400**
SC2025 inputs within 5,000 seconds each. Wassat decided **398** directly.
One result used the optional affine comparison, with the same Wassat
executable for its SAT queries. The longest decision took 3,359.82 seconds.

| Path | SAT | UNSAT | Total |
| --- | ---: | ---: | ---: |
| Wassat on the original DIMACS | 183 | 215 | 398 |
| Checked affine comparison | 0 | 1 | 1 |
| Combined | 183 | 216 | 399 |

This was a local rerun of the 399 decisions from the
[sequential ledger](sc2025-seventh.md). Each input had one timed attempt.
The remaining input, `dislog_a14_x14_n24`, was outside this rerun and
remains open. The solver received no expected verdicts, stored models or
per-input settings. There were no timeouts in the 399 attempts.

## What changed

The [search policy](../lib/policy.w) uses the clause histogram that
Wassat already computes. For example, a high proportion of ternary
clauses in a large database gives the heavily preprocessed search
more turns. A compact truth table gets a smaller learned-clause window.
For some small constraint systems the solver first tries an extra
local search. It produced 11 checked models here. On a miss the solver
continues with the rest of its search.

The policy requires sequential mode, unbounded conflicts, fast mode,
`WASSAT_LONG_SEARCH=1` and `WASSAT_ADAPTIVE_SEARCH=1`. The run used
[the long-search settings](../benchmarks/sc2026-long.env) with
`WASSAT_ADAPTIVE_SEARCH=1` and `WASSAT_PROFILE=1`. The
[manifest](sc2025-uniform.json) records the flags, settings and SHA-256
digests. The executable and entry point were checked before and after
each trial.

| Input | Previous selection (s) | Fixed run (s) |
| --- | ---: | ---: |
| `sted2_0x0_n219-342` | 2,115.26 | 3,359.82 |
| `Circuit_multiplier29` | 4,009.57 | 2,894.78 |
| `BubbleVsPancakeSort_9_4` | 3,085.92 | 2,584.21 |
| `SAT_dat.k100-24_1_rule_2` | 2,127.60 | 1,990.29 |
| `2018D_VexRiscv-regch0-20-p1_step` | 4,970.04 | 1,511.61 |
| `case16.normalised` | 12.71 | 457.85 |

The first and last rows show costs of using one policy. Host load and
builds also varied across the two measurements. The fixed run completed
353 inputs in under a minute and 390 in under 1,000 seconds.

## Evidence and timing

The harness checked each GBD ID and the dimensions of the original
DIMACS file. It checked the exit code and output, validated every SAT
model on the original clauses and compared each UNSAT answer with
[the earlier evidence](sc2025-seventh.md). A second pass extracted the
inputs again, checked their IDs, dimensions and model digests, and
verified all 183 saved assignments across 1,918,074,347 clauses in
45,503,427,860 bytes of DIMACS. The run measured decisions. It did not generate
fresh end-to-end certificates for all UNSAT answers or establish an
official competition score.

For each input the wall clock started before launching the entry point
and stopped after it exited. That includes recognition, parsing, search,
output and any helper work. Decompression, GBD checks and independent
model replay were outside that clock. Up to eight independent inputs
ran concurrently on a shared Mac. Queue order and memory limits only
affected when a trial started.

### Affine comparison

The entry point checks for two linked conjunctions in the DIMACS prefix.
This only determines whether to try the [comparison driver](../benchmarks/affine_miter/README.md).
An inconclusive comparison falls through to regular Wassat on the same clock.
The only successful comparison was `test_v7_r12_vr10_c1_s18160.smt2-stp212`,
in 653.22 seconds. Its arithmetic check used exact fractions and its
Boolean check used a C++ circuit reader, STP 2.1.2 for CNF export and
drat-trim to verify local proofs. The driver verified 2,036 implications,
including 936 primary implications and 1,100 local Wassat proofs.
The SHA-256 of its diagnostic log was
`91b023525efebbec75b886e43589c94c56cfeeb647f7b3b4edf548534da92c98`.

In a separate control we ran the same release and settings directly on
this DIMACS file with `--fast --sequential`. The first control's logging
check incorrectly expected the entry script in the direct launch.
After correcting the check, a repeat hit the 5,000-second cutoff with
no answer. Neither control contributes to the fixed-entry ledger.

## Audit and replay

From the bit directory, run the following commands.

```sh
python3 benchmarks/sc2025_uniform.py
python3 benchmarks/sc2025_uniform_test.py
```

The auditor checks the [400 rows](sc2025-uniform.csv), identities,
verdicts, manifest references, exit codes and cutoffs. The output digest
covers uncompressed stdout. A blank lane means the output supplied no
lane label. With the local run directory available, add
`--outputs "$RUN_DIRECTORY"` to compare the CSV with `settings.json`,
`results.jsonl`, the compressed models and the UNSAT output files.
This checks stored bytes. Rechecking the assignments also requires
the original formulas.

For a replay using the recorded builds, set `WASSAT` to the solver path,
`AFFINE_CIRCUIT` to the comparison executable, `AFFINE_CHECKER` to
drat-trim and `AFFINE_EXPORTER` to the CNF-only STP exporter. The following
command checks all four digests, supplies the recorded environment and
executes the entry point. The caller supplies the wall limit and validates
the output.

```sh
python3 benchmarks/sc2025_uniform.py --replay "$CNF"
```

To measure a new build, compile from the repository root and follow the
[helper build instructions](../benchmarks/affine_miter/README.md). Run in
a clean shell with the helper variables above set to absolute paths.

```sh
bin/tungsten compile bits/tungsten-wassat/bin/wassat.w --out /tmp/wassat --release --fast --clang --lto
cd bits/tungsten-wassat
set -a
. benchmarks/sc2026-long.env
set +a
WASSAT=/tmp/wassat WASSAT_ADAPTIVE_SEARCH=1 WASSAT_PROFILE=1 benchmarks/sc2025_entry.py "$CNF"
```

For the standalone control use the same settings and replace the entry
point with `/tmp/wassat "$CNF" --fast --sequential`.
