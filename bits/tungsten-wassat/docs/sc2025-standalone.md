# SC2025 with standalone Wassat

A single Wassat release decided **399 of 400** SC2025 inputs under
5,000 seconds each. The [ledger](sc2025-standalone.csv) records **183
SAT** decisions with checked models and **216 UNSAT** decisions.
The longest took 3,453.56 seconds. Of the 399 decisions, 351 took less
than a minute and 390 took less than 1,000 seconds.

All 400 originals received one timed attempt. The 399 inputs decided in
[the earlier run](sc2025-uniform.md) ran first. The final input,
`dislog_a14_x14_n24`, reached the 5,000-second cutoff without a model.
The ledger includes 0.007136 seconds of process termination overhead.
The published SAT verdict alone cannot close this input.

The solver consumed the original DIMACS files directly. Each trial used
the same binary, flags and settings, with no exporter, arithmetic helper,
stored assignment or per-input configuration. The earlier entry point
and its optional comparison tools are only needed to reproduce the
historical assisted measurement.

## Removing the remaining dependency

On `test_v7_r12_vr10_c1_s18160.smt2-stp212` the earlier direct control
reached 5,000 seconds with no answer. The comparison driver took 653.22
seconds. Standalone Wassat now returns UNSAT in **116.56 seconds**.

[Wassat's bounded arithmetic check](float-bound.md) reconstructs candidate
operations from clauses. On this input it established the seven input
bounds, verified 84 significand products and proved the eight inequalities
needed for a contradiction. It chose rows 0, 1, 2, 4, 5, 7, 10 and 11.
The integer margin after all error allowances was 57,060,891,063,776 in
the check's scaled units. The diagnostic log had SHA-256
`3f50aa24305ebf9b9af0f665e24c73045a6c8f83fbf3eb5326e682cd4189df7a`.

In a separate control, complementing the output in the five defining
clauses of the root preserved the dimensions and made the formula
satisfiable. The arithmetic check declined. Wassat continued searching
and produced a model that passed all 1,258,524 clauses. Other tests
flipped a proposed multiplier bit and reversed a comparison. Wassat
rejected both proposals.

## Measurement and verification

The [manifest](sc2025-standalone.json) identifies the release by SHA-256.
The measurement used a pinned Tungsten toolchain with compiler SHA-256
`5fd44ffb9c7a299c1c3a2e00e51a6c7931dd7ef4debf5b2cfbc05af82af0c11d`.
A preliminary batch was stopped to fix handling of a constant high
product bit. All counted trials started afresh on the corrected binary.
The later Metal state fix is separate from this release.

The harness verified the release digest before and after each trial.
It started the wall clock before launching Wassat and stopped it on
process exit. This includes parsing, search, internal arithmetic checks
and output. Up to eight independent inputs ran concurrently. Previous
timings and file sizes helped order the queue. Only the harness knew
which inputs had been solved before.

Decompression, GBD identity and dimension checks, and independent model
validation were outside the solver clock. The harness checked all SAT
models against the original clauses. A second pass extracted the inputs
again, verified identities, dimensions and model digests and replayed all
183 models on 1,918,074,347 clauses in 45,503,427,860 bytes of DIMACS.
Every UNSAT answer agreed with the [earlier evidence](sc2025-seventh.md).
The run measured decisions. It generated no fresh end-to-end DRAT proofs
and carries no official competition score.

## Separate searches on the remaining input

The [earlier trials](sc2025-seventh.md#remaining-input) include the CPU
local search. Testing the GPU search on small controls exposed a state
transfer bug. The old host code could read zero unsatisfied clauses even
for a pair of contradictory units. The [corrected GPU path](gpu-sls-design.md)
keeps the same buffers from initialization through model extraction.
It passed the final-flip, SAT model and contradictory-unit controls.

Two additional GPU runs used the original DIMACS with 256 walkers,
seed 1, noise 48 and ten million flips per walker. Both reached the
flip limit and returned `UNKNOWN` with exit 0. Neither produced a model.
They are outside the 400 timed trials in the ledger.

| GPU mode | Wall seconds | Unsatisfied clauses in the best final walker |
| --- | ---: | ---: |
| `sls --gpu` | 2,881.24 | 1,985 |
| `sls --gpu --pre` | 3,850.65 | 1,705 |

The second count refers to the preprocessed formula. The two counts
measure different sets of clauses. The GPU release had SHA-256
`dd2cf905fde1df3941e129c4f2490670502269fc004d6342b9c17459ca79be90`
and its Metal source had SHA-256
`ea9b18805340e44987b847a7dccc048fb360a4131a3e3ae8a66f8f5d8706b902`.

The CPU release from the manifest also ran a separate four-worker
comparison using `portfolio INPUT --fast --threads 4 --no-share`.
Both SAT and UNSAT controls passed. The original input reached the
cutoff without a verdict or model. The measured wall time including
termination was 5,000.004499 seconds.

## Audit and replay

From the bit directory, audit the ledger and optionally check saved raw
records and output digests. The model digest covers uncompressed stdout.
A blank lane means the solver emitted no lane label.

```sh
python3 benchmarks/sc2025_uniform.py --standalone
python3 benchmarks/sc2025_uniform.py --standalone --outputs "$RUN_DIRECTORY"
```

To replay an input with the pinned binary, set `WASSAT` to its path.
The auditor verifies the binary digest and supplies the recorded settings
and flags. The caller enforces the deadline and validates the output.

```sh
python3 benchmarks/sc2025_uniform.py --standalone --replay "$CNF"
```

To test a new release with the same settings, start in a clean shell
at the repository root.

```sh
bin/tungsten compile bits/tungsten-wassat/bin/wassat.w --out /tmp/wassat --release --fast --clang --lto
cd bits/tungsten-wassat
set -a
. benchmarks/sc2026-long.env
set +a
WASSAT_ADAPTIVE_SEARCH=1 WASSAT_PROFILE=1 /tmp/wassat "$CNF" --fast --sequential
```
