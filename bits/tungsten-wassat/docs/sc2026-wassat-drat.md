# DRAT proofs for the ten former CaDiCaL inputs

Wassat generated a DRAT refutation for each of the ten SC2026 inputs
that originally used CaDiCaL. The [first Wassat trials](sc2026-wassat-proofs.md)
covered three in DRAT and seven with structural certificates. Two
separate runs of ordinary `--drat` brought the DRAT count to five.

The other five now have explicit `certify` modes. Each mode reads the
original DIMACS input and writes ASCII DRAT using the original variable
numbers and fresh variables for extensions. No mode reads a prior
certificate, verdict, instance list or assignment.

## Five new measurements

Generation includes recognition, search and proof output. Replay is
timed separately. The 5,000-second limit applies to generation.

| Formula | Mode | Generation (s) | Replay (s) | Proof bytes |
| --- | --- | ---: | ---: | ---: |
| `aes_equiv_encry_3_rounds.debugged` | `byte-drat` | 20.835 | 154.080 | 95,803,417 |
| `atco_enc1_opt2_20_12` | `roster-drat` | 20.984 | 37.446 | 356,086,597 |
| `constraints_25_4_5_12_12_0_0_0` | `regular-drat` | 386.045 | 713.615 | 167,158,734 |
| `gensys-ukn004.shuffled-as.sat05-3844` | `latin-drat` | 37.543 | 218.053 | 61,257,686 |
| `sudoku-N30-11` | `naked-drat` | 25.824 | 211.149 | 25,946,737 |

The five proofs total **706,253,171 bytes** and took **491.231 seconds**
to generate. The slowest was the regular graph at 386.045 seconds. We
used one Wassat release binary with the same settings and selected a
proof mode explicitly for each input. The AES, roster and Latin square
files matched the SHA-256 hashes of proofs already replayed in these
trials. Their replay times are for those identical files. We replayed
the graph and Sudoku files from this build directly. The standalone
checker gained propagation optimizations during the trials, so the
replay times also reflect different checker builds.

## Corpus coverage

The [ten DRAT measurements](sc2026-wassat-drat.csv) replace precisely
the ten CaDiCaL entries in the [original manifest](sc2026-certified.csv).
The three earlier specialized proofs, the two ordinary DRAT proofs
and these five come from three Wassat builds. The manifest records
the binary digest for each group. Each `solve_s` includes writing the
proof, so `proof_s` is zero. The ten proofs total 3,191,570,889 bytes
and took 3,091.586 seconds to generate.

We retained the other 390 results. The combined audit matched the hashes
of all 400 original CNFs and evidence bundles. All **207 SAT models and
193 UNSAT proofs** fit the 5,000-second generation limit per input.
Wassat produced 109 UNSAT proofs directly. Another 84 used additional
proof tools in this repository. The full set includes several proof
formats and selected trials across builds. The five new runs cover only
the formulas in the table.

The [next round of direct DRAT trials](sc2026-direct-drat.md) revisits
the 84 inputs that used additional proof tools.

## How the proofs work

* **Byte equivalence.** Split candidate bit equalities into propagation
  checks. Translate a local parity proof only when its clauses match the
  corresponding original gate template.
* **Rosters.** Introduce weighted threshold counters and prove adjacent
  exchanges of terms. Bound the feasible hours in each prefix using
  the remaining penalty budget and the preceding two days.
* **Regular graphs.** Use failed literals to check the ordering of the
  first two adjacency rows. Split on their number of common neighbors.
  For an edge in one exclusive neighborhood, the endpoints each need
  seven neighbors outside. They can share at most three of those eleven
  vertices, so together they cover all eleven. Prefix counters prove the
  bounds. In the larger cases, also exclude six neighbors in the part
  adjacent to neither anchor by proving the six-vertex Ramsey bound.
  Guard all search lemmas by their case literal.
* **Latin squares.** Derive line exclusions by exposing the paths
  through the private selectors. Derive short clauses for the row
  permutations whose cubes are the identity. Before normalizing a
  cycle, check the complete clause set under each relabeling and prove
  each clause on a fresh copy of the variables.
* **Naked singles.** Convert order thresholds into digit indicators.
  Use the first placement and its clue peers to name the digits.
  A candidate final board suggests a set of reachable placements.
  Prove that progress requires an exit from that set and that a first
  exit needs all the other digits among earlier peers. Repeat until
  the projected clauses are inconsistent.

Both the Latin and Sudoku proofs use a guarded pigeonhole derivation
for the missing cardinality implications. The final search maps its
clauses back to the DIMACS or extension wires. Only RUP additions from
the compact search are lifted. Deletions are omitted.

## Independent replay

The AES proof passed stock `drat-trim` in forward RUP-only mode. The
other four passed [check_extensions](../competition/check_extensions.cpp),
a standalone C++17 checker for a subset of ASCII DRAT. It checks every
addition by reverse unit propagation (RUP), or by the resolution
asymmetric tautology (RAT) rule when the first literal is on the
newest variable above the input maximum. In the latter case it checks
the resolvent for every complementary occurrence, including occurrences
away from the first position. It requires a final empty clause.
It accepts no deletions and has no domain-specific proof rules.
The small roster and Sudoku examples also passed `drat-trim`.

For long blocks with a common guard, the checker first tries RUP
on a subset of clauses under the negated guard. A failed attempt
falls back to the full database. This saves work on the graph proof,
where many consecutive learned clauses share one assumption. The
checker verified all 2,465,624 graph additions, including 87,183 RAT
steps.

## Reproduction

Use Python 3.10 or later and put `drat-trim` on `PATH`. From the
checkout root, compile the release solver and the checker. Use a
separate output directory for each trial.

```sh
bit=bits/tungsten-wassat
sc=build/benchmarks/sc2026
work=$(mktemp -d)
bin/tungsten compile "$bit/bin/wassat.w" --out "$work/wassat" --release --fast --clang --lto
c++ -std=c++17 -O3 "$bit/competition/check_extensions.cpp" -o "$work/check_extensions"

python3 -B "$bit/benchmarks/sc2026_generate.py" byte-drat \
  "$sc"/main/aes_equiv_encry_3_rounds.debugged--*.cnf "$work/aes" \
  --solver "$work/wassat" --tools "$work" --clausal-checker drat-trim
python3 -B "$bit/benchmarks/sc2026_generate.py" regular-drat \
  "$sc"/main/constraints_25_4_5_12_12_0_0_0--*.cnf "$work/graph" \
  --solver "$work/wassat" --tools "$work" --clausal-checker check_extensions
```

For the remaining three inputs, substitute the mode, CNF and a new
directory in the second command. The five new trials used the
[long-search settings](../benchmarks/sc2026-long.env) and
`WASSAT_PROFILE=1` for diagnostic output. The reproduction commands
use the same search settings with profiling disabled. The measured build
used the [same isolated toolchain](sc2026-wassat-proofs.md#reproduction)
as the prior trials. The bracket escapes in nine runtime diagnostics
were confined to the build copy.

To audit the aggregate with the retained local evidence, run

```sh
python3 -B "$bit/benchmarks/sc2026_certified.py" "$sc/main" \
  "$sc/no-cadical/five/evidence" --hashes-only \
  --replacements "$bit/docs/sc2026-wassat-drat.csv"
```

The audit verifies the input and artifact digests and checks the
manifest arithmetic. For a proof replay, remove `--hashes-only`,
supply `--tools "$work"` and select one of the five with `--only`
and its full GBD ID. The [original audit instructions](sc2026-certified.md#reproduction)
describe the additional checkers for other evidence formats.
