# Reproducing the measurements

Run these from the checkout root on an Apple M3 Max. Each comparison uses the same Tungsten program on the Cinder and LLVM/Clang backends. The previous binaries are from [armreuse](../armreuse/README.md). The [hash list](binaries.csv) identifies each measured program. The primary set uses the same eight Blood executables as the previous study, built from [82cf7eb](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff). The separate divisor driver also has a Blood program.

## Compiler edit

```sh
bin/tungsten build --strict --release --no-bits
out=benchmarks/blood/armfront
work=$(mktemp -d)
ruby "$out/frontend.rb" "$work/front" > "$work/frontend.csv"
ruby benchmarks/blood/armmir/profile.rb "$work/profile" > "$work/profile.csv"
ruby benchmarks/blood/armmir/phases.rb "$work/profile" > "$work/phases.csv"
```

The first driver takes two private caches through cold and seed builds and six distinct edits. It changes a literal in the compiler’s elapsed-time formatter, alternates order, and checks SHA-256 of both output files in every pair. It compares the default with `TUNGSTEN_LIBRARY_PREFIX_CACHE=0`. The same source paths, compiler and release options apply in each pair. The second driver links and runs the compiler, checking that cached executables are identical to their corresponding initial builds and that the edit is visible. To check the entire edited module independently, run the following inside the copied compiler tree.

```sh
(
  cd "$work/profile"
  unset TUNGSTEN_ROOT
  TUNGSTEN_BACKEND=cinder TUNGSTEN_INCREMENTAL=0 TUNGSTEN_CACHE_DIR="$PWD/cache" \
    TUNGSTEN_LL_PATH="$PWD/fresh.ll" TUNGSTEN_LIBRARY_WIRE_CACHE=0 TUNGSTEN_FUNCTION_EMIT_CACHE=0 \
    bin/tungsten-compiler compile --release --verbose -o fresh --emit-ll compiler/tungsten.w
  cmp fresh.ll edit.ll
  cmp fresh.sidemap edit.sidemap
)
```

## Execution

Use the [previous release setup](../armreuse/REPRODUCE.md) for the program sources, directory structure and launcher options. Keep the two binary sets separate. Set `TUNGSTEN_INCREMENTAL=0` for program builds. Save the Cinder maps alongside each executable with the `.map` suffix. Check that the CPU-specific XOR and shift paths are present before timing. Use a fresh cache for a new CPU. Set `current` and `prior` to absolute paths for each set. In the recorded run these were `build/armfront/ordered` and `build/armreuse/release`. The harness is copied below each release root with `build/blood` linked to that root.

```sh
export BASELINE="$prior" DISPATCH_BASELINE="$prior" BASELINE_LLVM=1
run="$current/benchmarks/blood/run.rb"
dispatch="$current/benchmarks/blood/dispatch"
RUNS=10 MS=12 ruby "$run" > "$work/results.csv"
ruby "$dispatch/flow.rb" --run-only > "$work/flow.csv"
ruby "$dispatch/append.rb" --run-only > "$work/append.csv"
ruby "$dispatch/append.rb" --run-only --pairs > "$work/pairs.csv"
ruby "$dispatch/append.rb" --run-only --alternating > "$work/alternating.csv"
FILTER='^(div-(1024-512|16384-16352|1024-992|4096-4064)|parse-256-|shl-(256|1024)-|add-1024-|sub-1024-|mul-256-|format-1024-|map$|render$|buffer$)' \
  RUNS=30 MS=14 ruby "$run" > "$work/confirm.csv"
env -u BASELINE -u BASELINE_LLVM DIVISORS=1 RUNS=10 MS=10 ruby "$run" > "$work/divisors.csv"
ruby benchmarks/blood/armmir/cold.rb "$prior" "$current" > "$work/cold-positions.csv"
ruby "$out/cold.rb" "$prior" "$current" > "$work/cold-components.csv"
export X="$(brew --prefix llvm)/bin/llvm-objdump"
python3 -B "$out/assembly.py" "$prior" "$current" > "$work/ASSEMBLY.md"
python3 -B "$out/gaps.py" "$current" "$work"
ruby "$out/summary.rb"
```

The [extra arithmetic and mixed controls](rechecks.csv) use 30 rounds of 15 ms for `append`, `float`, `dot`, `mul-16384-63`, `rem-16384-63`, `div-256-128`, `div-16384-16352`, `div-1024-512` and `parse-256-256`. These controls keep `armreuse` as the prior release.

The [division replay](earlier.csv) uses the same driver with `BASELINE` set to the older armmir release, 50 rounds, 15 ms and only the two affected cases. The additional dispatch runs use the same source with case shifts 4 and 25. The longer one-byte controls use three blocks of 20 rounds with `--long-byte` for both single and paired writes. The short repeat drivers use five blocks of 20 rounds each. The cold launch control uses 64 matched program-name lengths with five different execution orders per length.

The [summary script](summary.rb) validates the complete checked-in set next to the script. The [gap script](gaps.py) takes a release folder and a directory holding the five main CSVs. The [loopback probe](MYAKU.md) runs independently.

For the [longer division check](division.csv), pass absolute release directories to `ruby benchmarks/blood/armfront/division.rb "$armmir" "$prior" "$current"`. This runs all three Cinder builds in every order per six rounds with matching program names. It uses 160,000 short or 3,000,000 large quotients per sample and checks full outputs against Ruby before timing. The [quotient packing experiment](packing.csv) used the same arithmetic driver with the normal release as the baseline, 40 rounds, 13 ms and three near-equal width cases. An experimental copy of the assembler encoded `bfxil x0, x10, #0, #48` after `cneg x10, x10, ne` and `mov x0, #0xfffa000000000000`. No change from this experiment is needed to reproduce the main results.

## Placement controls

The initial release without page fitting has [separate hashes](binaries-before.csv). For a controlled link with the installed Cinder, use the same LLVM module and runtime archive twice. Keep the CPU and remaining profile fields fixed. `macho-page-fit=0` selects the old placement. The M3 Max default is 4,096 bytes.

```sh
export TUNGSTEN_ROOT="$PWD" TUNGSTEN_COMPILER="$PWD/bin/tungsten-compiler"
for cap in 0 4096
do
  echo "macho-page-fit=$cap" > "$work/$cap.tune"
  CINDER_TUNE_FILE="$work/$cap.tune" CINDER_SYMBOL_MAP="$work/$cap.map" TUNGSTEN_SHARD_CACHE=0 \
    bits/tungsten-cinder/bin/cinder compile -mcpu=native -O3 --no-debug --lto "$current/match.ll" -o "$work/$cap"
done
ruby "$out/placement.rb" "$work/0" "$work/4096" "$prior/w" "$current/w"
```

The diagnostic sweep in [cold-layout.csv](cold-layout.csv) added 0 through 14,336 bytes of ARM64 NOPs in 2,048-byte steps at the start of the merged text buffer before atom layout with fitting off. The separate [page-fit.csv](page-fit.csv) trial used the known 0x580 header of this image and experimental caps of 0, 4,096, 8,192 and 16,384. The last two served as sensitivity checks. The final linker computes the real header, rejects caps over 4,096 and also enforces a total budget. The final arithmetic image and 4,096-byte trial have identical symbol maps.

## Dispatch layout

The [CSV](dispatch-layout.csv) reports nanoseconds per call. Each run used `mono` or `alternating`, 2,000,000 calls and seed 7429 with a shuffled executable order (Python seed 278). Outputs had to agree on each trial. The [first link](binaries-before.csv) and [second link](binaries-page.csv) each supplied ten Clang objects plus the matching native runtime archive. To isolate placement, retain the release link arguments with a forwarding `TUNGSTEN_CC` that logs its argv before executing the normal compiler. Keep the cached shard objects and runtime archives. Reissue the two links with each archive in turn, keeping the object order fixed. These are the four columns ending in `_a` and `_b`.

For the columns ending in `_group`, pass `-Xlinker -order_file -Xlinker runtime/apple-m3-max.order` once on the final link with B. The `_single` and `_reverse` controls use only the one-argument entry or reverse the four lines, respectively. The first two links predate that default. One can remove the order option for the ungrouped control when replaying a current Clang link. The two original programs had different static string IDs and shard contents. Check the addresses in each new link.

## Focused checks

```sh
python3 scripts/test-library-prefix-cache.py
bash scripts/test-library-wire-cache.sh
bash scripts/test-target-probe-cache.sh
bash scripts/test-clang-dispatch-order.sh
bash scripts/test-build-store.sh
ruby scripts/test-cinder-reuse.rb
bin/tungsten --release bits/tungsten-cinder/spec/field_guard_spec.w
bin/tungsten --release bits/tungsten-cinder/spec/loop_alignment_spec.w
bin/tungsten --release spec/core/udp_socket_fairness_spec.w
bin/tungsten --release spec/compiler/generic_reopen_spec.w
bin/tungsten --release spec/compiler/alternating_call_spec.w
bin/tungsten --release spec/numeric/bigint_quotient_windows_spec.w
```

The socket regression needs loopback access. It finishes after a finite number of yields even if the scheduler only polls when idle. The other two native scheduling controls cover a quiet socket with a deadline and a persistent event loop.
