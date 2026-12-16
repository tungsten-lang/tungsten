# SC2026 with one build and one configuration

**400/400 under 5,000 seconds per input** in one local run on
December 15, 2026. The [raw results](sc2026-uniform.csv) contain all
400 distinct published IDs and one solver ID, `wassat-7a786bad9a43c68e`.
The slowest input took 2,495.752105 seconds. The median was 0.137484
seconds, 383 inputs finished in under a minute, and 397 in under 500
seconds.

| Three longest searches, by GBD prefix | Search | Seconds |
| --- | --- | ---: |
| `d9fe50de72fb` | Staged truth tables | 2,495.752 |
| `cc42cc7a8022` | Staged elimination | 2,489.980 |
| `b76b9699c2de` | Staged truth tables | 1,827.991 |

The harness replayed **207 SAT models**, including all 84 former
assignment lookups and 16 inputs with no published verdict. Of the
**193 UNSAT decisions**, 163 matched published verdicts. For the
remaining 30 the harness recorded `unsat-unverified`. The separate
audit matched these decisions by full GBD ID to
[earlier independent checks](sc2026-coverage.csv). This gives 370
results directly accepted by the harness and 400 with those checks.
The timed fast run did not produce fresh clausal proofs.

This run used a fixed auxiliary file. It supplied proposals for the
two projects that finished in 29.269 and 1.305 seconds. All inputs
received the same file. The [DIMACS-only run](sc2026-no-hints.md)
omits `--hints` and includes discovery and pricing in the timer.

## What the run measures

The [runner](../benchmarks/sc2026_uniform.py) starts a fresh process on
each original DIMACS file with `INPUT --fast` and a 5,000-second wall
timeout. The clock includes process startup, parsing, all solver
workers and output. Replay of the returned model is outside that clock.
The full batch took 62 minutes and 6 seconds with up to three inputs
in flight on a shared 16-core Apple M3 Max with 64 GiB of memory.
Wassat can itself use multiple threads. This is a local wall-clock
measurement, outside the official competition environment.

The runner takes SHA-256 digests of the executable, the
[settings](../benchmarks/sc2026-long.env) and the common scheduling
file. It checks them throughout the run. It clears inherited solver
settings. For scheduling, the [previous coverage table](sc2026-coverage.csv)
orders the work queue, longest first. Every instance gets the same
command, environment and deadline. There is no retry or fallback to a
different binary.

A preliminary build reached 399 decisions. We stopped the last input,
`sqrt-mitern168`, after 1,849 seconds. Its short circuit sweep had
handed it to general search. The revised build solved it in 12.214
seconds. We reran all 400 inputs with that build. Only the fresh run
appears in the CSV.

## How the search is selected

The solver uses clause statistics and circuit structure. For dense
truth tables mixed with implications it keeps the bounded circuit
evaluators available. If search is needed, it can preprocess once and
run two stable chronological searches. One can drop long learned
clauses after 16,000 conflicts without use and budgets 2% of propagation
work for vivification. The other keeps the ordinary reduction schedule
and enables shrinking. A decisive result cancels the other worker.
Both share the same reconstruction and model check.

When two circuit outputs must differ, the gate comparison pass can
spend up to 180 seconds testing internal equivalences. The solver adds
an implication only after refuting its negation. Restoring the output
assertion then allows up to 200,000 conflicts before general search.
Pure three-literal formulas get a 60-second exhaustive search budget
so other strategies, including XOR elimination, can start sooner.

Large, sparse inputs run CDCL sequentially to limit memory. On hosts
with at least 32 GiB of RAM, sparse circuits at the 32-million-literal
threshold can use the wide parser for a zero-growth elimination pass
before chronological search. This path limits the wide input arrays
to 1 GiB. A request for proofs or a conflict cap disables the long
search policy.

The fixed settings include the published [R-Novelty seed and ordering](sc2026-coverage.md#greentao-progression-search).
The common scheduling file contains **instance-derived auxiliary data**
for two PSPLIB projects. Preparing it is outside the timer. It supplies
job data and prices, including dual weights from previous work, but
no assignments or chosen modes. Every candidate must pass the
[projection checks](sc2026-frontier.md#project-scheduling) against the
actual clauses before search. These checks and the exhaustive searches
are timed. This experiment uses the public set during development.

## Reproduction

Start in the repository root with the [verified corpus](../README.md)
and `SATBENCH_2026` and `SC2026_CACHE` set as in the README. Set
`PSPLIB` to the directory containing the original j30 multi-mode
projects. The 48-slot price calculation used SciPy 1.17.1.

Check the saved run using the cached competition scores and the
repository's evidence tables.

```sh
python3 bits/tungsten-wassat/benchmarks/sc2026_uniform.py \
  --audit bits/tungsten-wassat/docs/sc2026-uniform.csv
```

To generate the common hints and run the experiment again, use
the same release compiler options.

```sh
bit=bits/tungsten-wassat
bench="$bit/benchmarks"
out=$(mktemp -d)
bin/tungsten compile "$bit/bin/wassat.w" --out "$out/wassat" --clang --release --lto --fast
python3 "$bench/project_hints.py" "$SATBENCH_2026"/j3037_9_rggt_bm1--*.cnf \
  "$PSPLIB/j3037_9.mm" 58 --prices "$bench/j3037/verified58/replay/selprice58.txt" > "$out/58"
python3 "$bench/project_hints.py" "$SATBENCH_2026"/j3045_4_rggt_bm1--*.cnf \
  "$PSPLIB/j3045_4.mm" 48 > "$out/48"
(cat "$out/58"; echo ---; cat "$out/48") > "$out/projects.txt"
python3 "$bench/sc2026_uniform.py" --solver "$out/wassat" --hints "$out/projects.txt" \
  --jobs 3 --order "$bit/docs/sc2026-coverage.csv" --output "$out/run.csv"
python3 "$bench/sc2026_uniform.py" --audit "$out/run.csv" \
  --solver "$out/wassat" --hints "$out/projects.txt"
```

The audit checks the recorded digests, full published ID set, unique
rows, strict time limit and consistency of the verdict evidence.
Passing the original binary and hints also checks their bytes. A rebuild
can have a different digest. The audit does not regenerate models or
replay proofs. The ordinary harness retains its full PAR-2 penalty for
`unsat-unverified`, even where prior independent checks exist.
