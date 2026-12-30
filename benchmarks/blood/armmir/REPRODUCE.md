# Reproducing the measurements

[Results](README.md) · [Tables](MEASUREMENTS.md) · [Compiler build study](COMPILER.md)

## Programs and baselines

Use the [release setup](../armgaps/README.md#reproduction), the [source generator](../build.rb) and the [arithmetic driver](../run.rb) from the same checkout as the compiler. Build with `--release`. Keep separate copies of the earlier and current programs. Use `TUNGSTEN_INCREMENTAL=0` when building the probes. Keep the LLVM inputs with `TUNGSTEN_LL_DIR` and a Cinder side map with `CINDER_SYMBOL_MAP`. The Cinder and Clang columns are two backends compiling the same Tungsten source. Blood uses its own source, compiler and runtime.

The working release measured in [armnext](../armnext/README.md) is the timing baseline. Its binaries already include local changes. The clean Git checkout checks whether the compiler still reproduces itself. These serve different purposes. The [hashes](binaries.csv) identify the arithmetic programs, the two LLVM inputs, the increment probes and the six flow or append program groups. All eight Blood binaries match the earlier copies byte for byte. The [Blood source revision](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff) is pinned. The older baseline in replay, recovery and the launch scan is [armwrap](../armwrap/README.md).

Set `BASELINE` and `DISPATCH_BASELINE` to the previous release directory and `BASELINE_LLVM=1`. The normal driver expects the current programs under `build/blood`. The arithmetic programs are `w`, `llvm`, `b` and `b_fma`. The dispatch programs live in `flow`, `flow-4`, `flow-25`, `append`, `pairs` and `alternating`. The timed runs used separate release folders with these layouts so earlier binaries could stay intact.

```sh
export BASELINE_LLVM=1
export DISPATCH_BASELINE="$BASELINE"
RUNS=10 MS=12 ruby benchmarks/blood/run.rb
ruby benchmarks/blood/dispatch/flow.rb --run-only
ruby benchmarks/blood/dispatch/append.rb --run-only
ruby benchmarks/blood/dispatch/append.rb --run-only --pairs
ruby benchmarks/blood/dispatch/append.rb --run-only --alternating
```

Use [the flow driver](../dispatch/flow.rb) and [literal driver](../dispatch/append.rb) without `--run-only` to build their respective programs. For the two shift controls set `CASE_SHIFT=4` or `CASE_SHIFT=25` at build and run time. These shift the switch key extraction. They are separate from BigInt shifts.

## Timing and checks

* The primary comparison contains 120 arithmetic and general workloads, 11 control-flow tests and 15 literal append cases. The two receiver tests have no equivalent Blood program. Timings use all measured rounds including short, optimized loops. Report medians of elapsed times and paired changes. A ratio of the displayed medians may differ from the median of the round-by-round ratios.
* The arithmetic harness checks full results at four iterations before the timed checksum runs. Its calibration target applies to the variable-count cases. Flow and literal studies use 20 paired rounds. For the 100-round repeats, restrict the cases in the timing drivers to `inline callback sparse mono alternating` and one-byte literal widths and run five sets. Each set uses the same linked binaries. For the longer byte control, run the original driver with `--long-byte` in single and paired modes three times for 60 rounds of 4,000,000 appends. For byte and buffer sums use `FILTER='^(bytes|buffer)$' RUNS=60 MS=10`.
* For arithmetic follow-ups, append `[960, 1088].map { |bits| make_case("xor", bits, bits) }` to the default matrix in a private copy of the runner. Restrict `FILTER` to the case names in each CSV. Use 16 rounds at 12 ms for [replay](replay.csv), 30 at 14 ms for [confirmation](confirm.csv) and 25 at 13 ms for [recovery](recovery.csv). Replay compares armnext with armwrap. Recovery compares this release with armwrap.
* Run [the quotient check](../armnext/quotients.rb) with the current release folder. [The launch scan](../armnext/launch.rb) takes the armwrap, armnext and current folders, in order. It changes the launch string and rechecks the slowest single position per program and its neighbors ten times. A high scan value alone is insufficient to call a spike repeatable.
* [Cold increments](../armwrap/cold.rb) run in 200 new processes per program. [The additional cold control](cold.rb) takes the same two release folders and rotates all five programs at 64 equal launch-name lengths for a total of 320 runs per program. [Increment batches](../addloops/batches.rb) take the previous and current directories. The long run uses 8,192 repetitions for every seed pattern. Run five sets of 20 rounds, or three sets in the historical replay. Each batch represents 500,000 source increments. The optimizer can reduce these to one counted update.
* Compile [the resident buffer probe](../armnext/resident.w) on each release into `before/{cinder,clang}` and `after/{cinder,clang}`. Put `measure` and `resident.ll` in each directory. Run [resident.rb](resident.rb) with the containing folder and a batch number from 0 through 2. Concatenate the three sets of 40 measured rounds with just the first header. The driver verifies both fill calls and checks for guarded clear and size calls in the new IR.
* [The placement experiment](ASSEMBLY.md) used a private copy of the previous linker. Reserve a fixed 64-byte budget for each of the four functions in [offsets.csv](offsets.csv). Move zero through 56 bytes of each budget in eight-byte steps from after to before its function. Verify the other entry addresses and compare normalized instructions without filler or relocations. Run one warm-up and 24 randomized rounds of a million operations each. These special links only diagnose sensitivity.

## Machine IR controls

For each setting, pass the same saved `match.ll` and `flow.ll` to the installed `bits/tungsten-cinder/bin/cinder compile -mcpu=native -O3 --no-debug --lto`. Set `TUNGSTEN_ROOT` to the checkout, `TUNGSTEN_SHARD_CACHE=0` and `CINDER_SYMBOL_MAP` to the output path plus `.map`. Use `-fno-machine-ir` for the disabled folder and `-fmachine-ir` for the enabled folder. Name the binaries `match` and `flow`.

```sh
study=benchmarks/blood/armmir
X=/opt/homebrew/opt/llvm/bin/llvm-objdump ruby "$study/codegen.rb" "$off" "$on"
ruby "$study/machine.rb" "$release" "$off" "$on"
ruby "$study/summary.rb"
```

The [counter](codegen.rb) reads linked ARM64 instructions and the [timing comparison](machine.rb) reuses the normal operand and checksum checks. The latter compares the enabled link's symbol map with the normal CLI build. [The compiler experiment](COMPILER.md) contains the separate self-build and object generation commands. [summary.rb](summary.rb) validates round counts and recorded checksums and regenerates [the measurement tables](MEASUREMENTS.md). Historical comparisons require the saved versions of the earlier executables.

### Additional layout controls

To reproduce the two single-function sweeps, use the first machine pass before the paired shift selection in `select_integer`. Recompile the same arithmetic module. In separate sets of links reserve 64 bytes around either the multiply dispatcher or the arithmetic caller. Split the reservation between leading and trailing padding, never changing the other entry points within a sweep. Use 1,000,000 iterations per case for the dispatcher and 750,000 for the caller. Each sweep has one warm-up and 24 measured rounds. Vary case and program order with seed 1079 and check the independently computed low-word sum at each run. The placement tables compare variants within each group. Adding a reservation can move subsequent symbols relative to a production link.
