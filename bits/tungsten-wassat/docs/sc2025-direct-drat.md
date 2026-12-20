# SC2025 direct DRAT generation

Wassat generated **192 independently verified proofs out of 216**
under 5,000 seconds per input. The longest successful generation was
`2018D_VexRiscv-regch0-20-p1_step` at 1,429.98 seconds. The proofs total 42.02 GB before compression.
The successful set includes all 59 inputs previously recorded as Wassat
DRAT and 133 whose earlier evidence took another form. The longest combined
generation and replay time was 3,948.22 seconds for
`oski15a01b39s_opt`.

The [ledger](sc2025-direct-drat.csv) covers each of the 216 UNSAT inputs
from the [standalone run](sc2025-standalone.md) exactly once. The earlier
399 decisions came from one fixed configuration. The proof ledger combines
441 attempts with proof modes selected per input. The verified proofs came
from 41 release builds.

## Progress since `b7dd69b6e`

The fifth pass preserved all 189 earlier proofs and added **3 of the
remaining 27**. It recorded 8 further attempts across 4 inputs.
The longest combined time for a new proof was 3,705.88 seconds
for `g2-hwmcc15deep-oski15a10b10s-k20`, including independent replay.

| New proof | Mode | Generation (s) | Replay (s) |
| --- | --- | ---: | ---: |
| `spg_300_300` | `--sum-drat` | 0.325 | 3.476 |
| `baseballcover12with25_and5positions` | `--quota-drat` | 0.353 | 6.493 |
| `g2-hwmcc15deep-oski15a10b10s-k20` | `--trace-drat` | 689.088 | 3,016.794 |

Each row shows one verified run. All times are wall seconds.

* `spg_300_300` needs two counts of at least 210. A local exclusion
  forbids three events from occurring together. By counting one state
  twice and the other once, Wassat derives an upper bound strictly
  below the required 630. The checker accepted 1,591,281 additions.
* `baseballcover12with25_and5positions` needs 321 weighted hits. The
  25 highest player scores sum to 320. The proof derives both sides
  from the input counters in 4,380,321 additions. The first timed
  trial hit a type error in weight scaling. Both trials are recorded.

The resource monitor stopped the first two `SAT_dat.k100-24_1_rule_2`
trials. The second reached the disk reserve after 1,726 seconds.
The third used learned-clause shrinking and stopped at a higher disk
reserve after 390 seconds to leave room for the other hardware proof.
None produced a complete direct proof.

For `g2-hwmcc15deep-oski15a10b10s-k20`, we stopped the first proof
attempt as its intermediate file grew past 1 GB in 83 seconds.
The revised writer translates one segment at a time. A diagnostic
with a 425 MiB per-file limit completed ten of the 18 checks before
the writer reached its limit. We then enabled chronological backtracking
and clause shrinking for the projected search. Wassat finished all 18
checks in one invocation. The independent checker verified 12,083,039
additions, including 4,750,176 RAT steps.

This pass tried 4 of the 27 previously unresolved inputs. The
other 23 retained their previous records. Small diagnostic runs
and fixture tests are outside the timing ledger. The following totals
cover all five passes.

| Result | Inputs |
| --- | ---: |
| Verified against original DIMACS | 192 |
| Generated without successful replay | 0 |
| Tried without an eligible proof | 22 |
| No completed trial | 2 |

The 44.9-million-variable `pj2002_k500` was deferred for resource
reasons. The Bivium input was excluded. The 22 unsuccessful inputs include
short exploratory trials, declines and resource limits. Some inputs
have yet to run for a full 5,000 seconds.

| Proof path | Added this pass | Verified overall |
| --- | ---: | ---: |
| `--quota-drat` | 1 | 1 |
| `--sum-drat` | 1 | 1 |
| `--trace-drat` | 1 | 1 |
| `--drat` | 0 | 51 |
| `--resource-drat` | 0 | 19 |
| `--comparisons` | 0 | 12 |
| `--matching-drat` | 0 | 11 |
| `--hall-drat` | 0 | 9 |
| `--slot-drat` | 0 | 9 |
| `--window-drat` | 0 | 8 |
| `--order-drat` | 0 | 7 |
| `--residue-drat` | 0 | 6 |
| `--mux-drat` | 0 | 5 |
| `--naked-drat` | 0 | 5 |
| `--cases-drat` | 0 | 4 |
| `--mixed-drat` | 0 | 4 |
| `--ramsey-drat` | 0 | 4 |
| `--closure-drat` | 0 | 3 |
| `--independent-drat` | 0 | 3 |
| `--quotient-drat` | 0 | 3 |
| `--threshold-drat` | 0 | 3 |
| `--adder-drat` | 0 | 2 |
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
| **Total** | **3** | **192** |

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
  The forward checker verified 120 proofs (2 with `--blocked`,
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

* `--sum-drat` proves each local adder identity by enumerating its
  inputs and resolving the remaining bits. It introduces thresholds
  for binary counts and combines the two trees from the leaves up.
  A resolved triple saves one unit. Each occurrence is consumed once.
  Discarding unmatched terms at large subtrees weakens the bound, so
  the final bound must still contradict the two lower limits.
* `--quota-drat` rounds the weights found by the coverage solver and
  checks the gap again using integer arithmetic. Prefix counters track
  eligible hits and their weighted sum. Each selector contributes at
  most the kth largest score plus any excess above that score. Charging
  every excess and at most k base scores gives the upper bound.
* `--trace-drat` introduces full AND gates for the implications
  licensed by an ordered circuit. Each suffix of checks guards its
  own input equalities. Wassat pushes word comparisons through banks
  of multiplexers and proves equivalence one bit at a time. It
  reuses one solver across the projected checks, shrinks learned clauses
  and translates each proof segment back to the extension variables.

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
