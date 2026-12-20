# SC2025 direct DRAT generation

Wassat generated **189 independently verified proofs out of 216**
under 5,000 seconds per input. The longest successful generation was
`2018D_VexRiscv-regch0-20-p1_step` at 1,429.98 seconds. The proofs total 40.77 GB before compression.
The successful set includes all 59 inputs previously recorded as Wassat
DRAT and 130 whose earlier evidence took another form. The longest combined
generation and replay time was 3,948.22 seconds for
`oski15a01b39s_opt`.

The [ledger](sc2025-direct-drat.csv) covers each of the 216 UNSAT inputs
from the [standalone run](sc2025-standalone.md) exactly once. The earlier
399 decisions came from one fixed configuration. The proof ledger combines
433 attempts with proof modes selected per input. The verified proofs came
from 38 release builds.

## Progress since `b36b188fa`

The fourth pass preserved all 179 earlier proofs and added **10 of the
remaining 37**. It recorded 14 further attempts across 10 inputs.
The slowest new generation took 1,429.98 seconds.

The longest combined time for a new proof was 2,548.11 seconds
for `oisc-subrv-and-nested-15`, including 1,534.25 seconds of replay.

| New proof | Mode | Generation (s) | Replay (s) |
| --- | --- | ---: | ---: |
| `multiplier_15bits__miter_23` | `--adder-drat` | 0.21 | 0.86 |
| `multiplier_16bits__miter_22` | `--adder-drat` | 0.24 | 1.02 |
| `bp4_CB_CSO_LP_FPBEQ_FPBLE.normalised` | `--slot-drat` | 2.15 | 288.90 |
| `linked_list_swap_contents_safety_unwind50` | `--drat` | 6.96 | 13.05 |
| `bp4_CB_LP_FPBLE.normalised` | `--slot-drat` | 31.99 | 1,112.40 |
| `aaai10-planning-ipc5-pathways-17-step20` | `--drat` | 74.38 | 126.22 |
| `g2-T49.2.0` | `--drat` | 402.74 | 23.87 |
| `oisc-subrv-and-nested-15` | `--cases-drat` | 1,013.86 | 1,534.25 |
| `valves-gates-1-k617-unsat.shuffled-as.sat03-412` | `--drat` | 1,427.92 | 833.41 |
| `2018D_VexRiscv-regch0-20-p1_step` | `--drat` | 1,429.98 | 295.81 |

Both multiplier proofs also passed `dsr-trim` in 12.25 and 19.04 seconds.
Their supplemental `drat-trim` runs hit a 220-second cap. The table lists
the original successful checks. All times are wall seconds.

The raw scout opening kept the linked-list proof below 7 MB after an
earlier 240 MiB attempt ran out of space. Increasing the output cap on
the planning input gave the heavy preprocessing path room to finish.

The two slot problems share all-different constraints. Wassat first
reused a separate counter for each distinct set of rows. On the larger
input the search needed 170,980 counts over 2,553 sets after initial
filtering. A single counter selected by the search path handled all of
them. Proving exclusions in groups reduced that proof from 700 MB to
253 MB. We stopped the earlier, slower replays for both slot problems.
Diagnostic runs on smaller inputs are outside the ledger.

The case proof for `oisc-subrv-and-nested-15` contains 193,039,605
additions. We stopped two serial replay attempts to check the same
proof in parallel against the original input.

The retry on `g2-T49.2.0` completed with the memory monitor active.
Its earlier attempt was stopped to keep the host responsive. On the
valves input, `drat-trim` checked the archived proof in 833.41 seconds.
We stopped a slower replay of the same proof with `dsr-trim`.
The VexRiscv proof exceeded the earlier 1,550 MiB output limit. After
generation with a larger limit, the memory monitor stopped two concurrent
replays. A single `drat-trim` process verified the archived proof.

The other 27 unresolved inputs from the previous pass were outside
this pass. The output limits, timeouts and skipped trials below describe
the cumulative record across all passes.

| Result | Inputs |
| --- | ---: |
| Verified against original DIMACS | 189 |
| Generated without successful replay | 0 |
| Tried without an eligible proof | 24 |
| No completed trial | 3 |

Two inputs were deferred under host load and resource limits, including
the 44.9-million-variable `pj2002_k500`. The Bivium input was excluded.
The 24 unsuccessful inputs include short exploratory trials, declines
and resource limits. These results leave open how many more would finish
with a full 5,000 seconds each.

| Proof path | Added this pass | Verified overall |
| --- | ---: | ---: |
| `--drat` | 5 | 51 |
| `--slot-drat` | 2 | 9 |
| `--adder-drat` | 2 | 2 |
| `--cases-drat` | 1 | 4 |
| `--resource-drat` | 0 | 19 |
| `--comparisons` | 0 | 12 |
| `--matching-drat` | 0 | 11 |
| `--hall-drat` | 0 | 9 |
| `--window-drat` | 0 | 8 |
| `--order-drat` | 0 | 7 |
| `--residue-drat` | 0 | 6 |
| `--mux-drat` | 0 | 5 |
| `--naked-drat` | 0 | 5 |
| `--mixed-drat` | 0 | 4 |
| `--ramsey-drat` | 0 | 4 |
| `--closure-drat` | 0 | 3 |
| `--independent-drat` | 0 | 3 |
| `--quotient-drat` | 0 | 3 |
| `--threshold-drat` | 0 | 3 |
| `--bdd-drat` | 0 | 2 |
| `--block-drat` | 0 | 2 |
| `--bva-drat` | 0 | 2 |
| `--teacher-drat` | 0 | 2 |
| `--branch-drat` | 0 | 1 |
| `--circuit-drat` | 0 | 1 |
| `--cover-drat` | 0 | 1 |
| `--latin-drat` | 0 | 1 |
| `--mycielski-drat` | 0 | 1 |
| `--obligation-drat` | 0 | 1 |
| `--overlap-drat` | 0 | 1 |
| `--path-drat` | 0 | 1 |
| `--rank-drat` | 0 | 1 |
| `--resolution-drat` | 0 | 1 |
| `--rotation-drat` | 0 | 1 |
| `--tables-drat` | 0 | 1 |
| `--twins-drat` | 0 | 1 |
| **Total** | **10** | **189** |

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
  A `c wassat tree` comment retains the links between the original and
  extension variables during prefix replay. In `--guards=3` mode, three
  workers read the original formula and proof. Each checks every step of
  its assigned blocks through the terminating unit or empty clause. Only
  earlier units can transfer between blocks. Acceptance requires all
  three checks to succeed. Allow memory for three copies of the database.
  The forward checker verified 117 proofs (2 with `--blocked`,
  3 with `--guards` and 1 with `--guards=3`),
  `drat-trim` verified 56 and `dsr-trim` verified 16.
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
`c++ -O3 -std=c++17 -pthread competition/check_extensions.cpp -o check_extensions`
and put its directory on `PATH`. Proof archives and binaries stay outside
Git. A later build may take a different search path.

```sh
gzip -dc "$proofs/$instanceid.drat.gz" > proof.drat
case "$checker" in
  "check_extensions --blocked") check_extensions input.cnf proof.drat --blocked ;;
  "check_extensions --guards") check_extensions input.cnf proof.drat --guards ;;
  "check_extensions --guards=3") check_extensions input.cnf proof.drat --guards=3 ;;
  *) "$checker" input.cnf proof.drat ;;
esac
```

## Proof construction

* `--adder-drat` starts from identical products and compares a pair of
  reductions column by column. It proves that adjacent swaps and each
  local adder preserve the count of set bits. The sum bit contributes
  one and a carry contributes two. The even thresholds of the unary
  counter pass to the next column as carry counts. Equal counts at each
  weight force the two output bits to agree, contradicting the units.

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
  On larger matrices, selectors route the first violated tight set
  or the failed matching to one shared counter. Each unselected row
  takes a private dummy slot. A selected row must take a real slot.
  If only as many real slots as selected rows remain, all of those
  slots are occupied. A single clause can exclude an entire group of
  outside hits. `--resource-drat` also handles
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
  Setting `WASSAT_DRAT_ARM=scout` starts on the original clauses with
  the bounded scout search and resumes on its trail when needed.
  The default invocation does not require this setting.
