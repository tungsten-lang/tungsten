# Reproducing the release measurements

Use the [program layout](../armreuse/REPRODUCE.md) and
[main execution commands](../armfront/REPRODUCE.md#execution) from the
checkout root. The machine was an Apple M3 Max running macOS 27.3.1 with
Homebrew Clang 23.1.8. The [program hashes](binaries.csv) identify the
programs. Blood was pinned to [82cf7eb](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff).
Reuse the same Blood executables in all pairs. This study needs the actual
archived worktree builds for comparisons. HEAD alone cannot recreate them.

Set `armfront`, `prior` and `current` to the absolute paths of the
armfront, armspill and new program directories, respectively. In this run
they were `build/armfront/ordered`, `build/armspill/release` and
`build/armcopy/release`. Run the strict build below. Compile each Tungsten
program with `--release` and `TUNGSTEN_INCREMENTAL=0` on each backend.
Keep the LLVM IR with `TUNGSTEN_LL_DIR` and save Cinder maps using
`CINDER_SYMBOL_MAP` set to the executable name plus `.map`. For the
main arithmetic program keep `match.ll` for Cinder and `clang.ll` for
Clang. Verify the selected CPU paths before timing.

```sh
bin/tungsten build --strict --release --no-bits
out=benchmarks/blood/armcopy
work=$(mktemp -d)
export BASELINE="$prior" DISPATCH_BASELINE="$prior" BASELINE_LLVM=1
run="$current/benchmarks/blood/run.rb"
dispatch="$current/benchmarks/blood/dispatch"
```

Run the linked armfront commands for 10 rounds at 12 ms, the four
dispatch sets, shifts 4 and 25, the 30-round confirmation at 14 ms,
divisor controls, and the 320 matched-name cold launches. For the five
20-round repeats, restrict the flow driver to `inline callback sparse
mono alternating` and the append driver to width 1. Run both single
and paired modes. For the three long repeats use `--long-byte` and both
modes. Concatenate blocks with a single header, adding 20 to the round
number per block. The extra 30-round recheck covers six arithmetic or general workloads
flagged by the preliminary timing run. After the final main run a seventh
case, sieve, used the same settings in a separate invocation.

```sh
FILTER='^(append|bytes|mul-128-128|scan|square-65536-65536|sub-256-256)$' \
  RUNS=30 MS=14 ruby "$run" > "$work/recheck.csv"
FILTER='^sieve$' RUNS=30 MS=14 ruby "$run" | tail -n +2 >> "$work/recheck.csv"
ruby benchmarks/blood/armmir/cold.rb "$prior" "$current" > "$work/cold-positions.csv"
ruby "$out/division.rb" "$armfront" "$prior" "$current" > "$work/division.csv"
python3 "$out/copies.py" armspill="$prior/w" current="$current/w" > "$work/copies.csv"
```

## Resident memory and three-release controls

Each release directory supplied to [controls.rb](controls.rb) must contain
`w` and `resident/clang/measure`. A private directory with symlinks is fine.
Build `measure` from [resident.w](../armnext/resident.w) for both backends
and save `resident.ll` next to each executable. In this example `resident`
has directories `before` and `after`, each containing `clang` and `cinder`.
The two increment binaries per release are built from
[increment.w](../addloops/increment.w) as `inc-cinder` and `inc-clang`.

```sh
ruby "$out/controls.rb" "$armfront" "$prior" "$current" > "$work/controls.csv"
COLD=1 ruby "$out/controls.rb" "$armfront" "$prior" "$current" > "$work/cold-all.csv"
for i in 0 1 2
do
  ruby "$out/resident.rb" "$resident" "$i" 2> "$work/resident-hashes.csv" |
    awk -v n="$i" 'NR!=1||n==0'
done > "$work/resident.csv"
for i in 0 1 2
do
  ruby "$out/long-batches.rb" "$prior" "$current" |
    awk -F, -v r="$i" 'BEGIN{OFS=","} NR==1{if(!r)print;next} {$2+=r*20;print}'
done > "$work/long-batches.csv"
```

The short controls use all six program orders in each block. The longer
cold test also exhausts all six orders for each of 64 executable-name
lengths three times. Launches have separate address spaces. The program's
timer excludes process launch. The zero-trip input still builds the same
wide seed and checks the complete result.

## Placement experiment

The archived [placement](placement.csv) and [touch](page.csv) studies
used an intermediate pre-final module. Relink a single fixed module with
the [placement procedure](../armfront/REPRODUCE.md#placement-controls).
In a private linker, vary only the small-function cap in
`macho_page_fit_padding` through 0, 64, 128, 256, 512 and 1,024. Keep the
large-function limit, header computation and cumulative budget fixed.
Pass armspill followed by the six links in order to
[placement.rb](../armfront/placement.rb). The order field records zero-based
indices into the timing columns. The headers in the archived CSVs use
short names for the executables.

For the touch test, immediately after the preflight call in a private
copy of the module, insert the following diagnostic load.

```llvm
%page_touch = load volatile i8, ptr @w_bit_shl, align 1
```

For each of the two caps 0 and 1,024 repeat with symbols `w_preflight`,
`w_bit_shl` and `w_bigint_loop_add` in that order. Confirm identical
addresses within each group and check page membership in the map.
Use the same placement driver on the six links. The current layout may
differ. The [assembly notes](ASSEMBLY.md) explain this diagnostic.

For [the final layout pair](layout.csv), build a private Cinder with the
same sources, with an optional early return of zero for `size < 12288`
in `macho_page_fit_padding`. Link the final `match.ll` at both settings.
Confirm the normal link has the same symbol map as the measured Cinder
release. For the [increment experiment](increment-guard.csv), keep the
normal placement rule and build another private copy that declines
non-immediate steps in the `:loop_add` arm of `try_native_call?`. Keep
the same Cinder options. The first time column has been renamed to
`runtime` for that experiment.

```sh
ruby "$out/layout.rb" "$large_only" "$default" > "$work/layout.csv"
ruby "$out/layout.rb" "$call_runtime" "$default" | sed 's/large_only/runtime/g' > "$work/increment-guard.csv"
```

## Regression checks and table generation

```sh
for spec in call_allocation machine_ir tls_load loop_alignment callee_save asm_word \
  arm_dispatch arm_tail indexed_load modular_loop scalar_peephole return_edge \
  large_slots runtime_import field_guard
do
  TUNGSTEN_BACKEND=cinder bin/tungsten --release "bits/tungsten-cinder/spec/${spec}_spec.w"
done
for spec in spec/numeric/bigint_add_carry_spec.w spec/compiler/short_literal_append_spec.w
do
  for backend in cinder clang
  do
    TUNGSTEN_BACKEND="$backend" bin/tungsten --release "$spec"
  done
  bin/tungsten run --interpret "$spec"
  bin/tungsten --ruby "$spec"
done
export X="$(brew --prefix llvm)/bin/llvm-objdump"
python3 -B "$out/clang_paths.py" "$prior/llvm" "$current/llvm" > "$work/clang-paths.csv"
python3 -B benchmarks/blood/armspill/gaps.py "$current" "$work"
cp "$out/summary.rb" "$work/"
ruby "$work/summary.rb" > "$work/MEASUREMENTS.md"
```

The first macOS arm64 block in [test-cinder.sh](../../../scripts/test-cinder.sh)
compiles the linker, links a second executable, then runs the child.
To check the archived rows directly run `ruby benchmarks/blood/armcopy/summary.rb`.
The table generator checks case and round coverage, checksums and
the ordering constraints of the dedicated controls.
