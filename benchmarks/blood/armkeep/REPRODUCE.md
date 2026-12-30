# Reproducing the M3 Max run

## Builds

This run used an Apple M3 Max, macOS 27.3.1 and Homebrew Clang 23.1.8. The previous release is [armpath](../armpath/README.md), including its local changes. The final source is based on `5837ae497` with that work and the changes described [here](README.md). A separate tree excluded concurrent edits in the shared checkout. For the two additional historical controls, `merge` is the clean coordinated merge at `2143d96c6` and `armcopy` is the [older fast release](../armcopy/README.md). The historical comparisons require those archived builds.

Use the [matched programs](../armreuse/REPRODUCE.md#setup), [release layout](../armcopy/REPRODUCE.md) and [dispatch sources](../dispatch/). Follow the [previous release build](../armpath/REPRODUCE.md#inputs) with a separate absolute release directory per revision. Use the toolchain in each source root. Retain `w.map`, `match.ll`, `clang.ll`, and both backends' `append/{cinder,clang}-ir/literal.ll`. Build with `--release` and disable incremental program builds. Reuse identical [Blood](https://github.com/anomalyco/blood/tree/82cf7ebee30e37de3a2156f218ef7cfb07cebfff) executables. [Hashes](binaries.csv) identify both sides of the primary comparisons.

A clean identity check can be run from the root of each tree.

```sh
store=$(mktemp -d)
TUNGSTEN_BUILD_STORE="$store" TUNGSTEN_CACHE_DIR="$store/compile" \
  bin/tungsten build --release --strict --no-bits
```

## Suite

Use the [armpath timing commands](../armpath/REPRODUCE.md#timings) for the 120 main cases, 30-round confirmations and divisor controls, setting the baseline to the previous armpath release. Use the [extended suite](../armfront/REPRODUCE.md#execution) for the 11 flow and dispatch cases, 15 append cases and their repeats. Keep separate CSVs for the two sparse layouts, the 100-round dispatch and short-byte checks, 60 long-byte rounds, 320 cold launches and 60 long batches. For the 120-round [division](../armcopy/division.rb) and [control](../armcopy/controls.rb) scripts pass armcopy, armpath and current in that order. The saved headers name those releases.

Use [resident.w](../armnext/resident.w) for the repeated fill controls. Put each `measure` executable, `resident.ll` and Cinder map at `$resident/{before,after}/{cinder,clang}/`. The [runner](resident.rb) checks both fill sites and the clear and size calls before measuring.

```sh
suite=benchmarks/blood/armkeep
for block in 0 1 2; do
  ruby "$suite/resident.rb" "$resident" "$block" 2> "$out/resident-hashes.csv" |
    awk -v b="$block" 'NR != 1 || b == 0'
done > "$out/resident.csv"
```

## Independent comparisons

[probes.rb](probes.rb) starts a fresh process with the same launch name for every measurement. Its timer is inside the program. Each complete permutation block gives every program the same number of runs in each position. The runner compares all four full quotients or parsed integers against Ruby before timing, then checks every timed checksum. The increment comparison checks the full answer in every run. Append checks the size and sampled bytes. The correctness spec separately checks the entire string.

```sh
for kind in div inc byte; do
  exe=w
  rounds=480
  if [ "$kind" = div ]; then rounds=120; fi
  if [ "$kind" = byte ]; then exe=append/clang; fi
  ROUNDS="$rounds" ruby "$suite/probes.rb" "$kind" \
    armpath="$armpath/$exe" armcopy="$armcopy/$exe" \
    merge="$merge/$exe" current="$current/$exe" > "$out/check-$kind.csv"
done
ROUNDS=120 ruby "$suite/probes.rb" parse armpath="$armpath/w" \
  guard="$guard/w" cross="$cross/w" sink="$sink/w" current="$current/w" > "$out/parse.csv"
```

For the intermediate builds use the [direct Cinder commands](../armhome/REPRODUCE.md) on the previous `match.ll` with the same runtime. Start with the scalar tail change alone (`guard`). Add the saved word registers (`cross`), then sink guarded field addresses (`sink`), then thread the combined range and tag guards (`choose`). The final release also keeps sums in the saved register. The [assembly notes](ASSEMBLY.md) describe each step.

## Verification

Run the static checks on the linked M3 Max release. Use a cache with the matching runtime sidemaps for the function comparison. The script uses the earlier profiling study to select functions. It does not collect new samples.

```sh
python3 -B benchmarks/blood/armhome/loops.py armpath="$armpath/w" guard="$guard/w" \
  cross="$cross/w" sink="$sink/w" choose="$choose/w" current="$current/w" > "$out/loops.csv"
python3 -B benchmarks/blood/armcopy/copies.py armpath="$armpath/w" current="$current/w" > "$out/copies.csv"
ruby "$suite/check.rb" "$current" "$resident/after/cinder/measure" "$out"
TUNGSTEN_CACHE_DIR="$cache" python3 -B "$suite/gaps.py" "$current" "$out"
ruby "$suite/summary.rb"
```

The last command validates the saved measurements and regenerates [the tables](MEASUREMENTS.md) on standard output. To summarize a new run, copy `summary.rb` alongside the new CSVs and run it there.

The focused tests for these changes can be run with the local compiler.

```sh
for spec in word_regs guard_chain arm_tail arm_dispatch; do
  TUNGSTEN_BACKEND=cinder bin/tungsten --release "bits/tungsten-cinder/spec/${spec}_spec.w"
done
for backend in clang cinder; do
  TUNGSTEN_BACKEND="$backend" bin/tungsten --release spec/compiler/short_literal_append_spec.w
done
bin/tungsten run --interpret spec/compiler/short_literal_append_spec.w
bin/tungsten --ruby spec/compiler/short_literal_append_spec.w
```

## Build cache observation

The clean baseline and final strict build printed `VERIFIED stage 1 .ll == stage 2 .ll`. One intermediate rebuild using a previously populated scratch cache and an older stage 1 failed the identity check. Its second module had extra wrappers for `Process.exec` and `Process.memory_footprint`. The strict build refused to install it. After a rebuild with empty build and compilation caches, the alignment build reused that stage 1 with a new compilation cache. Both final modules had the same SHA-256 digest, `58acd28e363bd7a6d657878044fc31377e55b37d2e9b4ff01de686e7ac8d3483`. A second checkout reusing those final cached stages also passed strict verification. The cause of the earlier cache-dependent difference remains unconfirmed.

## Short append follow-up

The first [480-round test](replicate-byte.csv) preceded the saved-register sum change. The Clang executables match byte for byte with the [second test](check-byte.csv). The extra comparison gives each of the five executables every launch position equally often. `short` has only the 400,000-byte case.

```sh
ROUNDS=1200 ruby "$suite/probes.rb" short \
  armpath="$armpath/append/clang" merge="$merge/append/clang" \
  current="$current/append/clang" cinder="$current/append/cinder" \
  blood="$current/append/blood" > "$out/short.csv"
```

## Layout comparison

Use a build before the function alignment change for `relative`. It keeps the same 32-byte function-relative loop alignment but emits the ordinary eight-byte function alignment in the serial and parallel writers. The [comparison](sparse.rb) checks all results at shifts 4, 15 and 25 against a Ruby recurrence. The first and final sets of [hashes](alignment-hashes.csv) identify which binaries required timing again. The final program suite retains the measurements of all byte-identical binaries.

```sh
ruby "$suite/sparse.rb" "$relative" "$armpath" "$current" > "$out/sparse.csv"
TUNGSTEN_BACKEND=cinder bin/tungsten --release bits/tungsten-cinder/spec/loop_alignment_spec.w
```
