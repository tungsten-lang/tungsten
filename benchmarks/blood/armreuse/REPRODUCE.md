# Reproducing the release study

[Results](README.md) · [Build measurements](COMPILER.md) · [Linked code](ASSEMBLY.md)

## Setup

Use a native Apple M3 Max. Keep the current compiler and both release
directories available. The [previous release](../armmir/README.md) is
the baseline for timings. The clean checkout is the bootstrap reference.
[Executable hashes](binaries.csv) identify the two comparison sets.
[The first pilot](binaries-initial.csv), [the 16 KiB experiment](binaries-before.csv)
and [the 8 KiB experiment](binaries-half-page.csv)
identify earlier Cinder links. All eight Blood programs were reused from
the [pinned source](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff).
All times are local. The benchmarks check results before recording times.

From the checkout root, follow the [program setup and release commands](../armmir/REPRODUCE.md).
Use `--release`, with `TUNGSTEN_INCREMENTAL=0` for the timed program builds.
Keep the IR in `TUNGSTEN_LL_DIR` and set `CINDER_SYMBOL_MAP` to the
corresponding binary path plus `.map`. In the release directory keep
`w` and `llvm` for the two arithmetic programs, `b` and `b_fma` for Blood,
`inc-cinder` and `inc-clang` for the repeated increments, plus the six
subdirectories `flow`, `flow-4`, `flow-25`, `append`, `pairs` and
`alternating`. Set `BASELINE` and `DISPATCH_BASELINE` to the previous
release and `BASELINE_LLVM=1`. The drivers normally use `build/blood` for
the current release. For this run the drivers were copied into each release
folder under `benchmarks/blood` with a local `build/blood` symlink to
that release. Hashes and addresses may differ after any source or toolchain edit.

## Timing and controls

* Use `RUNS=10 MS=12` with [run.rb](../run.rb). The flow and literal
  drivers run 20 balanced rounds. The `flow-4` and `flow-25` controls set
  `CASE_SHIFT` to 4 and 25. The 15-bit repeat and the short byte controls
  each concatenate five 20-round sets. Run the [append driver](../dispatch/append.rb)
  with `--run-only --long-byte` three times with and without `--pairs`.
  To repeat width five, replace `widths = [1] if long_byte` with
  `widths = [5] if long_byte` in a private driver copy. All of these
  repetitions run the unchanged executables. For the [wider repeats](wider.csv),
  select `widths = [5, 6, 10, 24]` in a private driver copy and run
  `--run-only` with and without `--pairs` in five sets of 20 rounds
  at the original 400,000 appends per case.
* [Confirmation](confirm.csv) and [recheck](recheck.csv) use `RUNS=30 MS=14`
  and a `FILTER` matching the case names in each file. For confirmation add
  `[960,1088].map { |bits| make_case("xor",bits,bits) }` to the driver's
  matrix in a private copy. Use 60 rounds at 10 ms for `bytes` and `buffer`.
* Use the [previous controls](../armmir/REPRODUCE.md#programs-and-baselines)
  for 200 cold increments, 320 matched-name launches, 100 short and long
  increment batches and 120 resident fills. Both versions now have two
  guarded direct calls for clear and size and two calls to the fill helper.
  Check the IR for those counts in both versions. Run [fill.rb](fill.rb)
  with the resident and pilot resident directories for a longer independent
  4 KiB control. The pilot is the build before any extra large-function
  alignment. Compare [the earlier long run](fill-before.csv) and
  [its hashes](fill-before-hashes.csv) separately. Pass the 16 KiB
  pilot directory and an additional argument of `64` to repeat the small
  fill for one million iterations. Repeat the 320-launch control once
  after the other tests with the same programs.
* The [machine IR controls](../armmir/REPRODUCE.md#machine-ir-controls)
  run on identical saved release IR. Use the previous `codegen.rb` and
  `machine.rb`. Keep the normal release in the timing rotation.
* To repeat [the caller sweep](caller-positions.csv), reserve 64 bytes in a
  temporary linker around the arithmetic dispatcher and slide its position
  in eight-byte increments. Check the other entries against each other
  within this set. Run one warm-up and 24 randomized rounds with seed
  1079. Use 750,000 operations, 260,000 for parsing and 90,000 for
  1,024-by-512 division. The [policy sweep](alignment-grid.csv) separately
  varies the minimum atom size and alignment in the final linker. Link
  each of the six combinations from the same `match.ll`. Use randomized
  input and program order with seed 1079, one warm-up, 14 measured rounds
  and the iteration counts in the CSV. The baseline column uses the
  previous release binary. Check the answers against the arithmetic
  driver's expected sums. The [follow-up](thresholds.csv)
  holds the alignment at 64 bytes, varies the threshold from 4 KiB through
  32 KiB and includes 800,000 64-byte resident fills. Check their sum
  against 51,200,000. The two types of sweep answer different questions.
  Moving one caller isolates its position. The other trials measure the effect across
  an entire link.

## Measuring a compiler edit

Build the compiler first. The profiling directory must be new. These
commands time incremental compilation with private caches.

```sh
study=benchmarks/blood/armreuse
work="$(mktemp -d)"
ruby benchmarks/blood/armmir/profile.rb "$work/profile" > "$work/profile.csv"
ruby benchmarks/blood/armmir/phases.rb "$work/profile" > "$work/phases.csv"
ruby "$study/rebuild.rb" "$work/profile" > "$work/rebuild.csv"
ruby scripts/test-cinder-reuse.rb
```

## Inspecting the actual binaries

Run profiling separately from every timing above. Set `release` to the
current release folder. Sampling requires permission to profile the
benchmark subprocesses. The sample workload scales counts from a prior
timing run. Only the arithmetic driver and flow program need stack samples.
For small literal loops the comparison finds the relevant static fill call.
Copy the main timing CSVs into `work` before running the region extractor.

```sh
export X=/opt/homebrew/opt/llvm/bin/llvm-objdump
export PYTHONDONTWRITEBYTECODE=1
SAMPLE_SCALE=2 ruby "$study/sample.rb" "$release" "$work/stacks"
python3 "$study/inspect_code.py" "$release" "$work/profiles.csv" "$work/stacks"
python3 "$study/regions.py" "$release" "$work" "$work"/profile/cache/runtime*.sidemap \
  "$release/w.sidemap" "$release/flow/cinder.sidemap"
ruby "$study/summary.rb" > "$work/MEASUREMENTS.md"
```

The region extractor uses the offsets from the measured link. Recheck
offsets and hashed aliases after compiler changes. The optional
`profiles-before.csv` and `profiles-initial.csv` let the extractor use
stacks from the 8 KiB and original experiments to choose a function
when a final run has no samples. The
analysis still disassembles only the current link. [summary.rb](summary.rb)
reads all recorded CSVs next to the script. Use a copy there with the
corresponding raw files to regenerate the tables for another experiment.
