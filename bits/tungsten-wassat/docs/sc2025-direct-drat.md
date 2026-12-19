# SC2025 direct DRAT generation

Wassat generated **139 independently verified proofs out of 216**
under 5,000 seconds per input. The longest successful generation was
`b19_1` at 661.28 seconds. The proofs total 11.81 GB before compression.
The successful set includes all 59 inputs previously recorded as Wassat
DRAT and 80 whose earlier evidence took another form. Even adding the
separate checker time to each accepted generation, the largest sum was
3,948.22 seconds for `oski15a01b39s_opt`.

The [ledger](sc2025-direct-drat.csv) covers each of the 216 UNSAT inputs
from the [standalone run](sc2025-standalone.md) exactly once. The earlier
399 decisions came from one fixed configuration. This proof pass used
12 release builds across 355 attempts, with proof modes selected per
input. Two early mux proofs failed replay. Fresh proofs from the fixed
implementation passed for both inputs.

| Result | Inputs |
| --- | ---: |
| Verified against original DIMACS | 139 |
| Generated without successful replay | 0 |
| Tried without an eligible proof | 72 |
| No completed trial | 5 |

Four inputs were deferred under host load and memory limits, including
the 44.9-million-variable `pj2002_k500`. The Bivium input was excluded.
The 72 unsuccessful inputs include short exploratory trials, declines,
and resource limits. These results leave open how many more would finish
with a full 5,000 seconds each.

| Proof path | Verified inputs |
| --- | ---: |
| `--drat` | 39 |
| `--resource-drat` | 19 |
| `--comparisons` | 12 |
| `--matching-drat` | 11 |
| `--hall-drat` | 9 |
| `--window-drat` | 8 |
| `--order-drat` | 7 |
| `--slot-drat` | 7 |
| `--residue-drat` | 6 |
| `--mux-drat` | 5 |
| `--naked-drat` | 4 |
| `--quotient-drat` | 3 |
| `--threshold-drat` | 3 |
| `--bva-drat` | 2 |
| `--branch-drat` | 1 |
| `--cover-drat` | 1 |
| `--rank-drat` | 1 |
| `--rotation-drat` | 1 |

## What counts

* Wassat reads the original DIMACS input and writes a fresh DRAT proof.
  No external solver, exporter, arithmetic checker or stored witness
  participates in generation. A decision, a published verdict or a proof
  in another format earns no credit here.
* The wall clock starts before process launch and stops after Wassat
  exits. It includes DIMACS parsing, preprocessing, search and proof
  output. Wassat must exit 20, print a valid UNSAT verdict and finish a
  nonempty proof in strictly less than 5,000 seconds. Input decompression,
  identity checks, proof replay and archiving are outside this interval.
* A separate process checks the proof against the same original input.
  A successful exit and a positive verification message are both required.
  The checkers were `drat-trim`, `dsr-trim` and the repository's
  [forward DRAT checker](../competition/check_extensions.cpp). The last
  accepts addition-only ASCII proofs with RUP steps and RAT on the newest
  extension variable. It uses no solver-specific inference rules. It
  verified 86 proofs, `drat-trim` verified 47 and `dsr-trim` verified six.
* A row counts at most once. Times describe one successful generation
  and its replay. They exclude unsuccessful trials. The attempts columns
  count every completed generation trial, including retries. Wall times
  were measured locally with other jobs running and are not competition
  scores.

## Reading the ledger

`verified` means a proof passed replay. `unverified` means at least one
eligible proof was generated but none passed replay. `no_proof` means
none of the completed trials produced an eligible proof. `not_run` means
there was no completed trial. The latter two categories include incomplete
coverage. Many exploratory trials had shorter deadlines or file size caps.

For each input, `attempts` is the sum of `generated`, `unknown`, `timeout`,
`write_limit`, `resource_stop` and `error`. A generated proof may still fail
verification. The write-limit column includes capped trials where Wassat
reported a proof write failure. Timeouts refer to the individual trial's
budget. The memory monitor stopped `g2-T49.2.0` when the host's free and
file-backed memory fell below the reserve. The error on
`x-epic_a19-p16_step` was a typed array exceeding the runtime's index limit.
The remaining fields describe only the accepted proof. Hashes are SHA-256
of the executable, decompressed DIMACS, uncompressed proof and checker.
`wall_s` measures generation and `check_s` measures independent replay.

## Reproduction

From the bit directory, run the ledger audit with Python 3. For the
optional archive audit, supply a directory containing
`<instanceid>.drat.gz` for each verified row. The audit checks the size
and digest of every decompressed proof. It does not replay inference steps.

```sh
python3 benchmarks/sc2025_drat.py
python3 benchmarks/sc2025_drat.py --proofs /path/to/confirmed
python3 benchmarks/sc2025_drat_test.py
python3 spec/direct_drat_test.py /path/to/wassat /path/to/drat-trim
```

To generate another proof, use a release build, clear inherited
`WASSAT_*` settings and apply the row's JSON `env` values. For mode
`drat` use the first command. For other modes substitute the ledger's
`mode` in the second command. Use a fresh destination for each run.

```sh
wassat input.cnf --sequential --drat proof.drat
wassat certify input.cnf --"$mode" proof.drat
```

To replay an archived proof, decompress it first and run the recorded
checker on the original input. Proof archives and binaries stay outside
Git. The released binaries changed during development, so a later build
may take a different search path.

```sh
gzip -dc "$proofs/$instanceid.drat.gz" > proof.drat
"$checker" input.cnf proof.drat
```

## Proof construction

* `--matching-drat` follows the forced units for exact-one rows. It
  derives a parity contradiction on an odd component or counts rows on
  the two sides of an imbalanced bipartite component. `--residue-drat`
  uses a sparse XOR tree for complete parity tables.
* `--hall-drat` reconstructs conflicting choices from signed domains.
  `--slot-drat` proves the all-different restrictions used by the search.
  It counts occupied columns under the current decisions, then rules out
  outsiders from fully occupied sets. `--resource-drat` also handles
  reordered relays with signed choices.
* `--window-drat` and `--mux-drat` translate clauses learned in local
  circuit comparisons back to the original variables, carrying the
  assumptions of each comparison into the proof.
* `--comparisons` gives outstanding goals one more conflict budget when
  producing a proof. The last of the 12 comparison proofs used
  `WASSAT_SAVED_POS=0` to change the initial search polarity.
* `--threshold-drat` derives prefix bounds from an ordered decision
  diagram and a partition of input variables into mutually exclusive
  groups. Only partially visited groups need explicit disjunctions.
* With sequential `--drat`, `WASSAT_DRAT_ARM=light` or `heavy` selects
  one preprocessing path and preserves its proof prefix for the search.
  The default invocation does not require this setting.
