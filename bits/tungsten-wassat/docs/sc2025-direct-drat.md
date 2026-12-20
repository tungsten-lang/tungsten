# SC2025 direct DRAT generation

Wassat generated **179 independently verified proofs out of 216**
under 5,000 seconds per input. The longest successful generation was
`b19_1` at 661.28 seconds. The proofs total 27.73 GB before compression.
The successful set includes all 59 inputs previously recorded as Wassat
DRAT and 120 whose earlier evidence took another form. The longest combined
generation and replay time was 3,948.22 seconds for
`oski15a01b39s_opt`.

The [ledger](sc2025-direct-drat.csv) covers each of the 216 UNSAT inputs
from the [standalone run](sc2025-standalone.md) exactly once. The earlier
399 decisions came from one fixed configuration. The proof ledger combines
419 attempts with proof modes selected per input. The verified proofs came
from 33 release builds.

## Progress since `9d72d0826`

The third pass preserved all 165 earlier proofs and added **14 of the
remaining 51**. It recorded 27 further attempts across 16 inputs.
The slowest new generation took 329.86 seconds.

The longest combined time for a new proof was 1,618.99 seconds
for `oisc-subrv-and-nested-12`, including 1,446.56 seconds of replay.

| New proof | Mode | Generation (s) | Replay (s) |
| --- | --- | ---: | ---: |
| `lec_mult_CvW_11x10` | `--circuit-drat` | 0.33 | 21.96 |
| `veer_axi_yosyshq_appnote_123_veer_axi-p06_transition` | `--closure-drat` | 1.27 | 67.54 |
| `ncc_none_2_17_4_3_0_0_435991723` | `--resolution-drat` | 2.36 | 5.10 |
| `ramsey_3_6_19.normalised` | `--ramsey-drat` | 7.16 | 201.23 |
| `ramsey_3_6_18.normalised` | `--ramsey-drat` | 7.85 | 182.47 |
| `ncc_none_21015_5_3_3_0_0_11` | `--tables-drat` | 7.88 | 2.22 |
| `oisc-subrv-sll-nested-8` | `--cases-drat` | 18.94 | 84.36 |
| `bob12s09-opt` | `--drat` | 36.40 | 37.23 |
| `pj2013_k9` | `--closure-drat` | 50.58 | 9.97 |
| `UR-15-10p0` | `--drat` | 67.92 | 153.10 |
| `oisc-subrv-and-nested-11` | `--cases-drat` | 114.86 | 1,199.95 |
| `oisc-subrv-and-nested-12` | `--cases-drat` | 172.43 | 1,446.56 |
| `brocard_problem_large` | `--closure-drat` | 223.05 | 72.00 |
| `contest04-lksat-n1100-m7545-k4-l4-s310659001.sat05-524.reshuffled-07` | `--drat` | 329.86 | 332.30 |

The first search on `pj2013_k9` timed out after 640 seconds. Proving
gate equivalences first let Wassat finish that input in 50.58 seconds.
The first two attempts on `oisc-subrv-sll-nested-8` hit output caps.
Following only the substitutions needed for conflicts or the final
search kept the successful proof below 650 MB.

On `lec_mult_CvW_11x10`, the prefix checker could not replay the first
proof. Omitting inputs forced true by earlier clauses cut the proof from
131.1 MB to 60.8 MB. The checker verified all 2,097,152 steps of that
smaller proof. We stopped the fallback replay of the first proof.

Two inputs tried this pass still lack verified proofs. Both hit local
output caps. On `linked_list_swap_contents_safety_unwind50`, two
experimental search modes reached 96 and 150 MiB. On
`aaai10-planning-ipc5-pathways-17-step20`, the limit was 300 MiB.
The other 35 unresolved inputs were outside this pass. Two short
preprocessing profiles on `veer_axi` are outside the ledger.

| Result | Inputs |
| --- | ---: |
| Verified against original DIMACS | 179 |
| Generated without successful replay | 0 |
| Tried without an eligible proof | 34 |
| No completed trial | 3 |

Two inputs were deferred under host load and resource limits, including
the 44.9-million-variable `pj2002_k500`. The Bivium input was excluded.
The 34 unsuccessful inputs include short exploratory trials, declines
and resource limits. These results leave open how many more would finish
with a full 5,000 seconds each.

| Proof path | Added this pass | Verified overall |
| --- | ---: | ---: |
| `--drat` | 3 | 46 |
| `--cases-drat` | 3 | 3 |
| `--closure-drat` | 3 | 3 |
| `--ramsey-drat` | 2 | 4 |
| `--circuit-drat` | 1 | 1 |
| `--resolution-drat` | 1 | 1 |
| `--tables-drat` | 1 | 1 |
| `--resource-drat` | 0 | 19 |
| `--comparisons` | 0 | 12 |
| `--matching-drat` | 0 | 11 |
| `--hall-drat` | 0 | 9 |
| `--window-drat` | 0 | 8 |
| `--order-drat` | 0 | 7 |
| `--slot-drat` | 0 | 7 |
| `--residue-drat` | 0 | 6 |
| `--mux-drat` | 0 | 5 |
| `--naked-drat` | 0 | 5 |
| `--mixed-drat` | 0 | 4 |
| `--independent-drat` | 0 | 3 |
| `--quotient-drat` | 0 | 3 |
| `--threshold-drat` | 0 | 3 |
| `--bdd-drat` | 0 | 2 |
| `--block-drat` | 0 | 2 |
| `--bva-drat` | 0 | 2 |
| `--teacher-drat` | 0 | 2 |
| `--branch-drat` | 0 | 1 |
| `--cover-drat` | 0 | 1 |
| `--latin-drat` | 0 | 1 |
| `--mycielski-drat` | 0 | 1 |
| `--obligation-drat` | 0 | 1 |
| `--overlap-drat` | 0 | 1 |
| `--path-drat` | 0 | 1 |
| `--rank-drat` | 0 | 1 |
| `--rotation-drat` | 0 | 1 |
| `--twins-drat` | 0 | 1 |
| **Total** | **14** | **179** |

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
  extension variable. Its optional `--blocked` mode also accepts an input
  pivot when every resolvent on it is tautological. It indexes every
  opposite occurrence before simplification, including proof additions.
  The optional prefix check retains propagation along a depth-first
  traversal, checking each clause before using it to force a literal.
  The `--guards` mode checks RUP on original variables only. It reuses
  propagation under a common assumption and can try a smaller database
  of already checked clauses before falling back to the full formula.
  It accepts up to 16 million input variables. The newest build discards
  temporary clauses and watches when the branch assumption changes.
  The forward checker verified 112 proofs (2 with `--blocked` and 3 with `--guards`),
  `drat-trim` verified 53 and `dsr-trim` verified 14.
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
Earlier timetable and domain trials also hit runtime errors. Two early
mux proofs and one timetable proof failed replay. Two circuit checks were
stopped after spotting duplicate proof terminators. The ledger retains
all of these attempts and credits only independently checked proofs.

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
python3 competition/check_extensions_test.py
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
checker on the original input. Build the forward checker with
`c++ -O3 -std=c++17 competition/check_extensions.cpp -o check_extensions`
and put its directory on `PATH`. Proof archives and binaries stay outside
Git. A later build may take a different search path.

```sh
gzip -dc "$proofs/$instanceid.drat.gz" > proof.drat
case "$checker" in
  "check_extensions --blocked") check_extensions input.cnf proof.drat --blocked ;;
  "check_extensions --guards") check_extensions input.cnf proof.drat --guards ;;
  *) "$checker" input.cnf proof.drat ;;
esac
```

## Proof construction

* `--circuit-drat` checks every input assignment of a small circuit in
  batches of 64. For each subset of inputs set to false, it writes a
  clause containing those inputs. Earlier clauses force the other inputs
  true, so propagation through the gates suffices to check each step.
* `--tables-drat` resolves linked triples, proves the surviving bits
  by splitting on the other coordinates, and lifts a proof of the
  remaining constraints. `--resolution-drat` handles shared links by
  enumerating the assignments excluded by each resolution cover.
* `--closure-drat` records how gate outputs become equivalent. It proves
  both implications, splitting on selectors and parity inputs when
  necessary. Wassat then writes the simplified clauses and continues
  the proof through preprocessing and CDCL search on those clauses.
* `--cases-drat` splits an ordered circuit on a disjunction and proves
  the substitutions needed in each branch. Every local clause includes
  the negation of the branch assumption. Once all branches fail, unit
  propagation closes the original assertion.

* `--mixed-drat` completes one-sided gate definitions with blocked clauses
  before proving the circuit equivalences. `--bdd-drat` names decision
  nodes with fresh multiplexers and proves products by splitting on the
  first remaining input.
* `--obligation-drat` first resolves unconditional demands. It proves
  each failed witness in depth-first order. After earlier alternatives
  have failed, the last alternative follows by propagation.
* `--teacher-drat` counts mandatory lessons and days off against available
  teaching periods. It explicitly proves exclusions between assignments
  that require the same teacher at the same time.
* `--overlap-drat` assigns credit to the first true choice in each row.
  A saturated count forces every choice to receive credit in every row
  it covers. `--path-drat` uses the same argument after deriving that every
  path value must occur.
* `--independent-drat` proves a bound for each connected component of a
  conflict graph using Wassat under a temporary assumption. Each learned
  clause includes the negated assumption. A tree of prefix counts carries
  the resulting bounds into the original count automaton.
* `--block-drat` derives parity constraints on the selected columns of
  disjoint blocks. `--twins-drat` groups signed alternatives with identical
  conflicts, proves their exclusions and closes the search branches.
* `--ramsey-drat` sorts up to four neighborhoods. It exchanges vertices
  only when their earlier edges agree and derives every affected clique
  clause on the new wires.
  `--mycielski-drat` recolors vertices using their shadows and proves that
  the reserved colors cannot fit in the original palette.
* `--naked-drat` follows longer chains of forced Sudoku placements.
  `--latin-drat` can recover missing line coverage from pair exclusions
  and retain permutation clauses when the cycle reduction does not apply.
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
