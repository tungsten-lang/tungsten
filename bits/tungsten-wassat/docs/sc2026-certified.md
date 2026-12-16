# SC2026 with fresh proofs

**400/400 within 5,000 seconds per input across selected local trials.**
All 207 SAT models satisfied their original clauses. All 193 UNSAT
results have newly generated, checked proofs. The longest search
including proof output took 3,977.823 seconds. The median was 0.378 seconds
and 351 inputs finished in under a minute.

One Wassat invocation produced both verdict and evidence on **306**
inputs. Another **84** used Wassat with separate proof tools in this
repository. The remaining **10** used CaDiCaL to generate the proof
in addition to the Wassat search.

In a [follow-up run](sc2026-wassat-proofs.md), Wassat generated all ten
of those proofs directly. The original manifest below preserves the
measurements from this first experiment.

The [manifest](sc2026-certified.csv) records one completed measurement per
input. These local trials ran December 15–16, 2026 on a shared 16-core
Apple M3 Max with 64 GiB. We used one Clang release build of Wassat and
the [long-search settings](../benchmarks/sc2026-long.env). The proof
method varied by input. The timer covers search and writing the model
or proof. We allowed 5,000 seconds of wall time per input. The `check_s`
column records the additional time spent checking each model or proof.

This is an aggregate of selected trials. We developed and tested the
methods on the public corpus. We used known results to organize experiments
and identify missing certificates. We did not count a published verdict
as a proof. Where several checked trials succeeded on an input, we
preferred a direct Wassat result, followed by a repository proof tool,
then CaDiCaL. Within each group we selected the fastest qualifying trial.

Two DRAT searches reached 5,000 seconds in the initial batch. Both
finished on fresh runs with the same binary and settings. The retry of
`g2-T97.2.1` took 2,284.778 seconds and the retry of `hitag2-7-60` took
3,513.951 seconds. These times exclude failed attempts. The manifest
cannot be used as a single-pass competition score.

## Long searches

| Input | Method | Search (s) | Separate proof (s) | Total (s) | Check (s) |
| --- | --- | ---: | ---: | ---: | ---: |
| `hitag2-8-60` | Staged truth tables | 3,977.823 | Included | **3,977.823** | 1,765.204 |
| `snw_17_9_CCSpreOptEncpre` | Sorting projection | 1,645.625 | 1,960.295 | **3,605.920** | 1,321.987 |
| `hitag2-7-60` | Staged truth tables | 3,513.951 | Included | **3,513.951** | 2,542.230 |
| `vdw_4_8_n147` | Interval tree | 531.362 | 2,895.460 | **3,426.822** | 976.655 |
| `sudoku-N30-11` | CaDiCaL proof | 8.083 | 2,971.463 | **2,979.546** | 349.781 |
| `g2-T97.2.1` | Staged elimination | 2,284.778 | Included | **2,284.778** | 185.773 |

Charging replay time as well would put `hitag2-8-60` at 5,743.028
seconds and `hitag2-7-60` at 6,056.180 seconds. The other 398 would
remain within the limit.

The [previous DIMACS-only measurement](sc2026-no-hints.md) used fast
search and excluded UNSAT certificate generation. Wassat can now write the
preprocessing derivations for staged elimination and dense truth tables
when `WASSAT_LONG_SEARCH=1` and `--drat` are used together. It follows the
preprocessing prefix with a single CDCL search that owns the proof.
The output can be checked directly against the original DIMACS file.

## How to read the results

* A single Wassat invocation accounts for all of `solve_s` on a `model`,
  `drat`, `veripb` or `native-circuit` row. That time already includes
  the certificate. A zero in `proof_s` means there was no separate
  generation step.
* All other rows include a new Wassat `--fast` search on the original
  input in `solve_s` and the full separate proof generation in `proof_s`.
  For example, the sorting proof rebuilds a partition and runs Wassat
  on 45 smaller formulas. The timer includes all 45 suffixes. The
  [checker](../benchmarks/verify_sorting_bound.py) justifies the
  projection, establishes coverage and checks each suffix proof.
* `total_s` is the sum of those two columns. It excludes offline tool
  compilation, exploratory method selection and verification. The
  scheduling generator compiled its trace writer inside its own timer.
  Independent solver and generator invocations may have run at different
  times under different loads. Several inputs ran concurrently.
* The [proof-inclusive harness](../benchmarks/sc2026_certified.py)
  matches the 400 distinct full GBD IDs and checks the timing arithmetic,
  verdicts, file inventories and checker results. The deep corpus check
  validated DIMACS counts, ranges and all IDs for 25,915,883,807 bytes.
  The reference CSV supplies the list of IDs and expected polarities.
  A valid model or replayed refutation is still required.

## Evidence

The retained evidence contains **2,243 files** totaling **40,329,729,360 bytes**.
Every UNSAT proof was generated during this experiment, including fresh
runs for the [30 earlier cases](sc2026-proofs.md).

| UNSAT evidence | Inputs | Check |
| --- | ---: | --- |
| Original-CNF clausal proofs | 51 | 37 drat-trim, 14 dsr-trim |
| Pseudo-Boolean proofs | 79 | VeriPB with the original CNF |
| Native circuit proofs | 21 | `check_circuit.py --native` |
| Structural reductions and proof trees | 42 | Method-specific replay |

Of the 51 clausal proofs, Wassat emitted 35 directly. Five used a
splitting search, one used a lifted pair projection and 10 used
CaDiCaL. Wassat emitted 43 of the 79 VeriPB proofs directly.

The [counting generator](../benchmarks/counting_proof.py) includes
clique, parity, divisibility, room and other counting arguments. VeriPB
checks its cutting planes on the original CNF. The
[pair generator](../benchmarks/pair_drat.py) adds explicit definitions
and RUP steps before lifting Wassat's proof of the quotient. The
[split generator](../benchmarks/split_rup.cpp) emits binary DRUP.
Both proofs are checked against the original clauses.

Other methods depend on the corresponding mathematical reduction.
These include checked circuit evaluation, a graph minor obstruction,
a change of basis over GF(2), elimination by Boolean functions,
a bin partition and an interval packing. The
[structural runner](../benchmarks/structural_proof.py) reads the certificate
and reconstructs its premises from the CNF. The
[guarded circuit checker](../benchmarks/guard_proof.py) reconstructs all
eight residual formulas and checks their separate DRAT proofs.
The circuit and structural witnesses rely on these local checkers.
We make no claim that every proof format qualifies for submission.

Wassat received no scheduling hints. The separate proof for
`j3037_9_rggt_bm1` used the PSPLIB project, the checked-in mode partition
and price profiles described in the [earlier proof report](sc2026-proofs.md).
It generated nine new event trees. Replay checked the projection,
bounds and all branches. The other project used a fresh clausal proof.

The `cadical` rows used CaDiCaL 3.0.1 with `-q` on the original DIMACS
input. Each includes the time for both solvers. The manifest identifies
each such row. We checked every clausal proof on the original formula.

## Reproduction

Run from the checkout root. Use Python 3.10 or newer, C and C++17
compilers, `drat-trim`, `dsr-trim` and VeriPB 3 on PATH. The proof files
stay outside Git under `build/benchmarks/sc2026/timed-proofs/evidence`. The CSV includes SHA-256 digests of the
solver, settings and auxiliary solver, then per-input digests of the
formula and a sorted inventory of relative evidence paths, sizes and
SHA-256s. The directory for each input is named by its full GBD ID.

```sh
bit=bits/tungsten-wassat
bench="$bit/benchmarks"
sc=build/benchmarks/sc2026
export SC2026_CACHE="$PWD/$sc/metadata"
work=$(mktemp -d)
bin/tungsten compile "$bit/bin/wassat.w" --out "$work/wassat" --release --fast --clang --lto
bin/tungsten compile "$bench/sorting_partition.w" --out "$work/partition" --release --fast --clang --lto
for tool in domain_tree hitting_tree threshold_tree split_rup guard_projection replay_vdw
do
  c++ -O3 -std=c++17 -pthread "$bench/$tool.cpp" -o "$work/$tool"
done
c++ -O3 -std=c++17 -pthread "$bench/verify_vdw.cpp" -o "$work/vdw_gen"
python3 -B "$bench/sc2026.py" verify --dir "$sc/main" --deep
python3 -B "$bench/sc2026_certified.py" "$sc/main" "$sc/timed-proofs/evidence" --tools "$work"
```

Use `--only FULL_GBD_ID` to replay one or more rows. Use `--hashes-only`
to check the bindings without replay. Missing evidence cannot pass either
check. On a new machine the CSV alone is insufficient for replay.

To [generate and check a new result](../benchmarks/sc2026_generate.py),
pass the generator from the CSV and a new output directory. The recipe
reads no earlier refutation or verdict. For example, the following command
runs the solver, generates the SGI domain tree, checks it and prints
the timings and new inventory.

```sh
python3 -B "$bench/sc2026_generate.py" domain "$sc"/main/SGI_30_70_22_70_7-dir*.cnf \
  "$work/fresh" --solver "$work/wassat" --tools "$work"
```

For circular packing, supply `--gap K` from the `rnd-kK` parameter.
The scheduling projection requires `--project PATH_TO_JOB_MM`.
For `cadical`, pass `--cadical PATH` or install it on PATH.
Set `--clausal-checker dsr-trim` to use that checker for a DRAT row.
The sorting and four-term interval trials used three workers, as did
the scheduling trial. The three-term intervals used one worker.
Use `--jobs N` to set this count. For `split-K`, the default 25 million
node limit covers all five reported proofs.
A new execution can produce a different valid proof and runtime.
The stored digests identify the measured files only.
