# Reproducing the measurements

The host was an Apple M3 Max running macOS 27.3.1 with Homebrew Clang 23.1.8. Use the [program setup](../armreuse/REPRODUCE.md#setup) and [release builds](../armcopy/REPRODUCE.md). Blood was pinned to [82cf7eb](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff). Both releases used the same Blood binaries. The [hashes](binaries.csv) identify the previous and final programs and the saved input modules. The earlier worktree programs are needed for historical comparisons. Checking out HEAD alone will not reproduce them.

Run from the checkout root and set these paths for your machine. Keep all comparisons on one host. Record the LLVM IR with `TUNGSTEN_LL_DIR` and direct linker maps with `CINDER_SYMBOL_MAP`. For each release keep the Cinder module as `match.ll` and the Clang module as `clang.ll`. Compile every Tungsten program with `--release` and `TUNGSTEN_INCREMENTAL=0`.

```sh
bin/tungsten build --strict --release --no-bits
older="$PWD/build/armspill/release"
prior="$PWD/build/armcopy/release"
current="$PWD/build/armhome/release"
out="$PWD/benchmarks/blood/armhome"
tools="$out/../armcopy"
work=$(mktemp -d)
export BASELINE="$prior" DISPATCH_BASELINE="$prior" BASELINE_LLVM=1
export X="$(brew --prefix llvm)/bin/llvm-objdump"
run="$current/benchmarks/blood/run.rb"
```

## Timing

Run the [main commands](../armfront/REPRODUCE.md#execution) through the cold launch test, using the filters below in place of the older confirmation list. Keep the initial 120 arithmetic and general cases, 11 flow cases and 15 append cases separate from repeats. Blood has no corresponding mono or alternating receiver workload. The two cases called alternating receiver and alternating append test different operations.

```sh
BASELINE="$older" FILTER='^(mul-128-128|mul-256-256|sub-256-256|scan)$' RUNS=30 MS=14 \
  ruby "$prior/benchmarks/blood/run.rb" > "$work/before.csv"
FILTER='^(div-(1024-512|16384-16352|1024-992|4096-4064)|parse-256-|shl-(256|1024)-|add-1024-|sub-1024-|mul-(128|256)-|sub-256-|scan$|format-1024-|map$|render$|buffer$)' \
  RUNS=30 MS=14 ruby "$run" > "$work/confirm.csv"
FILTER='^(xor-(256|1024|4096)-|shl-4096-|rem-(1024-63|4096-4064)|format-(16384|65536)-|bytes$|square-(128|256)-|sub-4096-)' \
  RUNS=30 MS=14 ruby "$run" > "$work/recheck.csv"
FILTER='^(mul-(32768-32768|65536-65536)|div-65536-32768|square-65536-65536)$' \
  RUNS=30 MS=14 ruby "$run" > "$work/large.csv"
ruby "$out/targets.rb" armspill="$older/llvm" armcopy="$prior/llvm" current="$current/llvm" > "$work/targets.csv"
```

Use the [resident, cold and long runs](../armcopy/REPRODUCE.md#resident-memory-and-three-release-controls) and the same five short blocks and three long blocks of flow and append repeats as armcopy. For the three-release controls supply armspill, armcopy and the current program directories in that order. Each control directory also needs `resident/clang/measure`, which can be a symlink. Relabel the two historical headers and launch-order fields from the earlier scripts.

```sh
for script in controls division
do
  ruby "$tools/$script.rb" "$older" "$prior" "$current" |
    sed 's/armspill/armcopy/g;s/armfront/armspill/g' > "$work/$script.csv"
done
```

## Holding the compiler inputs fixed

Use three direct linkers on the final module and the same runtime. Set `old_cinder` to the saved previous Cinder executable. To produce `allocator_only`, build a private copy of the new Cinder with only the change to `macho_page_fit_padding` reverted. Use the same CPU and cache for all three. Verify that the final direct compile is byte-identical to the ordinary release build before interpreting results.

```sh
export TUNGSTEN_SHARD_CACHE=0 TUNGSTEN_INCREMENTAL=0 TUNGSTEN_ROOT="$PWD"
export TUNGSTEN_COMPILER="$PWD/bin/tungsten-compiler"
for build in prior allocator final
do
  case "$build" in
    prior) compiler="$old_cinder" ;;
    allocator) compiler="$allocator_only" ;;
    final) compiler="$PWD/bits/tungsten-cinder/bin/cinder" ;;
  esac
  mkdir -p "$work/$build"
  CINDER_SYMBOL_MAP="$work/$build/w.map" "$compiler" compile -mcpu=native -O3 \
    --no-debug --lto "$current/match.ll" -o "$work/$build/w"
done
cmp "$work/final/w" "$current/w"
python3 -B "$tools/copies.py" prior="$work/prior/w" allocator="$work/allocator/w" final="$work/final/w" > "$work/same-ir.csv"
python3 -B "$out/loops.py" prior="$work/prior/w" final="$work/final/w" > "$work/loops.csv"
ROUNDS=30 ruby "$out/targets.rb" --allocator prior="$work/prior/w" allocator="$work/allocator/w" final="$work/final/w" > "$work/allocator.csv"
ruby "$out/pages.rb" "$prior/w" "$work/allocator/w" "$work/final/w" > "$work/page.csv"
python3 -B "$tools/copies.py" armcopy="$prior/w" current="$current/w" > "$work/copies.csv"
python3 -B "$tools/clang_paths.py" "$prior/llvm" "$current/llvm" > "$work/clang-paths.csv"
python3 -B "$out/paths.py" previous-cinder="$prior/w" current-cinder="$current/w" \
  previous-clang="$prior/llvm" current-clang="$current/llvm" > "$work/paths.csv"
ruby "$out/check.rb" "$current" "$work"
python3 -B "$out/../armspill/gaps.py" "$current" "$work"
```

For the argument-copy control, build `withargs` from the final Cinder with just the changes in `emit_prologue` reverted. Use that copy on the same release modules. The preliminary [loan experiment](loans.csv) predates this prologue change. It used ten randomized rounds with 900,000 operations each, except for 360,000 for wide subtraction. The five programs were armcopy, the allocator without borrowing the limit, the allocator borrowing on every eligible pre-test, the guarded version and a version requiring an estimated net saving greater than four. Its division case uses 16,384 and 16,352 bits. The final comparisons use balanced orders.

```sh
python3 -B "$tools/copies.py" with_dead="$withargs/w" final="$current/w" > "$work/parameters.csv"
python3 -B "$out/paths.py" prior="$prior/flow/cinder" saved="$withargs/flow/cinder" \
  final="$current/flow/cinder" prior-pair="$prior/pairs/cinder" final-pair="$current/pairs/cinder" \
  > "$work/dispatch-paths.csv"
```

## Clang layout controls

The [compiler wrapper](link_variants.py) saves links of the same inputs with the original order, with two multiply wrappers moved, and with the scan moved. Use the original worktree for the previous link and the updated worktree for the second link. Unset `TUNGSTEN_ROOT` and `TUNGSTEN_COMPILER` when switching toolchains. Run the first command twice with `version` set to `old` and `new` respectively. Check binary identity in each build. An LTO relink can change additional instructions, so inspect the linked output.

```sh
REAL_CC=$(bin/commands/toolchain.sh cc) TUNGSTEN_CC="$out/link_variants.py" \
  VARIANTS="$work/$version" TUNGSTEN_BACKEND=clang TUNGSTEN_INCREMENTAL=0 \
  bin/tungsten --release -o "$work/$version-program" build/blood/match.w
cmp "$work/old/repeat/llvm" "$prior/llvm"
cmp "$work/new/repeat/llvm" "$current/llvm"
ruby "$out/targets.rb" armcopy="$prior/llvm" placed="$work/old/placed/llvm" \
  scanfirst="$work/old/scanonly/llvm" > "$work/relink.csv"
ruby "$out/targets.rb" armcopy="$prior/llvm" placed="$work/old/placed/llvm" \
  updated="$current/llvm" both="$work/new/placed/llvm" > "$work/placement.csv"
ROUNDS=48 ruby "$out/targets.rb" --xor armcopy="$prior/llvm" old_moved="$work/old/scanonly/llvm" \
  updated="$current/llvm" new_moved="$work/new/scanonly/llvm" > "$work/xor-layout.csv"
```

Run `ruby "$out/summary.rb"` to validate and render the archived CSVs. To check fresh results, put a copy of the script next to the new files. The script checks shape, checksums and the complete blocks of launch orders in the targeted comparisons. The main harness performs its own result checks before publishing each timing.
