# SC2025 direct DRAT generation

Wassat generated **212 independently verified proofs out of 216**
under 5,000 seconds per input. The longest successful generation was
`2018D_VexRiscv-regch0-20-p1_step` at 1,429.98 seconds.
The proofs total 80.57 GB before compression.
The successful set includes all 59 inputs previously recorded as Wassat
DRAT and 153 whose earlier evidence took another form. The longest combined
generation and replay time was 3,948.22 seconds for
`oski15a01b39s_opt`.

The [ledger](sc2025-direct-drat.csv) covers each of the 216 UNSAT inputs
from the [standalone run](sc2025-standalone.md) exactly once. The earlier
399 decisions came from one fixed configuration. The proof ledger combines
484 attempts with proof modes selected per input. The verified proofs came
from 52 release builds.

## Eighth pass since `e2c8733fb`

This pass preserved all 211 earlier proofs and added **1 of the remaining
five**. Wassat made 8 new attempts on four inputs. The Bivium input
was excluded.

| New proof | Mode | Generation (s) | Replay (s) |
| --- | --- | ---: | ---: |
| `snw_16_8_preOpt_pre` | `--drat` | 151.821 | 97.852 |

The sorting network used `--sequential --drat` with
`WASSAT_DRAT_ARM=heavy`. Its earlier 150-second trial used a different
configuration. The new run included preprocessing in the proof.

The closure run on `SAT_dat.k100-24_1_rule_2` used the normal adaptive
defaults for large sparse networks. Wassat recorded the local case
splits for each gate equivalence, proved the rewritten clauses before
probing and mapped the search proof back to the original variables.
The search can now recycle learned clause indices after writing their
deletions. A separate regression covers parity inputs that cancel when
their wires become equivalent.

Wassat wrote 6,430,482,194 bytes of ASCII DRAT to a 1,662,145,357-byte
gzip archive in 2,694.69 seconds. The decompressed SHA-256 is
`f0744da597012a719603a8bbfcbc8a7868dc161876faaa5da5359c1f67a3ec28`.
Replays stopped on memory pressure or hit elapsed-time limits that
included machine sleep. The longest `dsr-trim` run spent about 142
active minutes on verification before the memory guard stopped it.
The last `drat-trim` replay was stopped at 21.60% when work paused.
The proof awaits a successful replay and earns no credit in the table.

Two other inputs had no complete proof. On `test_v7_r12_vr10_c1_s18160.smt2-stp212`,
the closure generator declined the formula. The heavy preprocessing run
timed out at 900 seconds. The memory guard stopped the light run after
637.66 seconds when the machine began swapping. On
`ramsey_3_7_23.normalised`, the structural Ramsey generator declined
the formula and the scout trial reached 480 seconds. These trials
did not exhaust the competition budget.

## Seventh pass since `c6a57e0cb`

The seventh pass preserved all 204 earlier proofs and added **7 of the
remaining 12**. It recorded 17 further attempts across 8 inputs.
The longest new generation took 968.93 seconds for
`stb_664_50.apx_2_DC-ST`. Its replay ran concurrently.

| New proof | Mode | Generation (s) | Replay (s) |
| --- | --- | ---: | ---: |
| `mod4block_3vars_7gates` | `--synthesis-drat` | 0.502 | 19.148 |
| `lockchart-group3-L11-K23-p4d3j1.normalised` | `--chart-drat` | 16.514 | 720.252 |
| `pj2002_k500` | `--fold-drat` | 21.183 | 96.343 |
| `ramsey_3_7_24.normalised` | `--ramsey-drat` | 27.485 | 669.081 |
| `lockchart-group3-L13-K26-p4d3j1.normalised` | `--chart-drat` | 33.681 | 1,109.446 |
| `lockchart-group3-L15-K29-p4d3j1.normalised` | `--chart-drat` | 40.825 | 1,229.769 |
| `stb_664_50.apx_2_DC-ST` | `--obligation-drat` | 968.932 | 1,449.251 |

The three lock charts used the same release. The first replay of
the 11-lock chart stopped at a memory guard. Its completed archive
passed a fresh replay from the beginning. The same guard stopped
the first generation for the 15-lock chart. A new run finished
in 40.825 seconds.

The circuit synthesis proof rules out a seven-gate implementation.
The 44.9-million-variable `pj2002_k500` circuit needed a larger
checker allocation. Its proof uses ordinary DRAT additions.

Wassat streamed the argumentation proof to a gzip archive. Independent
replay ran concurrently, reading complete additions as they became
available. The replay time includes any wait for new proof data.
The input and decompressed proof hashes matched the final artifacts.
The sum of generation and replay times therefore counts some time twice.

For the 24-vertex Ramsey graph, the first attempt reached a 3,600 MiB
file limit. Two compressed proofs finished in under 30 seconds each.
Both early replays stopped during the degree checks. Wassat now proves
the degree limits before introducing copies of the graph, which lets
the checker use the original clique clauses directly. A memory guard
interrupted the next replay after 46.3 million additions. The final
proof marks the start of the reduced search. The checker can try unit
propagation on the verified clauses of that search first, with fallback
to the full database.

The first closure attempt on `SAT_dat.k100-24_1_rule_2` reached the
variable limit before search. A longer attempt returned UNKNOWN after
the machine slept. A memory guard stopped two further runs after
1,540.69 and 2,088.02 seconds. Both ran with packed variables.
Wassat renumbers variables after elimination, checks each proposed
shift by unit propagation and translates the proof back to the original
numbering. The last run released the memory mapping for each proof
segment before continuing the search. The memory guard also stopped
that run after a long clock gap and an increase in swap activity.
The monotonic timer recorded 4,496.13 seconds, but more than 5,000
seconds of calendar time elapsed. No complete proof was produced.

## Coverage across all eight passes

| Result | Inputs |
| --- | ---: |
| Verified against original DIMACS | 212 |
| Generated without successful replay | 1 |
| Tried without an eligible proof | 2 |
| No completed trial | 1 |

The Bivium input was excluded. These other inputs still lack a
verified direct proof. Some received only short exploratory trials.

* `SAT_dat.k100-24_1_rule_2`
* `ramsey_3_7_23.normalised`
* `test_v7_r12_vr10_c1_s18160.smt2-stp212`

| Proof path | Added this pass | Verified overall |
| --- | ---: | ---: |
| `--drat` | 1 | 52 |
| `--resource-drat` | 0 | 19 |
| `--comparisons` | 0 | 12 |
| `--product-drat` | 0 | 12 |
| `--matching-drat` | 0 | 11 |
| `--hall-drat` | 0 | 9 |
| `--slot-drat` | 0 | 9 |
| `--window-drat` | 0 | 8 |
| `--order-drat` | 0 | 7 |
| `--residue-drat` | 0 | 6 |
| `--mux-drat` | 0 | 5 |
| `--naked-drat` | 0 | 5 |
| `--ramsey-drat` | 0 | 5 |
| `--cases-drat` | 0 | 4 |
| `--mixed-drat` | 0 | 4 |
| `--chart-drat` | 0 | 3 |
| `--closure-drat` | 0 | 3 |
| `--independent-drat` | 0 | 3 |
| `--quotient-drat` | 0 | 3 |
| `--threshold-drat` | 0 | 3 |
| `--adder-drat` | 0 | 2 |
| `--bdd-drat` | 0 | 2 |
| `--block-drat` | 0 | 2 |
| `--bva-drat` | 0 | 2 |
| `--obligation-drat` | 0 | 2 |
| `--teacher-drat` | 0 | 2 |
| `--branch-drat` | 0 | 1 |
| `--circuit-drat` | 0 | 1 |
| `--cover-drat` | 0 | 1 |
| `--fold-drat` | 0 | 1 |
| `--latin-drat` | 0 | 1 |
| `--mycielski-drat` | 0 | 1 |
| `--overlap-drat` | 0 | 1 |
| `--path-drat` | 0 | 1 |
| `--quota-drat` | 0 | 1 |
| `--rank-drat` | 0 | 1 |
| `--resolution-drat` | 0 | 1 |
| `--rotation-drat` | 0 | 1 |
| `--sum-drat` | 0 | 1 |
| `--synthesis-drat` | 0 | 1 |
| `--tables-drat` | 0 | 1 |
| `--trace-drat` | 0 | 1 |
| `--twins-drat` | 0 | 1 |
| **Total** | **1** | **212** |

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
  A `c wassat subtree` comment limits this traversal to the next unit.
  The checker derives that unit before returning to the root and then
  requires a fresh pivot for subsequent RAT additions.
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
  The `--large` option raises the variable limit to 75 million.
  It uses the same forward checks and can require several gigabytes of memory.
  The forward checker verified 139 proofs (2 with `--blocked`,
  3 with `--guards`, 1 with `--guards=3` and 1 with `--large`),
  `drat-trim` verified 57 and `dsr-trim` verified 16.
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
  "check_extensions --large") check_extensions input.cnf proof.drat --large ;;
  "check_extensions --blocked") check_extensions input.cnf proof.drat --blocked ;;
  "check_extensions --guards") check_extensions input.cnf proof.drat --guards ;;
  "check_extensions --guards=3") check_extensions input.cnf proof.drat --guards=3 ;;
  *) "$checker" input.cnf proof.drat ;;
esac
```

For the new `--obligation-drat`, `--ramsey-drat` and `--closure-drat`
runs with compression, the output name was `proof.drat.gz`. Wassat writes
concatenated gzip members. The ledger counts and hashes the decompressed
ASCII proof, including comments.

## Proof construction

* `--chart-drat` names each legal key and each set of depths contained
  in a lock. Conditional permutations reflect the depths and reverse
  the positions to remove equivalent choices of the first key. The
  proof rederives the constraints after each permutation. A depth-first
  search excludes the remaining assignments by unit propagation.
* `--synthesis-drat` tracks which pairs of input rows each gate can
  distinguish. Some primary input must feed two gates. Fixing it to
  zero lets the proof bypass both gates. The remaining slots must
  distinguish all row pairs required by the two outputs. The search
  considers every source pair and truth table up to inversion.
* `--fold-drat` names each distinct AND gate once and proves only
  the directions of implication supported by the original clauses.
  The asserted output then forces the root of the smaller circuit.
  Wassat translates its own search proof back to those new wires.

* `--product-drat` reads ordered gates and simulates the two output
  cones to propose half and full adders. It introduces new gates for
  two addition schedules. When a circuit uses radix-four Booth
  recoding, local truth tables justify each digit and its signed
  carry corrections. Unary counters prove equality of the two
  schedules one column at a time.
  Wassat then proves candidate wire matches in both directions under
  assumptions. It uses only proved matches to restrict the remaining
  search to the gates above them. A final unguarded refutation closes
  the original comparison. A `c wassat separate N` comment lets the
  forward checker stop propagating across the boundary between gate
  variables and auxiliary counters. This drops premises from unit
  propagation and leaves all RAT occurrences intact.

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
  Large sparse networks can use bounded elimination and packed variable
  indices. The translation preserves additions and deletions.
* `--cases-drat` splits an ordered circuit on a disjunction and proves
  the substitutions needed in each branch. Every local clause includes
  the negation of the branch assumption. Once all branches fail, unit
  propagation closes the original assertion.

* `--mixed-drat` completes one-sided gate definitions with blocked clauses
  before proving the circuit equivalences. `--bdd-drat` names decision
  nodes with fresh multiplexers and proves products by splitting on the
  first remaining input.
* `--obligation-drat` first resolves unconditional demands. Use a
  `.drat.gz` output path to compress the ASCII stream during generation.
  Each completed branch is written in postorder. The solver keeps
  the current path and a fixed-size output buffer. It proves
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
  clause on the new wires. A second strategy handles triangle-free graphs
  at the degree bound. In the 24-vertex instance, no vertex can have seven
  neighbors because they would form an independent set. If a vertex has
  degree at most five, take 18 of its nonneighbors. Otherwise every
  vertex has degree six and its 17 nonneighbors span at most 36 edges.
  In either case, an independent set of six among the nonneighbors would
  extend to seven by adding the selected vertex. Wassat rules out both
  smaller graphs after sorting up to six rows in each.
* `--mycielski-drat` recolors vertices using their shadows and proves that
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
