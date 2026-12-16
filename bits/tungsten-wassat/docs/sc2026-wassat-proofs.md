# SC2026 proofs without CaDiCaL

The [subsequent DRAT trials](sc2026-wassat-drat.md) cover all ten
inputs with clausal proofs. This report preserves the first measurements
with three DRAT proofs and seven structural certificates.

Wassat generated **all ten proofs** that used CaDiCaL in the
[original proof-inclusive trials](sc2026-certified.md). Independent
checkers replayed each proof against the original formula.
Each new trial used one invocation of a single Wassat release binary,
the [long-search settings](../benchmarks/sc2026-long.env), and the
original DIMACS input. We chose the proof mode explicitly for each trial.
The solver reads no case list, earlier assignment, proof or scheduling file.

The [ten new measurements](sc2026-wassat-proofs.csv) replace exactly the
CaDiCaL rows in the [original manifest](sc2026-certified.csv). We retained
the 390 other checked results. This gives **400/400** within 5,000 seconds
per input including evidence generation across two builds. Wassat produced
207 models and 109 UNSAT proofs directly. Another 84 UNSAT results used
separate proof tools in this repository. The longest trial remains
`hitag2-8-60` at 3,977.823 seconds. The combined result is a local
aggregate across selected methods and runs. Only the ten replacements
were regenerated in this experiment.

## Measurements

The generation column includes search and writing the complete proof.
The replay column is additional wall time. In the CSV, `proof_s` is
zero because `solve_s` includes generation. Each result binds the input
and the evidence to SHA-256 digests. The files stay outside Git.

| Input | Mode | Generate (s) | Replay (s) | Proof bytes |
| --- | --- | ---: | ---: | ---: |
| `aes_equiv_encry_3_rounds.debugged` | `relations` | 1.302 | 18.690 | 6,458,820 |
| `af-synthesis_stb_50_120_4_unsat` | `demands` | 93.581 | 61.605 | 19,621,372 |
| `atco_enc1_opt2_20_12` | `roster` | 3.502 | 15.600 | 12,665 |
| `constraints_25_4_5_12_12_0_0_0` | `regular` | 0.049 | 1.740 | 19,123 |
| `gensys-ukn004.shuffled-as.sat05-3844` | `latin` | 33.636 | 118.469 | 1,430,526 |
| `j3045_4_rggt_bm1` | `project` | 8.773 | 4.756 | 505,945 |
| `minandmaxor128` | `aig` | 0.561 | 54.150 | 11,169,408 |
| `oski15a01b15s_opt` | `comparisons` | 96.731 | 238.129 | 113,929,968 |
| `sat-bench-trig-bhaskara` | `assertions` | 137.145 | 83.136 | 189,098,769 |
| `sudoku-N30-11` | `naked` | 3.204 | 7.629 | 626,181 |

The ten generation times sum to **378.486 seconds** and the proofs
occupy **342,872,777 bytes**. The original ten trials used 9,222.333
seconds for a Wassat search followed by CaDiCaL proof generation and
produced 8,119,768,092 bytes. The methods and formats changed between
trials. These sums measure the work of the selected runs. Several trials
ran concurrently on the same M3 Max.

## What gets checked

Three modes produce ASCII DRAT on the original formula.

* `--assertions` expands a disjunction into cases, retains the input
  clauses needed by each case, and lifts preprocessing and search steps
  back to the original variables. Each clause includes its case guard.
  We used `dsr-trim` to replay this proof.
* `--comparisons` proves circuit equivalences in both settings of the
  enable wire and rules out both directions of disagreement. If two wires
  in one clause collapse to the same literal, Wassat emits the shortened
  clause before relying on it for propagation. We used `drat-trim`.
* `--aig` introduces fresh AND definitions and proves conditional
  equivalences. [check_aig](../competition/check_aig.cpp) permits only
  complete definitions of fresh variables and additions justified by
  reverse unit propagation, ending in the empty clause. It checked 33,020
  definitions and 461,031 propagation steps. We also verified the identical
  byte stream with `drat-trim` in 1,044.88 seconds.

Seven modes produce structural certificates. Their validity depends on
the corresponding standalone checker. These formats are for local
experiments. The competition wrapper continues to use DRAT.

| Mode | What the checker reconstructs from the original clauses |
| --- | --- |
| [relations](../competition/check_relations.cpp) | Wire equalities, gates and finite tables. A reused affine lemma must prove the same renumbered mismatch formula. The resulting expressions falsify an input clause. |
| [demands](../competition/check_demands.cpp) | A modular counter, label costs and incompatible choices. Each split covers keeping and dropping the label. Each leaf proves a conflict or cost overflow. |
| [roster](../competition/check_roster.py) | Order encodings, hour and preference bounds and consecutive-day restrictions. A dynamic program upper-bounds hours at the allowed cost. |
| [regular](../competition/check_regular.py) | Clique exclusions and incidence counters, then coverage of 63 neighborhoods and all 222 residual degree matches. |
| [latin](../competition/check_latin.cpp) | A signed cell map and selector alternatives. Each split covers every surviving permutation of a row or column. |
| [project](../competition/check_project.cpp) | Modes, activity, precedence, budgets and admissible simultaneous jobs. The event tree proves infeasibility using time, price and dominance bounds. |
| [naked](../competition/check_naked.cpp) | Clue domains, single-candidate placements and progress constraints. The tree covers all possible digits at each clue split. |

## Two additional DRAT proofs

The first experiments yielded clausal proofs for five inputs. The three
DRAT modes above account for three. In separate trials the **previous**
Wassat binary identified in the original manifest generated ordinary
`--drat` proofs for two more inputs with the same long-search settings.
Both passed replay on the original formulas. The ten-row table uses the
faster structural modes from the new binary for these two cases.

| Input | Generate (s) | Replay (s) | Checker | Proof bytes |
| --- | ---: | ---: | --- | ---: |
| `af-synthesis_stb_50_120_4_unsat` | 958.053 | 1,633.500 | `dsr-trim` | 871,490,954 |
| `j3045_4_rggt_bm1` | 1,407.865 | 1,048.603 | `drat-trim` | 1,299,628,619 |

Use generator `drat` and the checker shown above to repeat these runs.
Their local files are under `build/benchmarks/sc2026/no-cadical/alternate-drat`
by full GBD ID.

## Reproduction

Use Python 3.10 or newer, a C++17 compiler, `drat-trim` and `dsr-trim`.
Run from the checkout root with the SC2026 corpus under `$sc/main`.
The [previous report](sc2026-certified.md#reproduction) describes
the additional tools needed for replaying the other 390 results.

```sh
bit=bits/tungsten-wassat
bench="$bit/benchmarks"
sc=build/benchmarks/sc2026
work=$(mktemp -d)
bin/tungsten compile "$bit/bin/wassat.w" --out "$work/wassat" --release --fast --clang --lto
for kind in aig demands latin naked project relations
do
  c++ -O3 -std=c++17 "$bit/competition/check_$kind.cpp" -o "$work/check_$kind"
done
python3 -B "$bench/sc2026_generate.py" project "$sc"/main/j3045_4_rggt_bm1--*.cnf \
  "$work/fresh" --solver "$work/wassat" --tools "$work"
```

To repeat another row, substitute its `generator`, input and a new output
directory. Pass `--clausal-checker dsr-trim` for `assertions`. For `aig`
the default is `check_aig`, with `--clausal-checker drat-trim` available
for a second check. The generator starts with a clean solver environment,
limits the solve to 5,000 seconds, replays the evidence and reports both
times. A later run may produce a different valid proof.

To regenerate all ten, run the following after the build above. This
loop uses the manifest for method selection and the corpus index to
locate inputs. It passes only the method and file paths to the runner.

```sh
python3 -B - "$bit" "$sc/main" "$work" <<'PY'
import csv, json, subprocess, sys
from pathlib import Path

bit, corpus, work = map(Path, sys.argv[1:])
index = json.loads((corpus / "index.json").read_text())
paths = {r["hash"]: corpus / (stem+".cnf") for stem, r in index.items()}
with (bit / "docs/sc2026-wassat-proofs.csv").open() as stream:
    for row in csv.DictReader(line for line in stream if not line.startswith("#")):
        key, method = row["instanceid"], row["generator"]
        flags = ["--clausal-checker", row["checker"]] if method in ("aig", "assertions", "comparisons") else []
        subprocess.run([sys.executable, "-B", bit / "benchmarks/sc2026_generate.py",
                        method, paths[key], work / key, "--solver", work / "wassat",
                        "--tools", work, *flags], check=True)
PY
```

For direct use, run `wassat certify INPUT --MODE FILE`. A completed
refutation returns 20. A recognition miss or exhausted search returns
`UNKNOWN` with exit code 0 and leaves no stale proof. The three DRAT
modes and `demands` require a file. Other modes also accept `-` for
standard output.

The measured build used the installed stage 2 compiler
(`5fd44ffb9c7a299c1c3a2e00e51a6c7931dd7ef4debf5b2cfbc05af82af0c11d`)
with an isolated source copy based on `c2cec43e` and the new Wassat
sources. Nine diagnostic strings needed literal opening brackets escaped
as `\[` in `core/runtime/bridges_quartz_media.w` and
`core/runtime/objects.w` to compile with this compiler. The fixes were
applied only to the copy. The CSV records the executable and settings
digests for these ten runs.

## Audit

The audit checks the old manifest first, then requires one new Wassat
proof per former auxiliary ID with the original CNF hash and verdict.
It validates the combined timing table even for a filtered replay.
Each directory in the combined evidence tree is named by the full GBD ID.

```sh
evidence="$sc/no-cadical/evidence"
delta="$bit/docs/sc2026-wassat-proofs.csv"
python3 -B "$bench/sc2026_certified.py" "$sc/main" "$evidence" \
  --replacements "$delta" --hashes-only
python3 -B "$bench/sc2026_certified.py" "$sc/main" "$evidence" \
  --tools "$work" --replacements "$delta" --only 372021735d9e46002b862aa2a038a818
```

The first command verifies input and evidence hashes for all 400
results. The second replays the project proof. For a full replay, omit
`--only` and put the other tools in the same directory. Replaying the
recorded trials requires the original artifacts.
