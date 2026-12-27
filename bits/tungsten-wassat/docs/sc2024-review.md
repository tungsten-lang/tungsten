# SC2024 main-track coverage

Wassat decided **358 of 400** inputs in under 5,000 seconds each. These
measurements combine release builds and configurations on a shared Mac.
Independent checks cover all 358 decisions, including 152 SAT models
and 206 UNSAT results.

The [initial sweep](sc2024-coverage.md) set 45 inputs aside. The
[follow-up](sc2024-followup.md), [long trials](sc2024-long.md) and
[retries](sc2024-retry.md) completed the original 355. Reviewing what
the formulas ask brought three more inputs into scope. The historical
ledgers retain their original denominators. The [review ledger](sc2024-review.json)
adds these decisions by competition ID. The 42 other inputs remain
unmeasured.

| Input | Result | Solver seconds | Independent check |
| --- | --- | ---: | --- |
| `apn-sbox5-cut3-symmbreak` | SAT | 0.011533 | All 86,081 clauses |
| `g2-slp-synthesis-aes-top30` | SAT | 50.484734 | All 323,566 clauses |
| `post-cbmc-aes-ee-r3-noholes` | UNSAT | 238.336005 | DRAT replay in 266.315247 seconds |

The [permutation generator](https://github.com/msoos/apn-sbox) asks for
a new table satisfying design constraints. Wassat recognizes a row of
bitwise comparisons for every pair of entries. It proposes permutations
that fix the basis vectors, completes the auxiliary variables under
assumptions and checks the model against the original CNF. An incompatible
proposal leaves the problem open for the other solvers. The previous
search was stopped after 362.683 seconds when the new model passed
verification.

The [straight-line program benchmark](https://verify.rwth-aachen.de/fuhs/satcomp/SLP-Synthesis-AES11.pdf#page=2)
asks for a circuit implementing a specified linear map. The
[CBMC benchmark](https://www.cril.fr/SAT09/solvers/booklet.pdf#page=96)
checks agreement between two software implementations. Both used the
release that solved the guarded floating-point comparison. The CBMC
time includes writing the proof. The independent checker replayed it
against all 2,928,183 original clauses.

## Additional UNSAT checks

The [verification ledger](sc2024-checks.json) records 29 independent
checks of answers previously supported only by published verdicts.
These include 16 Wassat DRAT proofs, nine other Wassat certificates
and four checks that started from the original CNF alone.
Each entry uses the original formula's ID and SHA-256. Certificate
generation and replay times are separate from the timed decisions.

* Wassat produced nine hardware equivalence proofs with `--closure-drat`.
  When rewriting empties a clause, the proof now records the gate
  equivalences and forced literals that falsified it. The checker never
  sees the artificial contradictory units used internally by the reducer.
* Six argumentation proofs passed forward checking. Five cover the
  [first sweep](sc2024-coverage.md) runs from before the obligation
  search fix. All 13 obligation decisions in that sweep now have
  independently verified DRAT proofs.
* For `REGRandom-K4-L1-Seed30`, the forward checker verified 135,356
  additions, including 128,460 RAT steps. The ledger records both the
  complete Wassat trace and the version with deletion lines removed.
* All eight weighted-demand trees passed replay. Two limits admit
  every remainder at the maximum quotient. The checker verifies the
  counter merges in both cases. For smaller limits it also requires
  an exclusion for every remainder above the limit.
* On the subgraph-isomorphism formula, the independent domain checker
  built and replayed a tree with 12,361,282 splits. Each split chooses
  a wide clause, tries every available literal and removes choices
  contradicted by an original binary clause.
* The regular graph checker verified the Ramsey certificate. The domain
  checker recovered 23 groups competing for 22 distinct values. The
  parity checker found contradictions using 32 equations in the Tseitin
  input and 176 equations over pairs of variables in the random XOR input.
  To regard a pair as one disjunction, it requires all distributed clauses
  for every negative occurrence of the pair.

## Direct DRAT proofs

Wassat generated [64 direct DRAT proofs](sc2024-direct-drat.json)
for the 64 results that still lacked independent checks after the
preceding pass. Each run started from the uncompressed original CNF.
The elapsed time includes Wassat reading the formula and writing the
proof, including compression when Wassat streamed directly to gzip.
Replay has its own timing. Each checker read the original CNF and the
complete DRAT stream. Plain traces were compressed after replay.

| Inputs | Wassat mode | Verified | Longest generation (s) | Longest replay (s) |
| --- | --- | ---: | ---: | ---: |
| PCMax scheduling | `--mdd-drat` | 5 | 0.365 | 0.820 |
| Linked-list swap | DRAT scout | 13 | 38.550 | 37.416 |
| Scheduling, popularity-similarity, block puzzle and bit-vector | DRAT heavy | 5 | 466.781 | 542.774 |
| Knight's tour | `--paired-cover-drat` | 20 | 16.040 | 49.819 |
| Argumentation | `--obligation-drat` | 6 | 561.132 | 517.872 |
| Instruction removal | `--cases-drat` | 2 | 106.565 | 341.254 |
| Shuffled circuit | `--local-drat` | 1 | 127.815 | 77.819 |
| Hardware verification, model checking and T-series | DRAT staged | 5 | 210.793 | 477.928 |
| Grid connectivity | `--crossing-drat` | 2 | 0.097 | 0.100 |
| Guarded circuits | `--mux-drat` | 2 | 6.762 | 33.357 |
| Cellular automaton | `--sum-drat` | 1 | 0.391 | 4.308 |
| Polynomial multiplication | `--rank-drat` | 1 | 0.521 | 0.832 |
| Openstacks planning | `--transition-drat` | 1 | 0.106 | 4.625 |

The [packing proof](../lib/mdd_drat.w) uses the existing solver's
prices to propose small integer weights. It recomputes each machine's
maximum load exactly, allowing every job skipped by a decision diagram
to fit. The proof introduces unary counters for that load and for the
weight of jobs covered so far. Each machine increases coverage by at
most its load. The input requires every job to be covered, contradicting
the sum of the machine bounds.

The first pass added 15 proofs. Wassat generated all 49 remaining
proofs across three release builds. The longest took 561.132 seconds
for `stb_588_138.apx_1_DC-AD`, followed by 517.872 seconds for replay.
The ledger records each successful run's cutoff, at most 5,000 seconds.

For the [paired covers](../lib/paired_cover.w), each cycle has four
exactly-one rows. Selecting a candidate excludes both adjacent groups
and forces a choice in the opposite group. Wassat first proves these
implications by unit propagation. When a group loses its final
candidate, the same implications exclude the opposite group. After
each failed choice the proof records the negated decisions that led
to it. The remaining choice then follows from the original row.

The search compares a required group with both orientations of every
undecided cycle. It first minimizes the number of choices. On ties it
prefers links that rule out many neighbors and leave few choices in
the opposite group. Across the eleven 400- and 450-variable inputs,
this reduced total generation time from 1,494 to 27 seconds and the
compressed traces from 2.96 GB to 65.8 MB. Both sets passed independent
replay. The nine 500-variable inputs took at most 16.040 seconds each
and used 246 MB combined.

The [argumentation search](../lib/obligation_cover.w) now uses the same
propagation for proof generation and decision search on conditional
rows. A guard with no possible witness must be false. This eliminates
witnesses that require it, sometimes closing a whole subtree. Both
searches omit forced choices from the decision path. The checker
reconstructs them independently.

For the shuffled `hwb-n24-02` miter, the [local truth tables](../lib/local_tables.w)
identify 24 input wires. Wassat uses only those wires as decisions in
a [propagation tree](../lib/branch_drat.w). Each branch closes by a
conflict on the original formula. The replay verified 16,777,215
additions without relying on the recovered circuit or its evaluation.

To repeat a specialized run, set `MODE` to the mode in the ledger
without the leading dashes. Use the corresponding block below and
separate output paths for each trial.

```sh
export WASSAT_LONG_SEARCH=1 WASSAT_PROFILE=1
c++ -std=c++17 -O3 -pthread competition/check_extensions.cpp -o check
case "$MODE" in
  scout|heavy|staged)
    WASSAT_KSEARCH=1 WASSAT_DRAT_ARM="$MODE" wassat "$INPUT" --sequential --drat proof.drat || test "$?" -eq 20
    drat-trim "$INPUT" proof.drat -w ;;
  paired-cover-drat|obligation-drat)
    wassat certify "$INPUT" "--$MODE" proof.drat.gz || test "$?" -eq 20
    gzip -dc proof.drat.gz | ./check "$INPUT" /dev/stdin ;;
  cases-drat)
    wassat certify "$INPUT" --cases-drat proof.drat || test "$?" -eq 20
    ./check "$INPUT" proof.drat --guards ;;
  *)
    wassat certify "$INPUT" "--$MODE" proof.drat || test "$?" -eq 20
    ./check "$INPUT" proof.drat ;;
esac
```

## Reproduction

From the bit directory, use a release binary and the uncompressed input.
Apply an external 5,000-second wall limit to each solver invocation.
Set `INPUT` to each SAT instance in turn and `CBMC` to the equivalence
instance. To compare with the ordinary search, set `WASSAT_PERMUTATION_TABLE=0`.

```sh
export WASSAT_LONG_SEARCH=1 WASSAT_PROFILE=1 WASSAT_KSEARCH=1
wassat "$INPUT" --sequential --fast > model || test "$?" -eq 10
python3 competition/check_output.py "$INPUT" model SAT 10

WASSAT_DRAT_ARM=heavy wassat "$CBMC" --sequential --drat proof.drat || test "$?" -eq 20
drat-trim "$CBMC" proof.drat -b

python3 benchmarks/sc2024_main.py --remaining
python3 benchmarks/sc2024_main.py --published
python3 benchmarks/sc2024_main.py --archives DIR
python3 benchmarks/sc2024_main.py --check-archives CHECKS
python3 benchmarks/sc2024_main.py --direct-archives DIRECT
python3 benchmarks/sc2024_main_test.py
```

The audit joins the five decision ledgers and the later verification
ledgers by instance ID. It rejects duplicate decisions, prevents a
later check from adding a timed result and uses all 400 inputs as
the denominator.
`--remaining` lists every input lacking a timed decision. `--published`
lists the UNSAT results supported only by the published verdict.

The optional archive check covers the three review trials. Each trial
directory contains `settings.json`, `checked.json`, `original.cnf`,
`wassat` and `out`. The equivalence directory also contains `proof.drat`
and `check`. The audit accepts `proof.drat.gz` in place of the plain
proof and hashes the uncompressed bytes. It rechecks both models and
matches the proof, report and replay verdict to the ledger. To repeat
the full DRAT replay, decompress the proof before running `drat-trim`.

For the additional checks, `--check-archives` expects one directory per
instance ID containing `ok.json` and a trial subdirectory with the
verifier's `report`. Generated certificates also have the generator's `out`
in that subdirectory and `evidence.gz` in the instance directory. The
audit hashes the decompressed bytes. For BVA it also filters `raw.gz`
and compares the additions with the checked trace.

`--direct-archives` checks each direct proof's `ok.json`, the uncompressed
hash and byte count of `proof.drat.gz`, and the trial subdirectory's
`out` and `report`. For proofs written directly to gzip it also checks
the compressed byte count against the run's file limit. The audit
validates the saved replay receipt. To rerun the checker, decompress
the archived trace and use the commands above.

To repeat a check, use the command for that input's ledger mode. These
examples use an uncompressed CNF in `INPUT` and a release binary named
`wassat`. Use `WASSAT_LONG_SEARCH=1` and `WASSAT_PROFILE=1` for the
certificate runs. Successful Wassat refutations exit with code 20.

```sh
c++ -std=c++17 -O3 -pthread competition/check_extensions.cpp -o check
c++ -std=c++17 -O3 competition/check_demands.cpp -o check_demands
c++ -std=c++17 -O3 benchmarks/domain_tree.cpp -o domain_tree

# Set MODE to closure-drat or obligation-drat.
wassat certify "$INPUT" "--$MODE" proof.drat.gz || test "$?" -eq 20
gzip -dc proof.drat.gz | ./check "$INPUT" /dev/stdin

wassat certify "$INPUT" --bva-drat raw.drat || test "$?" -eq 20
grep -v '^d ' raw.drat > additions.drat
./check "$INPUT" additions.drat

wassat certify "$INPUT" --demands tree || test "$?" -eq 20
./check_demands "$INPUT" tree
wassat certify "$INPUT" --regular graph || test "$?" -eq 20
python3 competition/check_regular.py "$INPUT" graph
python3 benchmarks/check_domains.py "$INPUT"
python3 competition/check_bounds.py tseitin "$INPUT"
./domain_tree write "$INPUT" splits
./domain_tree replay "$INPUT" splits
```
