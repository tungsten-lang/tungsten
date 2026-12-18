# SC2025 sequential coverage

The [fixed-configuration rerun](sc2025-uniform.md) measured these 399
inputs again with a single Wassat release.

Each of the **399 decisions** from the [sixth pass](sc2025-sixth.md)
now has a sequential result under 5,000 seconds. The regular Wassat
executable accounts for 398. The [affine comparison](sc2025-sixth.md#recovering-a-floating-point-contradiction)
adds one with an external STP exporter and an arithmetic check.
The slowest selection took 4,970.036 seconds on
`2018D_VexRiscv-regch0-20-p1_step`.

These local measurements combine builds, configurations and retries.
They do not establish a single competition submission score. The time
limit applies independently to each run. A model must satisfy the
original clauses, and a published SAT verdict cannot substitute for it.

## Reproduce the count

From the bit directory, run the [ledger checker](../benchmarks/sc2025_coverage.py).

```sh
python3 benchmarks/sc2025_coverage.py
python3 benchmarks/sc2025_coverage.py --csv > /tmp/sc2025-results.csv
```

It compares the 400 GBD IDs and decisions with the repository's
[archive](../../../archives/sat-results/verdicts.csv), checks that each
follow-up covers exactly the preceding open set, then applies the
[sequential replacements](sc2025-sequential.csv). A replacement keeps
the verdict and updates the run, time and evidence. A separate proof
changes only the evidence. The CSV includes one row per input, including
open rows. The script audits measurements. Replaying the evidence requires
the original formulas and the solver outputs.

## Sequential retries

The [initial ledger](sc2025-coverage.csv) selected 191 results from
the two-second parallel sweep. Of those, 177 already had matching
`seq15` decisions. The remaining 14 and three from `overlap120` needed
fresh sequential trials. The 194 replacements include the
[four independent checks](sc2025-fifth.md#four-earlier-unsat-results-checked)
of earlier UNSAT reports.

The selected runs include 396 invocations with `--sequential`, two
single-thread `sls` invocations and one affine comparison. The raw launch
records, elapsed times, return codes and input dimensions of all 398
regular selections matched the ledger. The affine log matched its
recorded hash and time.

* `serial7` used the sixth pass's suffix release with `--fast --sequential`
  and no Wassat environment overrides. It returned ten checked SAT models
  and three UNSAT results in under 40 seconds each. The remaining input
  hit the 60-second cutoff.
* `serial7-long` used the same release and the
  [second configuration](sc2025-sixth.md#search-settings) with a
  450-second cutoff. It solved `stb_792_333.apx_0` in 363.11443 seconds
  after 9,447,119 conflicts. The model satisfied all 15,478 clauses.
  Two other sequential trials with eight search strategies timed out at
  180 and 200 seconds. Three further retries were stopped after success.

The three additional runs used `--fast --sequential` with the
[long-search settings](../benchmarks/sc2026-long.env).

| Run | Input | Extra settings | Time |
| --- | --- | --- | ---: |
| `serial7-walk` | `case10` | One raw search, no preprocessing arms, 100,000 ticks in the first round | 12.58 s |
| `serial7-wide` | `case19.normalised` | Eight raw searches and two preprocessing arms taking turns, gate closure on | 4.56 s |
| `serial7-overlap` | `oski15a01b15s_opt` | None | 65.77 s |

The first two enabled profiling. Each turn used a single search worker.
The `case10` and `case19.normalised` trials each had a 360-second cutoff.
The circuit trial had a 550-second cutoff. A redundant `case10` trial was
stopped after the model check.

All new timed runs used release SHA-256
`3143dfc5db4a3996a860d2b16e7f3c868d3c417e46b37bade27ea935ac8c62b3`.
The monotonic wall clock includes parsing, search and output. Extracting
the original DIMACS and independent replay are outside the timer.

The original 183 SAT models and all 76 sequential replacements passed
fresh replay. Each check matched the GBD ID, the formula dimensions
and the SHA-256 of the uncompressed model output, then evaluated every
original clause. The final 183 models cover 1,918,074,347 clauses
in 45,503,427,860 bytes of DIMACS.

## Independent UNSAT checks

For all five set-covering inputs the solver split the search into cases.
In a separate run on each original file, Wassat produced a single proof
with `wassat INPUT --sequential --drat proof.drat`. All five passed
`drat-trim INPUT proof.drat`. The [proof ledger](sc2025-cover-proofs.csv)
records the formula and proof digests, proof sizes and elapsed times.

| Input | Decision | Proof generation | Replay |
| --- | ---: | ---: | ---: |
| `SCPC-500-1` | 127.73 s | 62.92 s | 49.08 s |
| `SCPC-500-5` | 11.05 s | 17.29 s | 13.63 s |
| `SCPC-500-12` | 84.43 s | 55.66 s | 46.94 s |
| `SCPC-500-13` | 8.74 s | 14.80 s | 10.14 s |
| `SCPC-500-14` | 15.78 s | 29.77 s | 22.27 s |

`oski15a01b15s_opt` also returned UNSAT. Wassat checked all 27,608
comparison goals on the original circuit after merging 252,298 signals.
Wassat generated a fresh 113,929,968-byte proof with
`wassat certify INPUT --comparisons proof.drat` in 127.53 seconds.
Independent drat-trim replay on the original 1,553,935 clauses passed
in 866.43 seconds. Its proof digest is in the sequential ledger.
The original DIMACS SHA-256 was
`ec4d0975a10d8f7085c82249c990bdfcc99365f72575f823d877c943bcf7fa1b`.

| Evidence across the 400 inputs | Count |
| --- | ---: |
| SAT with a model checked against the original clauses | 183 |
| UNSAT with a verified proof or certificate on the original | 89 |
| UNSAT with checked cases or projections and residual proofs | 6 |
| UNSAT with earlier mathematical or circuit checks | 10 |
| UNSAT with the affine comparison | 1 |
| Other UNSAT matching published verdicts | 110 |
| Open | 1 |

## Remaining input

`dislog_a14_x14_n24` is still open after **29 single-worker timeouts**
and **two parallel timeouts** at 5,000 seconds each. The fifth and sixth
passes recorded 11 and 8 respectively. Six [permutation trials](sc2025-seventh.csv),
three [original-input trials](sc2025-eighth.csv) and three
[portfolio trials](sc2025-portfolio.csv) also hit the deadline.
The published SAT status has no effect on the decision count.

### Permutation trials

Each trial used a fresh `--fast --sequential` process with a
[sixth-pass configuration](sc2025-sixth.md#search-settings). The six
trials ran concurrently on a shared Mac. Other activity increased late
in the runs. Each wall clock started before reordering and included
the time to restore a returned model to the original numbering.
The few milliseconds past 5,000 in the CSV include process termination.

The seed initializes Python 3.15's `random.Random`. The permutation
column selects operations in this fixed order, regardless of letter order.

1. `v` shuffles the variable IDs starting from 1 through 22,151.
2. `p` draws one bit per original variable and reverses the polarity
   if the bit is zero.
3. `c` shuffles the clauses.
4. `l` shuffles the literal order within each clause.

For each trial, regenerating the transformed DIMACS reproduced the
recorded hash. Applying the inverse variable map and comparing literal
multisets restored every original clause, including duplicate clauses.

### Follow-up on the original input

Three fresh runs used the same suffix release and the original DIMACS
with SHA-256
`5543dd604cf80ee9f1052fa7014ac370536aba152f43c9a2895a3f80535c2e5d`.
The GBD ID, 22,151 variables and 120,226 clauses matched the
[sixth-pass ledger](sc2025-sixth.csv).

* `serial7-wide` used the settings from the sequential retries above.
  Wassat alternated between eight raw searches, two preprocessed
  searches and a local search.
* [`long-serial-cdcl`](sc2025-long.md) used a single raw CDCL search
  with preprocessing arms and local search disabled.
* The [Main Track wrapper](../competition/run-main.sh) ran with
  `WASSAT_SEQUENTIAL=1`. It selected `--drat`, which limits preprocessing
  to transformations supported by the proof generator. The wrapper
  passed SAT and UNSAT controls with independent model and proof checks.
  On the open input, the timer stopped the search without a verdict.

Both fast runs used `--fast --sequential`. The profiles confirmed the
requested worker counts. An earlier attempt at each fast run was
interrupted before its deadline. Both are excluded from the timeout count.

### Standalone local search

Two standalone CPU runs stopped at Wassat's maximum of two billion
flips before the 5,000-second deadline. Both used seed 11 and returned
`UNKNOWN` with exit code 0. Neither produced a model. Neither contributes
to the timeout count.

| Release | Command options after `wassat sls INPUT` | Wall time |
| --- | --- | ---: |
| [Fifth-pass `fifth-generalwalk`](sc2025-fifth.md) | `--flips 2000000000 --seed 11` | 2,032.35 s |
| Suffix release | `--flips 2000000000 --seed 11 --pre` | 1,335.44 s |

The releases differ, so the times do not isolate the effect of
preprocessing. The preprocessed run used the same original DIMACS and
release hashes as the follow-up trials above.

### Portfolio runs

The `portfolio` subcommand preprocesses once and supports sharing learned
clauses across workers. Two runs on the original DIMACS used
`wassat portfolio INPUT --fast --threads N` with the suffix release and
no environment overrides. Both passed SAT and UNSAT controls before
the timed run. The one-worker run and the four-worker comparison each
had a separate 5,000-second wall clock including process startup, parsing
and solving. Neither produced a model. The parallel run is excluded from
the single-worker count.

A third run used the [parallel competition wrapper](../competition/run-parallel.sh)
with the same binary and no overrides. This calls the top-level
`wassat INPUT --fast` with automatic worker selection. It also passed
the two controls and reached 5,000 seconds without a verdict on the
original input. The two parallel timeouts are separate from the 29
single-worker timeouts.
