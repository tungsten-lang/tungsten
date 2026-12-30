# Reproducing the ARM64 comparisons

This run used the same Apple M3 Max, macOS 27.3.1 and Clang 23.1.8 for the paired releases. The compiler on each side came from its own source tree. The baseline was the clean coordinated merge at `2143d96c6`. The other tree contained the changes in this report on top of that commit. Separate trees kept concurrent changes to Metal, Quartz and compiler targets out of the measurements. Both builds printed `VERIFIED stage 1 .ll == stage 2 .ll`.

## Inputs

Use the [matched kernels](../armreuse/REPRODUCE.md#setup), [release layout](../armcopy/REPRODUCE.md) and [dispatch programs](../dispatch/). Blood ran from the same archived [82cf7eb](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff) binaries for all comparisons. [Executable and IR hashes](binaries.csv) and [resident executable hashes](resident-hashes.csv) identify the artifacts. The source for the resident fill is [resident.w](../armnext/resident.w). The `armcopy` and `armhome` columns require the saved binaries from those runs.

For each Tungsten revision, build the toolchain from its root and put the matched Cinder and Clang executables in `$release/w` and `$release/llvm`. Use an absolute path for each release directory. Preserve both modules and the Cinder symbol map.

```sh
bin/tungsten build --strict --release --no-bits
export TUNGSTEN_INCREMENTAL=0
mkdir -p "$release"
TUNGSTEN_BACKEND=clang TUNGSTEN_LL_DIR="$release" bin/tungsten --release -o "$release/llvm" "$input/match.w"
cp "$release/match.ll" "$release/clang.ll"
TUNGSTEN_BACKEND=cinder TUNGSTEN_LL_DIR="$release" CINDER_SYMBOL_MAP="$release/w.map" \
  bin/tungsten --release -o "$release/w" "$input/match.w"
TUNGSTEN_BACKEND=cinder bin/tungsten --release -o "$release/measure" benchmarks/blood/armnext/resident.w
```

## Timings

Use the [suite instructions](../armfront/REPRODUCE.md#execution) for the other executables, alternate flow layouts, appends, repeated dispatch, long batches and resident checks. Run these from the suite checkout with `$merged` and `$current` set to the two release directories, and `$out` pointing to a fresh output directory.

```sh
export BASELINE="$merged" DISPATCH_BASELINE="$merged" BASELINE_LLVM=1
run="$current/benchmarks/blood/run.rb"
RUNS=10 MS=12 ruby "$run" > "$out/results.csv"
FILTER='^(div-(1024-512|16384-16352|1024-992|4096-4064)|parse-256-|shl-(256|1024)-|add-1024-|sub-1024-|mul-(128|256)-|sub-256-|scan$|format-1024-|map$|render$|buffer$)' \
  RUNS=30 MS=14 ruby "$run" > "$out/confirm.csv"
FILTER='^(xor-(256|1024|4096)-|shl-4096-|rem-(1024-63|4096-4064)|format-(16384|65536)-|bytes$|square-(128|256)-|sub-4096-)' \
  RUNS=30 MS=14 ruby "$run" > "$out/recheck.csv"
env -u BASELINE -u BASELINE_LLVM DIVISORS=1 RUNS=10 MS=10 ruby "$run" > "$out/divisors.csv"
```

The [target runner](targets.rb) accepts two to five named programs. The three suites use 72, 96 and 288 rounds by default. XOR and fill cycle through all 24 program permutations per block. Cold launches use a reproducible independent random order for each trip count, the same process name for each executable and the full integer as the oracle. Zero iterations still construct the initial value. Each program times its own work, excluding process launch.

```sh
runner=benchmarks/blood/armpath/targets.rb
for suite in xor fill seed; do
  case "$suite" in
    xor) exe=llvm ;;
    fill) exe=measure ;;
    seed) exe=w ;;
  esac
  ruby "$runner" "$suite" armcopy="$armcopy/$exe" armhome="$armhome/$exe" \
    merged="$merged/$exe" current="$current/$exe" > "$out/$suite.csv"
done
```

The longer 400,000-byte check uses [resident_pairs.rb](resident_pairs.rb). It measures both directions of every order to control for first and last position.

```sh
ruby benchmarks/blood/armpath/resident_pairs.rb armcopy="$armcopy/measure" armhome="$armhome/measure" \
  merged="$merged/measure" current="$current/measure" > "$out/paired-fill.csv"
```

To check the saved measurements locally, run `ruby benchmarks/blood/armpath/summary.rb`. It validates the case counts, paired round counts, checksums and balanced orders before printing the tables. Timing changes are medians of paired ratios. Individual medians are shown for scale. Results below a few percent can change direction across runs on this shared host.

## Code generation

Use the [Cinder inspection commands](../armhome/REPRODUCE.md) with the same final `match.ll`, runtime and `-mcpu=native -O3 --no-debug --lto` for each backend variant. For the allocation comparison, disable only the call to `promote_path_loads` and the extra weight for incoming PHI operands, separately and together. For the legacy vector comparison, use the previous `scalarize_vecs && whole && mod_info.whole_vectors` predicate. Collect a separate `CINDER_SYMBOL_MAP` per executable.

[loops.py](../armhome/loops.py) follows all cycles between consecutive clock calls, including out-of-line blocks. [copies.py](../armcopy/copies.py) scans the whole linked function for single-register SP loads and stores. These are different counts. The loop total includes frame-pointer references and paired accesses. Neither is a count of instructions executed at runtime.
